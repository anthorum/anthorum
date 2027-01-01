use std::collections::{HashMap, HashSet};
use std::path::Path;

use crate::{convert_markdown, escape_markup};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SourceDialect {
    Logseq,
    Obsidian,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NoteMeta {
    pub id: String,
    pub title: String,
    pub kind: String,
    pub date: Option<String>,
    pub tags: Vec<String>,
    pub aliases: Vec<String>,
    pub properties: Vec<(String, String)>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConvertedNote {
    pub rel_path: String,
    pub typst: String,
    pub referenced_assets: Vec<String>,
    pub wikilink_targets: Vec<String>,
    pub diagnostics: Vec<String>,
    pub meta: NoteMeta,
    pub dropped_block_refs: usize,
    pub stripped_macros: usize,
}

#[derive(Debug)]
struct Task {
    text: String,
    status: &'static str,
    priority: &'static str,
    scheduled: Option<String>,
    due: Option<String>,
    /// `(start, end)` ISO-8601 pairs from the task's `:LOGBOOK:` drawer. `end`
    /// is `None` for a clock that was started and never stopped.
    clocked: Vec<(String, Option<String>)>,
}

#[derive(Debug)]
struct Wikilink {
    page: String,
    heading: Option<String>,
    display: String,
    date: Option<String>,
}

#[derive(Debug)]
struct Preprocessed {
    markdown: String,
    tasks: Vec<Task>,
    wikilinks: Vec<Wikilink>,
    highlights: Vec<String>,
    tags: Vec<String>,
    math: Vec<String>,
    assets: Vec<String>,
    dropped_block_refs: usize,
    stripped_macros: usize,
}

pub fn convert_logseq_note(source_rel_path: &str, markdown: &str) -> Option<ConvertedNote> {
    convert_vault_note(SourceDialect::Logseq, source_rel_path, markdown)
}

pub fn convert_vault_note(
    dialect: SourceDialect,
    source_rel_path: &str,
    markdown: &str,
) -> Option<ConvertedNote> {
    let (meta, body, source_name, mut diagnostics) = match dialect {
        SourceDialect::Logseq => {
            let (meta, body, source_name) = extract_logseq_metadata(source_rel_path, markdown);
            (meta, body, source_name, Vec::new())
        }
        SourceDialect::Obsidian => extract_obsidian_metadata(source_rel_path, markdown),
    };
    // A page can hold its values alone: an address, other names, tags.
    let has_values =
        !(meta.properties.is_empty() && meta.tags.is_empty() && meta.aliases.is_empty());
    if body_is_empty(&body) && !has_values {
        return None;
    }

    let mut preprocessed = preprocess(dialect, &body);
    for wikilink in &preprocessed.wikilinks {
        if !is_attachment_target(&wikilink.page) {
            continue;
        }
        let asset = match dialect {
            SourceDialect::Logseq => format!("assets/{}", logseq_asset_path(&wikilink.page)),
            SourceDialect::Obsidian => wikilink.page.clone(),
        };
        push_unique(&mut preprocessed.assets, asset);
    }
    let converted = convert_markdown(&preprocessed.markdown, &meta.title, None);
    let mut typst = converted.typst;

    for (index, highlight) in preprocessed.highlights.iter().enumerate() {
        typst = typst.replace(
            &format!("QQHL{index}QQ"),
            &format!("#highlight[{}]", escape_markup(highlight)),
        );
    }
    for (index, tag) in preprocessed.tags.iter().enumerate() {
        let marker = format!("QQTAG{index}QQ");
        let call = format!("#tylog.tag({})", typst_string(tag));
        // These would otherwise continue the call.
        for next in ['(', '[', '.'] {
            typst = typst.replace(&format!("{marker}{next}"), &format!("{call}\\{next}"));
        }
        typst = typst.replace(&marker, &call);
    }
    for (index, wikilink) in preprocessed.wikilinks.iter().enumerate() {
        let marker = format!("QQWL{index}QQ");
        // These suffixes would otherwise continue the ref-note call in Typst.
        for punctuation in ['(', '.'] {
            typst = typst.replace(
                &format!("{marker}{punctuation}"),
                &format!("{marker}\\{punctuation}"),
            );
        }
        let call = if is_attachment_target(&wikilink.page) {
            let path = match dialect {
                SourceDialect::Logseq => {
                    format!("assets/logseq/{}", logseq_asset_path(&wikilink.page))
                }
                SourceDialect::Obsidian => {
                    format!("assets/obsidian/{}", asset_key(&wikilink.page))
                }
            };
            format!(
                "#tylog.attachment({}, kind: \"file\")[{}]",
                typst_string(&path),
                escape_markup(&wikilink.display)
            )
        } else if let Some(date) = &wikilink.date {
            format!(
                "#tylog.date-ref({})[{}]",
                typst_string(date),
                escape_markup(&wikilink.display)
            )
        } else {
            let target = if wikilink.page.is_empty() {
                &meta.id
            } else {
                &wikilink.page
            };
            let heading = wikilink
                .heading
                .as_ref()
                .map(|heading| format!(", heading: {}", typst_string(heading)))
                .unwrap_or_default();
            format!(
                "#tylog.ref-note({}{})[{}]",
                typst_string(target),
                heading,
                escape_markup(&wikilink.display)
            )
        };
        typst = typst.replace(&marker, &call);
    }
    for (index, task) in preprocessed.tasks.iter().enumerate() {
        let mut call = format!(
            "#tylog.task(id: {}, text: {}, status: {}, priority: {}",
            typst_string(&format!("{}-t{}", meta.id, index + 1)),
            typst_string(&task.text),
            typst_string(task.status),
            typst_string(task.priority),
        );
        if let Some(date) = &task.scheduled {
            call.push_str(&format!(", scheduled: {}", typst_string(date)));
        }
        if let Some(date) = &task.due {
            call.push_str(&format!(", due: {}", typst_string(date)));
        }
        if !task.clocked.is_empty() {
            let pairs: Vec<String> = task
                .clocked
                .iter()
                .map(|(start, end)| {
                    format!(
                        "({}, {})",
                        typst_string(start),
                        end.as_deref()
                            .map(typst_string)
                            .unwrap_or_else(|| "none".to_owned())
                    )
                })
                .collect();
            // Into `properties`, never as a named argument. A dict tolerates
            // keys an older tylog package has never seen; an unknown named
            // argument is a hard Typst compile error, and `_system/packages/`
            // syncs between devices that may be on different builds. Emitting
            // it as an argument is what stopped 167 notes compiling.
            //
            // A single-element Typst array needs the trailing comma to stay an
            // array rather than collapsing to its element.
            call.push_str(&format!(
                ", properties: (\"clocked\": ({},),)",
                pairs.join(", ")
            ));
        }
        call.push(')');
        typst = typst.replace(&format!("QQTASK{index}QQ"), &call);
    }
    typst = rewrite_asset_links(&typst, dialect);
    for (index, math) in preprocessed.math.iter().enumerate() {
        typst = typst.replace(&format!("QQMATH{index}QQ"), math);
    }

    let rel_path = if let Some(date) = &meta.date {
        format!("daily/{}/{}/{}.typ", &date[..4], &date[5..7], date)
    } else {
        let title = match dialect {
            SourceDialect::Logseq => &meta.title,
            SourceDialect::Obsidian => source_stem(&source_name),
        };
        format!("notes/{}.typ", sanitize_title(title))
    };
    let typst = assemble_note(dialect, &meta, &source_name, &typst);
    diagnostics.extend(
        converted
            .diagnostics
            .into_iter()
            .map(|diagnostic| diagnostic.message),
    );

    Some(ConvertedNote {
        rel_path,
        typst,
        referenced_assets: preprocessed.assets,
        wikilink_targets: preprocessed
            .wikilinks
            .into_iter()
            .chain(meta.properties.iter().flat_map(|(_, value)| {
                if dialect != SourceDialect::Logseq {
                    return Vec::new();
                }
                let mut links = Vec::new();
                replace_wikilinks(value, &mut links);
                links
            }))
            .filter(|wikilink| {
                wikilink.date.is_none()
                    && !wikilink.page.is_empty()
                    && !is_attachment_target(&wikilink.page)
            })
            .map(|wikilink| wikilink.page)
            .collect(),
        diagnostics,
        meta,
        dropped_block_refs: preprocessed.dropped_block_refs,
        stripped_macros: preprocessed.stripped_macros,
    })
}

fn extract_logseq_metadata(source_rel_path: &str, markdown: &str) -> (NoteMeta, String, String) {
    let source_name = source_name(source_rel_path);
    let stem = source_stem(&source_name);
    let markdown = replace_same_file_block_refs(markdown, &collect_same_file_blocks(markdown));
    let markdown = rewrite_ordered_lists(&markdown);
    let mut title = percent_decode(stem).replace("___", "/");
    let mut tags = Vec::new();
    let mut aliases = Vec::new();
    let mut properties = Vec::new();
    let mut body = Vec::new();
    let mut leading = true;

    let protected = protected_ranges(&markdown);
    for line in markdown.lines() {
        let property = property_line(line);
        if leading {
            if let Some((key, value)) = property.as_ref() {
                let key = key.to_ascii_lowercase();
                match key.as_str() {
                    "title" => title = clean_title(value),
                    "tags" | "tag" => extend_unique(&mut tags, parse_list(value)),
                    "alias" | "allias" => extend_unique(&mut aliases, parse_list(value)),
                    key if !is_noise_property(key) => {
                        properties.push((key.to_owned(), value.trim().to_owned()))
                    }
                    _ => {}
                }
                continue;
            }
            if line.trim().is_empty() {
                continue;
            }
            leading = false;
        }

        if !line_is_protected(&protected, &markdown, line)
            && property
                .as_ref()
                .is_some_and(|(key, _)| is_noise_property(&key.to_ascii_lowercase()))
        {
            continue;
        }
        body.push(line);
    }

    let journal_date = journal_date(source_rel_path, stem);
    let (id, kind, date) = if let Some(date) = journal_date {
        title = date.clone();
        if !tags.iter().any(|tag| tag.eq_ignore_ascii_case("journal")) {
            tags.push("journal".to_owned());
        }
        (date.clone(), "daily".to_owned(), Some(date))
    } else {
        (
            format!("lsq-{:016x}", fnv1a(source_rel_path.as_bytes())),
            "note".to_owned(),
            None,
        )
    };

    (
        NoteMeta {
            id,
            title,
            kind,
            date,
            tags,
            aliases,
            properties,
        },
        body.join("\n"),
        source_name,
    )
}

fn extract_obsidian_metadata(
    source_rel_path: &str,
    markdown: &str,
) -> (NoteMeta, String, String, Vec<String>) {
    let source_name = source_name(source_rel_path);
    let stem = source_stem(&source_name);
    let mut title = stem.to_owned();
    let mut tags = Vec::new();
    let mut aliases = Vec::new();
    let mut properties = Vec::new();
    let mut diagnostics = Vec::new();
    let mut body = markdown.to_owned();

    if markdown.lines().next() == Some("---") {
        let lines: Vec<_> = markdown.lines().collect();
        if let Some(end) = lines[1..].iter().position(|line| *line == "---") {
            let end = end + 1;
            match parse_frontmatter(&lines[1..end]) {
                Ok(entries) => {
                    for (key, values) in entries {
                        match key.to_ascii_lowercase().as_str() {
                            "title" => title = clean_title(&values.join(", ")),
                            "tags" | "tag" => extend_unique(
                                &mut tags,
                                values
                                    .into_iter()
                                    .map(|tag| {
                                        tag.trim_start_matches('#')
                                            .replace(['[', ']'], "")
                                            .trim()
                                            .to_owned()
                                    })
                                    .filter(|tag| !tag.is_empty())
                                    .collect(),
                            ),
                            "aliases" | "alias" => extend_unique(&mut aliases, values),
                            _ => properties.push((key, values.join(", "))),
                        }
                    }
                    body = lines[end + 1..].join("\n");
                }
                Err(message) => diagnostics.push(message),
            }
        } else {
            diagnostics.push(
                "Obsidian frontmatter has no closing delimiter; it was kept in the body".to_owned(),
            );
        }
    }

    let date = obsidian_journal_date(stem);
    let (id, kind) = if let Some(date) = &date {
        title.clone_from(date);
        if !tags.iter().any(|tag| tag.eq_ignore_ascii_case("journal")) {
            tags.push("journal".to_owned());
        }
        (date.clone(), "daily".to_owned())
    } else {
        (
            format!("obs-{:016x}", fnv1a(source_rel_path.as_bytes())),
            "note".to_owned(),
        )
    };

    (
        NoteMeta {
            id,
            title,
            kind,
            date,
            tags,
            aliases,
            properties,
        },
        body,
        source_name,
        diagnostics,
    )
}

fn parse_frontmatter(lines: &[&str]) -> Result<Vec<(String, Vec<String>)>, String> {
    let mut entries = Vec::new();
    let mut index = 0;
    while index < lines.len() {
        let line = lines[index];
        if line.trim().is_empty() {
            index += 1;
            continue;
        }
        if line.starts_with([' ', '\t']) || line.trim_start().starts_with("- ") {
            return Err(format!(
                "Obsidian frontmatter line {} is not a flat key/value; frontmatter was kept in the body",
                index + 2
            ));
        }
        let Some((key, value)) = line.split_once(':') else {
            return Err(format!(
                "Obsidian frontmatter line {} is not a key/value; frontmatter was kept in the body",
                index + 2
            ));
        };
        let key = key.trim();
        if key.is_empty() {
            return Err(format!(
                "Obsidian frontmatter line {} has an empty key; frontmatter was kept in the body",
                index + 2
            ));
        }
        let value = value.trim().strip_prefix(':').unwrap_or(value).trim();
        if value.starts_with('[') {
            let Some(value) = value.strip_suffix(']') else {
                return Err(format!(
                    "Obsidian frontmatter line {} has an invalid inline list; frontmatter was kept in the body",
                    index + 2
                ));
            };
            entries.push((
                key.to_owned(),
                split_inline_list(&value[1..])
                    .into_iter()
                    .map(yaml_scalar)
                    .filter(|item| !item.is_empty())
                    .collect(),
            ));
            index += 1;
            continue;
        }
        if value.is_empty() {
            let mut values = Vec::new();
            while index + 1 < lines.len() {
                let Some(item) = lines[index + 1].trim_start().strip_prefix("- ") else {
                    break;
                };
                values.push(yaml_scalar(item));
                index += 1;
            }
            entries.push((key.to_owned(), values));
        } else {
            entries.push((key.to_owned(), vec![yaml_scalar(value)]));
        }
        index += 1;
    }
    Ok(entries)
}

/// Splits at commas, except inside a quoted item.
fn split_inline_list(value: &str) -> Vec<&str> {
    let mut items = Vec::new();
    let mut start = 0;
    let mut quote = None;
    let mut characters = value.char_indices().peekable();
    while let Some((index, character)) = characters.next() {
        match quote {
            Some('"') if character == '\\' => {
                characters.next();
            }
            Some('\'') if character == '\'' && characters.peek().is_some_and(|c| c.1 == '\'') => {
                characters.next();
            }
            Some(open) if character == open => quote = None,
            Some(_) => {}
            // A quote opens only at the start of an item: `don't` is plain text.
            None if matches!(character, '"' | '\'') && value[start..index].trim().is_empty() => {
                quote = Some(character);
            }
            None if character == ',' => {
                items.push(&value[start..index]);
                start = index + 1;
            }
            None => {}
        }
    }
    items.push(&value[start..]);
    items
}

fn yaml_scalar(value: &str) -> String {
    let value = value.trim();
    if value.len() >= 2
        && ((value.starts_with('"') && value.ends_with('"'))
            || (value.starts_with('\'') && value.ends_with('\'')))
    {
        value[1..value.len() - 1].to_owned()
    } else {
        value.to_owned()
    }
}

fn source_name(source_rel_path: &str) -> String {
    source_rel_path
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or(source_rel_path)
        .to_owned()
}

fn source_stem(source_name: &str) -> &str {
    source_name.strip_suffix(".md").unwrap_or(source_name)
}

fn property_line(line: &str) -> Option<(String, &str)> {
    let mut value = line.trim_start_matches([' ', '\t']);
    if let Some(rest) = value.strip_prefix("- ") {
        value = rest.trim_start_matches([' ', '\t']);
    }
    let (key, value) = value.split_once("::")?;
    // As Logseq reads it: one word, then `::` and a space. `std::vector` and
    // a sentence with `a::b` in it are text.
    let word = !key.is_empty() && !key.contains([' ', '\t', '`']);
    let ends = value.is_empty() || value.starts_with([' ', '\t']);
    (word && ends).then(|| (key.to_owned(), value.trim()))
}

fn is_noise_property(key: &str) -> bool {
    matches!(
        key,
        "collapsed"
            | "id"
            | "ls-type"
            | "hl-page"
            | "hl-color"
            | "hl-stamp"
            | "logseq.order-list-type"
    )
}

fn rewrite_ordered_lists(value: &str) -> String {
    let mut lines: Vec<_> = value.lines().map(str::to_owned).collect();
    let mut removed = vec![false; lines.len()];
    for index in 0..lines.len() {
        let Some((key, list_type)) = property_line(&lines[index]) else {
            continue;
        };
        if !key.eq_ignore_ascii_case("logseq.order-list-type") {
            continue;
        }
        removed[index] = true;
        if !list_type.eq_ignore_ascii_case("number") {
            continue;
        }

        let indent = leading_indent(&lines[index]);
        let mut number = 1;
        for line in &mut lines[index + 1..] {
            if line.trim().is_empty() {
                break;
            }
            let line_indent = leading_indent(line);
            if line_indent < indent {
                break;
            }
            let trimmed = &line[line_indent..];
            if line_indent == indent {
                let Some(text) = trimmed.strip_prefix("- ") else {
                    break;
                };
                *line = format!("{}{}. {text}", &line[..line_indent], number);
                number += 1;
            } else if !is_markdown_bullet(trimmed) {
                break;
            }
        }
    }
    lines
        .into_iter()
        .enumerate()
        .filter_map(|(index, line)| (!removed[index]).then_some(line))
        .collect::<Vec<_>>()
        .join("\n")
}

fn is_markdown_bullet(value: &str) -> bool {
    value.starts_with("- ")
        || value.split_once(". ").is_some_and(|(number, _)| {
            !number.is_empty() && number.bytes().all(|b| b.is_ascii_digit())
        })
}

fn collect_same_file_blocks(value: &str) -> HashMap<String, String> {
    let lines: Vec<_> = value.lines().collect();
    let mut blocks = HashMap::new();
    for (index, line) in lines.iter().enumerate() {
        let Some((key, id)) = property_line(line) else {
            continue;
        };
        if !key.eq_ignore_ascii_case("id") || !is_block_ref_token(id) {
            continue;
        }
        let property_indent = leading_indent(line);
        for parent in lines[..index].iter().rev() {
            if parent.trim().is_empty() {
                break;
            }
            if leading_indent(parent) >= property_indent {
                continue;
            }
            if let Some(text) = parent.trim_start_matches([' ', '\t']).strip_prefix("- ") {
                blocks.insert(id.to_owned(), text.trim().to_owned());
            }
            break;
        }
    }
    blocks
}

fn replace_same_file_block_refs(value: &str, blocks: &HashMap<String, String>) -> String {
    let mut out = String::with_capacity(value.len());
    let mut rest = value;
    while let Some(start) = rest.find("((") {
        out.push_str(&rest[..start]);
        let after = &rest[start + 2..];
        let Some(end) = after.find("))") else {
            out.push_str(&rest[start..]);
            return out;
        };
        let token = after[..end].trim();
        if is_block_ref_token(token)
            && let Some(text) = blocks.get(token)
        {
            out.push_str(text);
        } else {
            out.push_str(&rest[start..start + 2 + end + 2]);
        }
        rest = &after[end + 2..];
    }
    out.push_str(rest);
    out
}

fn parse_list(value: &str) -> Vec<String> {
    if value.contains("[[") {
        let mut items = Vec::new();
        let mut rest = value;
        while let Some(start) = rest.find("[[") {
            let after = &rest[start + 2..];
            let Some(end) = after.find("]]") else {
                break;
            };
            let item = after[..end].trim();
            if !item.is_empty() {
                items.push(item.to_owned());
            }
            rest = &after[end + 2..];
        }
        return items;
    }
    if value.trim_start().starts_with('#') {
        return value
            .split('#')
            .map(str::trim)
            .filter(|item| !item.is_empty())
            .map(str::to_owned)
            .collect();
    }
    // A value in double quotes is one item, commas and all.
    let items = if value.contains('"') {
        split_inline_list(value)
    } else {
        value.split(',').collect()
    };
    items
        .into_iter()
        .map(|item| {
            let item = item.trim();
            item.strip_prefix('"')
                .and_then(|rest| rest.strip_suffix('"'))
                .unwrap_or(item)
                .trim()
        })
        .filter(|item| !item.is_empty())
        .map(str::to_owned)
        .collect()
}

fn extend_unique(target: &mut Vec<String>, values: Vec<String>) {
    for value in values {
        if !target.iter().any(|item| item.eq_ignore_ascii_case(&value)) {
            target.push(value);
        }
    }
}

fn journal_date(source_rel_path: &str, stem: &str) -> Option<String> {
    if !source_rel_path.replace('\\', "/").starts_with("journals/") {
        return None;
    }
    let bytes = stem.as_bytes();
    if bytes.len() != 10
        || bytes[4] != b'_'
        || bytes[7] != b'_'
        || bytes
            .iter()
            .enumerate()
            .any(|(index, byte)| index != 4 && index != 7 && !byte.is_ascii_digit())
    {
        return None;
    }
    Some(format!("{}-{}-{}", &stem[..4], &stem[5..7], &stem[8..]))
}

fn obsidian_journal_date(stem: &str) -> Option<String> {
    let bytes = stem.as_bytes();
    (bytes.len() == 10
        && bytes[4] == b'-'
        && bytes[7] == b'-'
        && bytes
            .iter()
            .enumerate()
            .all(|(index, byte)| index == 4 || index == 7 || byte.is_ascii_digit()))
    .then(|| stem.to_owned())
}

fn fnv1a(bytes: &[u8]) -> u64 {
    let mut hash = 0xcbf29ce484222325_u64;
    for byte in bytes {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x100000001b3);
    }
    hash
}

fn sanitize_title(title: &str) -> String {
    title
        .chars()
        .filter_map(|character| match character {
            '/' | '\\' => Some('-'),
            ':' | '*' | '?' | '"' | '<' | '>' | '|' => None,
            _ => Some(character),
        })
        .collect::<String>()
        .trim()
        .to_owned()
}

fn body_is_empty(body: &str) -> bool {
    body.lines()
        .all(|line| line.trim().is_empty() || line.trim() == "-")
}

fn preprocess(dialect: SourceDialect, markdown: &str) -> Preprocessed {
    match dialect {
        SourceDialect::Logseq => {
            let (markdown, math) = extract_math(markdown);
            let markdown = rewrite_bullet_headings(&markdown);
            let markdown = strip_image_sizing_hints(&markdown);
            let (markdown, stripped_macros) = rewrite_macros(&markdown);
            let mut wikilinks = Vec::new();
            let (markdown, tasks, task_block_refs) = extract_tasks(&markdown, &mut wikilinks);
            // After extract_tasks, which claims each task's own :LOGBOOK: drawer
            // as `clocked`. What is left here is orphaned bookkeeping and the
            // empty block every page trails.
            let markdown = strip_logseq_noise(&markdown);
            let (markdown, tags) = extract_tags(&markdown);
            let markdown = replace_wikilinks(&markdown, &mut wikilinks);
            let (markdown, highlights) = extract_highlights(&markdown);
            let (markdown, body_block_refs) = drop_block_refs(&markdown);
            let (markdown, assets) = rewrite_asset_destinations(&markdown);
            Preprocessed {
                markdown,
                tasks,
                wikilinks,
                highlights,
                tags,
                math,
                assets,
                dropped_block_refs: task_block_refs + body_block_refs,
                stripped_macros,
            }
        }
        SourceDialect::Obsidian => {
            let (markdown, math) = extract_math(markdown);
            let (markdown, mut assets) = rewrite_obsidian_embeds(&markdown);
            let (markdown, tags) = extract_tags(&markdown);
            let mut wikilinks = Vec::new();
            let markdown = replace_wikilinks(&markdown, &mut wikilinks);
            let (markdown, markdown_assets) = rewrite_obsidian_images(&markdown);
            for asset in markdown_assets {
                push_unique(&mut assets, asset);
            }
            Preprocessed {
                markdown,
                tasks: Vec::new(),
                wikilinks,
                highlights: Vec::new(),
                tags,
                math,
                assets,
                dropped_block_refs: 0,
                stripped_macros: 0,
            }
        }
    }
}

/// Drops the org-mode bookkeeping a Logseq export carries but a reader never
/// wants: `:LOGBOOK:` drawers with their `CLOCK:` records and state-change
/// lines, plus the empty block every page trails.
///
/// By line shape, not by parsing the drawer: a real vault has orphan `:END:`
/// lines and unclosed `:LOGBOOK:` openers, and a state machine would either
/// leak those or swallow real content past an unclosed opener. Only *trailing*
/// empty bullets go — an empty item between two others is deliberate spacing.
///
/// Keep in step with `stripLogseqNoise` in anthorum_core's scanner.dart, which
/// repairs notes imported before this existed.
fn strip_logseq_noise(value: &str) -> String {
    let protected = protected_ranges(value);
    let mut lines: Vec<&str> = value
        .lines()
        .filter(|line| !is_org_bookkeeping(line) || line_is_protected(&protected, value, line))
        .collect();
    while lines.last().is_some_and(|line| {
        (is_empty_bullet(line) || line.trim().is_empty())
            && !line_is_protected(&protected, value, line)
    }) {
        lines.pop();
    }
    lines.join("\n")
}

fn is_org_bookkeeping(line: &str) -> bool {
    let trimmed = line.trim();
    trimmed == ":LOGBOOK:"
        || trimmed == ":END:"
        || trimmed.starts_with("CLOCK:")
        || trimmed.starts_with("- State \"")
}

fn is_empty_bullet(line: &str) -> bool {
    matches!(line.trim(), "-" | "+" | "*")
}

fn extract_math(value: &str) -> (String, Vec<String>) {
    let mut out = String::with_capacity(value.len());
    let mut math = Vec::new();
    let mut rest = value;
    while let Some(start) = rest.find(['$', '`']) {
        if rest[start..].starts_with('`') {
            // Code is copied verbatim: `$HOME` in a shell snippet is not math.
            let ticks = rest[start..]
                .bytes()
                .take_while(|byte| *byte == b'`')
                .count();
            let fence = &rest[start..start + ticks];
            let body = start + ticks;
            let end = rest[body..]
                .find(fence)
                .map_or(body, |end| body + end + ticks);
            out.push_str(&rest[..end]);
            rest = &rest[end..];
            continue;
        }
        out.push_str(&rest[..start]);
        let display = rest[start..].starts_with("$$");
        let delimiter = if display { "$$" } else { "$" };
        let after = &rest[start + delimiter.len()..];
        let search_end = if display {
            after.len()
        } else {
            after.find('\n').unwrap_or(after.len())
        };
        let Some(end) = after[..search_end].find(delimiter) else {
            out.push_str(delimiter);
            rest = after;
            continue;
        };
        let inner = &after[..end];
        let closing = start + delimiter.len() + end;
        let valid_inline = display
            || (!inner.chars().next().is_some_and(char::is_whitespace)
                && !inner.chars().next_back().is_some_and(char::is_whitespace)
                && !rest[closing + 1..]
                    .chars()
                    .next()
                    .is_some_and(|c| c.is_ascii_digit()));
        if valid_inline {
            if let Some(converted) = convert_latex_math(inner) {
                math.push(if display {
                    format!("$ {converted} $")
                } else {
                    format!("${converted}$")
                });
                out.push_str(&format!("QQMATH{}QQ", math.len() - 1));
            } else {
                out.push_str("\\$");
                out.push_str(inner);
                out.push_str("\\$");
            }
        } else {
            // Not math (`$10, then $`): only this `$` is text, a real `$x$` may follow.
            out.push_str("\\$");
            rest = after;
            continue;
        }
        rest = &after[end + delimiter.len()..];
    }
    out.push_str(rest);
    (out, math)
}

fn convert_latex_math(value: &str) -> Option<String> {
    fn group(chars: &[char], pos: &mut usize, nested: bool) -> Option<String> {
        let mut out = String::new();
        while *pos < chars.len() {
            let c = chars[*pos];
            if c == '}' {
                if !nested {
                    return None;
                }
                *pos += 1;
                return Some(out);
            }
            if c == '{' {
                *pos += 1;
                out.push('(');
                out.push_str(&group(chars, pos, true)?);
                out.push(')');
                continue;
            }
            if c == '^' || c == '_' {
                out.push(c);
                *pos += 1;
                if chars.get(*pos) == Some(&'{') {
                    *pos += 1;
                    out.push('(');
                    out.push_str(&group(chars, pos, true)?);
                    out.push(')');
                } else if chars.get(*pos) == Some(&'\\') {
                    // `x^\alpha` -> `x^alpha`: the command is read on the next turn.
                } else if *pos < chars.len() {
                    out.push(chars[*pos]);
                    *pos += 1;
                } else {
                    return None;
                }
                continue;
            }
            if c == '\\' {
                *pos += 1;
                let start = *pos;
                while chars.get(*pos).is_some_and(|x| x.is_ascii_alphabetic()) {
                    *pos += 1;
                }
                if start == *pos {
                    let escaped = *chars.get(*pos)?;
                    *pos += 1;
                    match escaped {
                        ',' => out.push_str(" thin "),
                        ';' | ' ' => out.push(' '),
                        _ => return None,
                    }
                    continue;
                }
                let command: String = chars[start..*pos].iter().collect();
                if command == "left" || command == "right" {
                    continue;
                }
                if command == "frac" || command == "sqrt" {
                    if chars.get(*pos) != Some(&'{') {
                        return None;
                    }
                    if out
                        .chars()
                        .next_back()
                        .is_some_and(|c| c.is_ascii_alphanumeric())
                    {
                        out.push(' ');
                    }
                    *pos += 1;
                    let first = group(chars, pos, true)?;
                    if command == "sqrt" {
                        out.push_str(&format!("sqrt({first})"));
                    } else {
                        if chars.get(*pos) != Some(&'{') {
                            return None;
                        }
                        *pos += 1;
                        out.push_str(&format!("frac({first}, {})", group(chars, pos, true)?));
                    }
                    continue;
                }
                let mapped = match command.as_str() {
                    "int" => "integral",
                    "sum" => "sum",
                    "prod" => "prod",
                    "infty" => "infinity",
                    "cdot" => "dot",
                    "times" => "times",
                    "pm" => "pm",
                    "le" => "<=",
                    "ge" => ">=",
                    "ne" => "!=",
                    "approx" => "approx",
                    "to" => "->",
                    "alpha" | "beta" | "gamma" | "delta" | "epsilon" | "zeta" | "eta" | "theta"
                    | "iota" | "kappa" | "lambda" | "mu" | "nu" | "xi" | "omicron" | "pi"
                    | "rho" | "sigma" | "tau" | "upsilon" | "phi" | "chi" | "psi" | "omega"
                    | "Gamma" | "Delta" | "Theta" | "Lambda" | "Xi" | "Pi" | "Sigma"
                    | "Upsilon" | "Phi" | "Psi" | "Omega" => command.as_str(),
                    _ => return None,
                };
                if out
                    .chars()
                    .next_back()
                    .is_some_and(|c| c.is_ascii_alphanumeric())
                    && mapped
                        .chars()
                        .next()
                        .is_some_and(|c| c.is_ascii_alphabetic())
                {
                    out.push(' ');
                }
                out.push_str(mapped);
                if mapped
                    .chars()
                    .next_back()
                    .is_some_and(|c| c.is_ascii_alphabetic())
                    && chars.get(*pos).is_some_and(|c| c.is_ascii_alphanumeric())
                {
                    out.push(' ');
                }
                continue;
            }
            if c.is_ascii_alphabetic() {
                let start = *pos;
                while chars.get(*pos).is_some_and(|x| x.is_ascii_alphabetic()) {
                    *pos += 1;
                }
                let word: String = chars[start..*pos].iter().collect();
                if word.len() > 1 {
                    for (i, letter) in word.chars().enumerate() {
                        if i > 0 {
                            out.push(' ');
                        }
                        out.push(letter);
                    }
                } else {
                    out.push(c);
                }
                if chars.get(*pos).is_some_and(|c| c.is_ascii_digit()) {
                    out.push(' ');
                }
                continue;
            }
            out.push(c);
            *pos += 1;
        }
        if nested { None } else { Some(out) }
    }
    let chars: Vec<char> = value.chars().collect();
    let mut pos = 0;
    group(&chars, &mut pos, false)
}

fn rewrite_bullet_headings(value: &str) -> String {
    let mut out = Vec::new();
    for line in value.lines() {
        let trimmed = line.trim_start_matches([' ', '\t']);
        let Some(heading) = trimmed.strip_prefix("- ") else {
            out.push(line.to_owned());
            continue;
        };
        let level = heading.bytes().take_while(|byte| *byte == b'#').count();
        if (1..=6).contains(&level) && heading.as_bytes().get(level) == Some(&b' ') {
            out.push(String::new());
            out.push(heading.to_owned());
            out.push(String::new());
        } else {
            out.push(line.to_owned());
        }
    }
    out.join("\n")
}

fn strip_image_sizing_hints(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    let mut rest = value;
    while let Some(start) = rest.find("![") {
        let Some(label_end) = rest[start + 2..].find("](").map(|end| start + 2 + end) else {
            break;
        };
        let destination_start = label_end + 2;
        let Some(close) = rest[destination_start..].find(')') else {
            break;
        };
        let image_end = destination_start + close + 1;
        out.push_str(&rest[..image_end]);
        rest = &rest[image_end..];
        if let Some(hint) = rest.strip_prefix("{:")
            && let Some(end) = hint.find('}')
        {
            rest = &hint[end + 1..];
        }
    }
    out.push_str(rest);
    out
}

fn extract_highlights(value: &str) -> (String, Vec<String>) {
    let protected = protected_ranges(value);
    let mut out = String::with_capacity(value.len());
    let mut highlights = Vec::new();
    let mut copied = 0;
    let mut cursor = 0;
    loop {
        let rest = &value[cursor..];
        let marker = match (rest.find("=="), rest.find("^^")) {
            (Some(equals), Some(carets)) if equals <= carets => Some((equals, "==")),
            (Some(_), Some(carets)) => Some((carets, "^^")),
            (Some(equals), None) => Some((equals, "==")),
            (None, Some(carets)) => Some((carets, "^^")),
            (None, None) => None,
        };
        let Some((offset, delimiter)) = marker else {
            break;
        };
        let start = cursor + offset;
        let inner = start + delimiter.len();
        if is_protected(&protected, start) {
            cursor = start + 1;
            continue;
        }
        let line_end = value[inner..]
            .find('\n')
            .map_or(value.len(), |end| inner + end);
        let Some(end) = value[inner..line_end]
            .match_indices(delimiter)
            .map(|(offset, _)| inner + offset)
            .find(|end| !is_protected(&protected, *end))
        else {
            cursor = inner;
            continue;
        };
        out.push_str(&value[copied..start]);
        highlights.push(value[inner..end].to_owned());
        out.push_str(&format!("QQHL{}QQ", highlights.len() - 1));
        cursor = end + delimiter.len();
        copied = cursor;
    }
    out.push_str(&value[copied..]);
    (out, highlights)
}

/// Takes `#tag` out of the text. One in code, in a link, in a macro or in an
/// HTML tag is left as it is, and `#[[Page]]` stays a link.
fn extract_tags(value: &str) -> (String, Vec<String>) {
    let protected = protected_ranges(value);
    let mut out = String::with_capacity(value.len());
    let mut tags = Vec::new();
    let mut copied = 0;
    for (start, _) in value.match_indices('#') {
        let line = value[..start].rsplit('\n').next().unwrap_or("");
        if start < copied
            || line.chars().next_back().is_some_and(|c| !c.is_whitespace())
            || is_protected(&protected, start)
            || [("[", "]"), ("](", ")"), ("{{", "}}"), ("<", ">")]
                .iter()
                .any(|(open, close)| {
                    line.rfind(open)
                        .is_some_and(|at| !line[at + open.len()..].contains(close))
                })
        {
            continue;
        }
        let rest = &value[start + 1..];
        let end = rest
            .find(|c: char| !(c.is_alphanumeric() || matches!(c, '_' | '-' | '/')))
            .unwrap_or(rest.len());
        let name = rest[..end].trim_end_matches(['-', '/']);
        // `#12` is a number, not a tag.
        if !name.chars().any(char::is_alphabetic) {
            continue;
        }
        out.push_str(&value[copied..start]);
        out.push_str(&format!("QQTAG{}QQ", tags.len()));
        tags.push(name.to_owned());
        copied = start + 1 + name.len();
    }
    out.push_str(&value[copied..]);
    (out, tags)
}

fn rewrite_macros(markdown: &str) -> (String, usize) {
    let mut out = String::with_capacity(markdown.len());
    let protected = protected_ranges(markdown);
    let mut copied = 0;
    let mut cursor = 0;
    let mut stripped = 0;
    while let Some(offset) = markdown[cursor..].find("{{") {
        let start = cursor + offset;
        if is_protected(&protected, start) {
            cursor = start + 2;
            continue;
        }
        let Some(end) = markdown[start + 2..]
            .match_indices("}}")
            .map(|(offset, _)| start + 2 + offset)
            .find(|end| !is_protected(&protected, *end))
        else {
            break;
        };
        out.push_str(&markdown[copied..start]);
        let inner = markdown[start + 2..end].trim();
        let command_end = inner.find(char::is_whitespace).unwrap_or(inner.len());
        let command = &inner[..command_end];
        let argument = inner[command_end..].trim();
        if command.eq_ignore_ascii_case("embed")
            && argument.starts_with("[[")
            && argument.ends_with("]]")
        {
            out.push_str(argument);
        } else if command.eq_ignore_ascii_case("video") {
            out.push_str(argument);
        } else {
            stripped += 1;
        }
        cursor = end + 2;
        copied = cursor;
    }
    out.push_str(&markdown[copied..]);
    (out, stripped)
}

fn extract_tasks(markdown: &str, wikilinks: &mut Vec<Wikilink>) -> (String, Vec<Task>, usize) {
    let protected = protected_ranges(markdown);
    let lines: Vec<_> = markdown.lines().collect();
    let mut out = Vec::with_capacity(lines.len());
    let mut tasks = Vec::new();
    let mut dropped_block_refs = 0;
    let mut index = 0;
    while index < lines.len() {
        let line = lines[index];
        let task = parse_task_line(line).filter(|_| !line_is_protected(&protected, markdown, line));
        let Some((indent, status, rest)) = task else {
            out.push(line.to_owned());
            index += 1;
            continue;
        };
        let (priority, text) = parse_priority(rest);
        let (text, files) = take_task_files(text);
        let text = replace_task_wikilinks(&text, wikilinks);
        let (text, dropped) = drop_block_refs(&text);
        dropped_block_refs += dropped;
        if text.trim().is_empty() {
            out.push(format!("{}-", &line[..indent]));
            index += 1;
            continue;
        }
        let mut scheduled = None;
        let mut due = None;
        let mut clocked = Vec::new();
        let mut in_drawer = false;
        let mut next = index + 1;
        while next < lines.len() {
            let next_line = lines[next];
            let next_indent = leading_indent(next_line);
            if next_indent < indent || line_is_protected(&protected, markdown, next_line) {
                break;
            }
            let trimmed = next_line.trim_start_matches([' ', '\t']);

            // The task's own time tracking. Deliberately shape-driven rather
            // than a drawer parser: a real export stacks several :LOGBOOK:
            // blocks under one task and leaves stray CLOCK: lines between
            // them, so anything that breaks out on the first unexpected line
            // abandons the rest (one journal lost 102 of its 107 records that
            // way). Orphan :END: and empty drawers fall out for free.
            if trimmed == ":LOGBOOK:" || trimmed == ":END:" {
                in_drawer = trimmed == ":LOGBOOK:";
                next += 1;
                continue;
            }
            // org state-change records, which sit inside the drawer, and blank
            // lines that a real export leaves in there. Blanks are skipped only
            // *inside* a drawer: elsewhere a blank line ends the block and
            // swallowing it would merge this task into what follows.
            if trimmed.starts_with("- State \"") || (in_drawer && trimmed.is_empty()) {
                next += 1;
                continue;
            }
            // A noise property (`collapsed:: true`) can sit between the task
            // and its drawer. Only the known-noise keys are stepped over —
            // other `key:: value` lines are the user's own data and must stay.
            if property_line(next_line)
                .is_some_and(|(key, _)| is_noise_property(&key.to_ascii_lowercase()))
            {
                next += 1;
                continue;
            }
            if trimmed.starts_with("CLOCK:") {
                if let Some(entry) = parse_clock_line(trimmed) {
                    clocked.push(entry);
                }
                next += 1;
                continue;
            }

            let slot = if let Some(value) = trimmed.strip_prefix("SCHEDULED:") {
                Some((&mut scheduled, value))
            } else if let Some(value) = trimmed.strip_prefix("DEADLINE:") {
                Some((&mut due, value))
            } else {
                None
            };
            let Some((slot, value)) = slot else {
                break;
            };
            let Some(date) = first_date(value) else {
                break;
            };
            *slot = Some(date);
            next += 1;
        }
        out.push(format!("{}- QQTASK{}QQ", &line[..indent], tasks.len()));
        for file in files {
            out.push(format!("{}\t- {file}", &line[..indent]));
        }
        tasks.push(Task {
            text,
            status,
            priority,
            scheduled,
            due,
            clocked,
        });
        index = next;
    }
    (out.join("\n"), tasks, dropped_block_refs)
}

/// Where the link target at the start of `text` ends. A file name can hold a
/// pair of brackets; without a pair the first closing one ends the target.
fn closing_bracket(text: &str) -> Option<usize> {
    let text = text.lines().next().unwrap_or_default();
    let mut depth = 0;
    for (at, character) in text.char_indices() {
        match character {
            '(' => depth += 1,
            ')' if depth == 0 => return Some(at),
            ')' => depth -= 1,
            _ => {}
        }
    }
    text.find(')')
}

/// Takes the pictures and files out of a task's text, which can hold none:
/// their names stay in it, and they go below the task.
fn take_task_files(text: &str) -> (String, Vec<String>) {
    let mut out = String::with_capacity(text.len());
    let mut files = Vec::new();
    let mut cursor = 0;
    while let Some(offset) = text[cursor..].find("](") {
        let middle = cursor + offset;
        let target = &text[middle + 2..];
        let angle = target.starts_with('<');
        let path = target.strip_prefix('<').unwrap_or(target);
        let start = text[cursor..middle].rfind('[').map(|at| cursor + at);
        let end = if angle {
            target.find(">)")
        } else {
            closing_bracket(target)
        };
        let (Some(start), Some(end), true) = (start, end, path.starts_with("../assets/")) else {
            out.push_str(&text[cursor..middle + 2]);
            cursor = middle + 2;
            continue;
        };
        let destination = target[..end].trim_start_matches('<');
        let end = middle + 2 + end + if angle { 2 } else { 1 };
        let from = if text[cursor..start].ends_with('!') {
            start - 1
        } else {
            start
        };
        out.push_str(&text[cursor..from]);
        let label = text[start + 1..middle].trim();
        let name = &destination["../assets/".len()..];
        // Without angle brackets a title can follow the path.
        let name = if angle {
            name
        } else {
            name.split(' ').next().unwrap_or_default()
        };
        out.push_str(&if label.is_empty() {
            percent_decode(name)
        } else {
            label.to_owned()
        });
        files.push(text[from..end].to_owned());
        cursor = end;
    }
    out.push_str(&text[cursor..]);
    (out, files)
}

/// `CLOCK: [2025-12-25 Thu 12:33:43]--[2025-12-27 Sat 09:15:31] =>  44:41:48`
/// into `("2025-12-25T12:33:43", Some("2025-12-27T09:15:31"))`.
///
/// The trailing `=>` duration is ignored: it is redundant given both
/// timestamps, and in a real export it is sometimes damaged (`=> 01:22:[[10]]`,
/// `=> 1:0:00`). A clock that was started and never stopped has no second
/// timestamp and keeps `None`, so the record survives instead of being dropped.
fn parse_clock_line(line: &str) -> Option<(String, Option<String>)> {
    // Logseq linkifies bare numbers, so an hour can arrive as `[[11]]`. Undoing
    // that first keeps the bracket scan below honest — otherwise the `]]`
    // closes the timestamp early and the stamp is truncated.
    let line = line.replace("[[", "").replace("]]", "");
    let rest = line.trim().strip_prefix("CLOCK:")?;
    let mut stamps = rest.split("--").filter_map(|chunk| {
        let open = chunk.find('[')?;
        let close = chunk[open..].find(']')? + open;
        parse_clock_stamp(&chunk[open + 1..close])
    });
    let start = stamps.next()?;
    Some((start, stamps.next()))
}

/// `2025-12-25 Thu 12:33:43` into `2025-12-25T12:33:43`.
fn parse_clock_stamp(value: &str) -> Option<String> {
    let mut parts = value.split_whitespace();
    let date = parts.next()?;
    if date.len() != 10
        || !date.as_bytes().iter().enumerate().all(|(index, byte)| {
            if index == 4 || index == 7 {
                *byte == b'-'
            } else {
                byte.is_ascii_digit()
            }
        })
    {
        return None;
    }
    let mut units = parts
        .last()?
        .split(':')
        .map(|unit| unit.parse::<u32>().ok());
    let hour = units.next()??;
    let minute = units.next()??;
    let second = units.next()??;
    if hour > 23 || minute > 59 || second > 59 {
        return None;
    }
    Some(format!("{date}T{hour:02}:{minute:02}:{second:02}"))
}

fn parse_task_line(line: &str) -> Option<(usize, &'static str, &str)> {
    let indent = leading_indent(line);
    let value = line[indent..].strip_prefix("- ")?;
    let status_end = value.find(char::is_whitespace)?;
    let status = match &value[..status_end] {
        "TODO" | "LATER" | "WAITING" => "todo",
        "NOW" | "DOING" => "doing",
        "DONE" => "done",
        "CANCELED" | "CANCELLED" => "cancelled",
        _ => return None,
    };
    Some((indent, status, value[status_end..].trim_start()))
}

fn leading_indent(line: &str) -> usize {
    line.len() - line.trim_start_matches([' ', '\t']).len()
}

fn parse_priority(value: &str) -> (&'static str, &str) {
    for (marker, priority) in [("[#A]", "urgent"), ("[#B]", "high"), ("[#C]", "normal")] {
        if let Some(rest) = value.strip_prefix(marker) {
            return (priority, rest.trim_start());
        }
    }
    ("normal", value)
}

fn first_date(value: &str) -> Option<String> {
    value.as_bytes().windows(10).find_map(|date| {
        (date[4] == b'-'
            && date[7] == b'-'
            && date
                .iter()
                .enumerate()
                .all(|(index, byte)| index == 4 || index == 7 || byte.is_ascii_digit()))
        .then(|| String::from_utf8_lossy(date).into_owned())
    })
}

fn replace_task_wikilinks(value: &str, targets: &mut Vec<Wikilink>) -> String {
    replace_wikilinks_with(value, targets, |_, display, _| display.to_owned())
}

fn replace_wikilinks(value: &str, targets: &mut Vec<Wikilink>) -> String {
    replace_wikilinks_with(value, targets, |_, _, index| format!("QQWL{index}QQ"))
}

fn replace_wikilinks_with(
    value: &str,
    targets: &mut Vec<Wikilink>,
    replacement: impl Fn(&str, &str, usize) -> String,
) -> String {
    let mut out = String::with_capacity(value.len());
    let protected = protected_ranges(value);
    let mut cursor = 0;
    while let Some(offset) = value[cursor..].find("[[") {
        let start = cursor + offset;
        out.push_str(&value[cursor..start]);
        if protected
            .iter()
            .any(|(from, to)| *from <= start && start < *to)
        {
            out.push_str("[[");
            cursor = start + 2;
            continue;
        }
        let after_start = start + 2;
        let after = &value[after_start..];
        let Some(end) = after.find("]]") else {
            out.push_str(&value[start..]);
            return out;
        };
        let end = after_start + end + 2;
        let raw = &value[after_start..end - 2];
        let parsed = wikilink_parts(raw);
        let raw_page = raw.split_once('|').unwrap_or((raw, "")).0;
        if (parsed.page.is_empty() && parsed.heading.is_none()) || raw_page.contains(['[', ']']) {
            out.push_str(&value[start..end]);
            cursor = end;
            continue;
        }
        let following = &value[end..];
        if out
            .rsplit(char::is_whitespace)
            .next()
            .unwrap_or("")
            .contains("://")
            || following
                .split(char::is_whitespace)
                .next()
                .unwrap_or("")
                .contains("://")
        {
            out.push_str(&parsed.display);
            cursor = end;
            continue;
        }
        let index = targets.len();
        targets.push(parsed);
        out.push_str(&replacement("", &targets[index].display, index));
        cursor = end;
    }
    out.push_str(&value[cursor..]);
    out
}

fn wikilink_parts(value: &str) -> Wikilink {
    let (target, alias) = value.split_once('|').unwrap_or((value, ""));
    let target = target.trim();
    let (page, heading) = target
        .find('#')
        .filter(|i| {
            target[*i + 1..]
                .chars()
                .next()
                .is_some_and(|c| !c.is_whitespace())
        })
        .map(|i| (target[..i].trim(), target[i + 1..].trim()))
        .unwrap_or((target, ""));
    let heading = (!heading.is_empty() && !heading.starts_with('^')).then(|| heading.to_owned());
    let mut page = page.to_owned();
    if page.to_ascii_lowercase().ends_with(".md") {
        page = page.rsplit('/').next().unwrap_or(&page).to_owned();
        while page.to_ascii_lowercase().ends_with(".md") {
            page.truncate(page.len() - 3);
        }
    }
    let page = page.trim().to_owned();
    let date = if heading.is_none() {
        date_target(&page)
    } else {
        None
    };
    let display = if !alias.trim().is_empty() {
        alias.trim().to_owned()
    } else if is_attachment_target(&page) {
        asset_basename(&page).to_owned()
    } else if page.is_empty() {
        heading.clone().unwrap_or_default()
    } else if let Some(heading) = &heading {
        format!("{page} > {heading}")
    } else {
        page.clone()
    };
    Wikilink {
        page,
        heading,
        display,
        date,
    }
}

fn clean_title(value: &str) -> String {
    value.replace("[[", "").replace("]]", "").trim().to_owned()
}

fn date_target(name: &str) -> Option<String> {
    let mut value = name;
    for day in [
        "Monday",
        "Tuesday",
        "Wednesday",
        "Thursday",
        "Friday",
        "Saturday",
        "Sunday",
    ] {
        if let Some(prefix) = value.strip_suffix(&format!(" {day}")) {
            value = prefix;
            break;
        }
    }
    let (year, month, day): (u32, u32, u32) =
        if value.len() == 8 && value.bytes().all(|b| b.is_ascii_digit()) {
            (
                value[..4].parse().ok()?,
                value[4..6].parse().ok()?,
                value[6..8].parse().ok()?,
            )
        } else if value.contains('-') || value.contains('_') {
            let sep = if value.contains('-') { '-' } else { '_' };
            let mut parts = value.split(sep);
            let year_text = parts.next()?;
            let month_text = parts.next()?;
            let day_text = parts.next()?;
            if year_text.len() != 4
                || !(1..=2).contains(&month_text.len())
                || !(1..=2).contains(&day_text.len())
                || ![year_text, month_text, day_text]
                    .iter()
                    .all(|part| part.bytes().all(|b| b.is_ascii_digit()))
            {
                return None;
            }
            let year = year_text.parse().ok()?;
            let month = month_text.parse().ok()?;
            let day = day_text.parse().ok()?;
            if parts.next().is_some() {
                return None;
            }
            (year, month, day)
        } else {
            let (month_day, year) = value.split_once(", ")?;
            if year.len() != 4 || !year.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            let year = year.parse().ok()?;
            let (month_name, day_ordinal) = month_day.split_once(' ')?;
            let month_names = [
                "january",
                "february",
                "march",
                "april",
                "may",
                "june",
                "july",
                "august",
                "september",
                "october",
                "november",
                "december",
            ];
            let month_name = month_name.to_ascii_lowercase();
            let month = month_names
                .iter()
                .position(|name| month_name == name[..3] || month_name == *name)?
                as u32
                + 1;
            let digits: String = day_ordinal
                .chars()
                .take_while(|c| c.is_ascii_digit())
                .collect();
            let suffix = &day_ordinal[digits.len()..];
            if !matches!(suffix, "" | "st" | "nd" | "rd" | "th") {
                return None;
            }
            (year, month, digits.parse().ok()?)
        };
    if !(1900..=2100).contains(&year) || !(1..=12).contains(&month) {
        return None;
    }
    let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    let days = [
        31,
        if leap { 29 } else { 28 },
        31,
        30,
        31,
        30,
        31,
        31,
        30,
        31,
        30,
        31,
    ];
    if day == 0 || day > days[(month - 1) as usize] {
        return None;
    }
    Some(format!("{year:04}-{month:02}-{day:02}"))
}

fn protected_ranges(value: &str) -> Vec<(usize, usize)> {
    let mut ranges = Vec::new();
    let mut fence: Option<(u8, usize, usize)> = None;
    let mut line_start = 0;
    for line in value.split_inclusive('\n') {
        let line_end = line_start + line.len();
        let trimmed = line.trim_start();
        if let Some((ch, len, start)) = fence {
            if trimmed.as_bytes().first() == Some(&ch) {
                let close = trimmed.bytes().take_while(|b| *b == ch).count();
                if close >= len {
                    ranges.push((start, line_end));
                    fence = None;
                }
            }
        } else {
            let text = trimmed
                .strip_prefix("- ")
                .or_else(|| trimmed.strip_prefix("* "))
                .map(str::trim_start)
                .unwrap_or(trimmed);
            let bytes = text.as_bytes();
            let marker = bytes.first().copied().filter(|b| *b == b'`' || *b == b'~');
            let run = marker
                .map(|b| bytes.iter().take_while(|c| **c == b).count())
                .unwrap_or(0);
            if run >= 3 {
                fence = Some((marker.unwrap(), run, line_start));
            }
        }
        line_start = line_end;
    }
    if let Some((_, _, start)) = fence {
        ranges.push((start, value.len()));
    }
    let mut i = 0;
    while i < value.len() {
        if let Some(end) = ranges
            .iter()
            .filter(|(a, b)| *a <= i && i < *b)
            .map(|(_, b)| *b)
            .max()
        {
            i = end;
            continue;
        }
        // One scan for both, so `<!--` in code opens no comment.
        if value[i..].starts_with("<!--") {
            let line = value[..i].rsplit('\n').next().unwrap_or("").trim();
            let end = match value[i + 4..].find("-->") {
                Some(n) => Some(i + 4 + n + 3),
                // Unclosed, it hides the rest only where it starts a block.
                None => matches!(line, "" | "-" | "*").then_some(value.len()),
            };
            if let Some(end) = end {
                ranges.push((i, end));
                i = end;
                continue;
            }
        }
        let byte = value.as_bytes()[i];
        if byte != b'`' {
            i += value[i..].chars().next().unwrap().len_utf8();
            continue;
        }
        let n = value.as_bytes()[i..]
            .iter()
            .take_while(|b| **b == b'`')
            .count();
        let mut search = i + n;
        let mut close = None;
        while search < value.len() {
            if value.as_bytes()[search] == b'\n' {
                let next = value[search + 1..]
                    .find('\n')
                    .map(|n| search + 1 + n)
                    .unwrap_or(value.len());
                if value[search + 1..next].trim().is_empty() {
                    break;
                }
                search += 1;
                continue;
            }
            if value.as_bytes()[search] == b'`' {
                let m = value.as_bytes()[search..]
                    .iter()
                    .take_while(|b| **b == b'`')
                    .count();
                if m == n {
                    close = Some(search + m);
                    break;
                }
                search += m;
            } else {
                search += value[search..].chars().next().unwrap().len_utf8();
            }
        }
        if let Some(end) = close {
            ranges.push((i, end));
            i = end;
        } else {
            i += n;
        }
    }
    ranges.sort_unstable();
    ranges
}

fn is_protected(ranges: &[(usize, usize)], position: usize) -> bool {
    ranges
        .iter()
        .any(|(from, to)| *from <= position && position < *to)
}

/// Whether the first character of `line`, a slice of `value`, is code or comment.
fn line_is_protected(ranges: &[(usize, usize)], value: &str, line: &str) -> bool {
    let start = line.as_ptr() as usize - value.as_ptr() as usize;
    is_protected(ranges, start + leading_indent(line))
}

fn rewrite_obsidian_embeds(value: &str) -> (String, Vec<String>) {
    let mut out = String::with_capacity(value.len());
    let mut assets = Vec::new();
    let mut rest = value;
    while let Some(start) = rest.find("![[") {
        out.push_str(&rest[..start]);
        let after = &rest[start + 3..];
        let Some(end) = after.find("]]") else {
            out.push_str(&rest[start..]);
            return (out, assets);
        };
        let link = wikilink_parts(&after[..end]);
        if is_image_path(&link.page) {
            // Angle brackets: a file name may hold spaces or parentheses.
            out.push_str(&format!(
                "![{}](<assets/obsidian/{}>)",
                link.display,
                asset_key(&link.page)
            ));
            if !assets.iter().any(|asset| asset == &link.page) {
                assets.push(link.page);
            }
        } else {
            out.push_str("[[");
            out.push_str(&after[..end]);
            out.push_str("]]");
        }
        rest = &after[end + 2..];
    }
    out.push_str(rest);
    (out, assets)
}

fn rewrite_obsidian_images(value: &str) -> (String, Vec<String>) {
    let mut out = String::with_capacity(value.len());
    let mut assets = Vec::new();
    let mut cursor = 0;
    while let Some(offset) = value[cursor..].find("![") {
        let start = cursor + offset;
        let Some(label_end) = value[start + 2..].find("](").map(|end| start + 2 + end) else {
            break;
        };
        let destination_start = label_end + 2;
        // A `)` inside `<...>` belongs to the file name.
        let angle_end = value[destination_start..]
            .starts_with('<')
            .then(|| value[destination_start..].find(['>', '\n']))
            .flatten()
            .unwrap_or(0);
        let Some(close) = value[destination_start + angle_end..].find(')') else {
            break;
        };
        let destination_end = destination_start + angle_end + close;
        let inner = &value[destination_start..destination_end];
        let (prefix, destination, suffix) = image_destination(inner);
        out.push_str(&value[cursor..destination_start]);
        if is_relative_image(destination) && !destination.starts_with("assets/obsidian/") {
            out.push_str(prefix);
            out.push_str("assets/obsidian/");
            out.push_str(&asset_key(destination));
            out.push_str(suffix);
            if !assets.iter().any(|asset| asset == destination) {
                assets.push(destination.to_owned());
            }
        } else {
            out.push_str(inner);
        }
        out.push(')');
        cursor = destination_end + 1;
    }
    out.push_str(&value[cursor..]);
    (out, assets)
}

fn image_destination(value: &str) -> (&str, &str, &str) {
    let trimmed = value.trim_start();
    let leading = &value[..value.len() - trimmed.len()];
    if let Some(rest) = trimmed.strip_prefix('<')
        && let Some(end) = rest.find('>')
    {
        return (&value[..leading.len() + 1], &rest[..end], &rest[end..]);
    }
    let end = trimmed.find(char::is_whitespace).unwrap_or(trimmed.len());
    (leading, &trimmed[..end], &trimmed[end..])
}

fn is_relative_image(destination: &str) -> bool {
    !destination.is_empty()
        && !destination.starts_with(['/', '\\', '#'])
        && !destination.to_ascii_lowercase().starts_with("http://")
        && !destination.to_ascii_lowercase().starts_with("https://")
}

/// The path an asset reference gets under its asset folder: separators become
/// `/`, empty and `.` parts go away and `..` turns into `_up`, so two files of
/// one name in different folders stay apart and nothing leaves the folder.
pub fn asset_key(reference: &str) -> String {
    reference
        .split(['/', '\\'])
        .filter(|part| !part.is_empty() && *part != ".")
        .map(|part| if part == ".." { "_up" } else { part })
        .collect::<Vec<_>>()
        .join("/")
}

/// The part of a Logseq reference under its `assets/` folder.
fn logseq_asset_path(reference: &str) -> String {
    let key = asset_key(reference);
    let mut path = key.as_str();
    while let Some(rest) = path.strip_prefix("_up/") {
        path = rest;
    }
    path.strip_prefix("assets/").unwrap_or(path).to_owned()
}

fn push_unique(target: &mut Vec<String>, value: String) {
    if !target.contains(&value) {
        target.push(value);
    }
}

fn asset_basename(path: &str) -> &str {
    path.rsplit(['/', '\\']).next().unwrap_or(path)
}

fn drop_block_refs(value: &str) -> (String, usize) {
    // `echo $((attempts))` in code is no reference.
    let protected = protected_ranges(value);
    let mut out = String::with_capacity(value.len());
    let mut rest = value;
    let mut dropped = 0;
    while let Some(start) = rest.find("((") {
        out.push_str(&rest[..start]);
        let at = value.len() - rest.len() + start;
        if let Some((_, end)) = protected.iter().find(|(a, b)| *a <= at && at < *b) {
            out.push_str(&value[at..*end]);
            rest = &value[*end..];
            continue;
        }
        let after = &rest[start + 2..];
        let Some(end) = after.find("))") else {
            out.push_str(&rest[start..]);
            return (out, dropped);
        };
        let token = after[..end].trim();
        if is_block_ref_token(token) {
            dropped += 1;
        } else {
            out.push_str(&rest[start..start + 2 + end + 2]);
        }
        rest = &after[end + 2..];
    }
    out.push_str(rest);
    (out, dropped)
}

fn is_block_ref_token(value: &str) -> bool {
    value.len() >= 8
        && value
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_'))
}

fn rewrite_asset_destinations(value: &str) -> (String, Vec<String>) {
    const PREFIX: &str = "../assets/";
    let mut out = String::with_capacity(value.len());
    let mut assets = Vec::new();
    let mut cursor = 0;
    while let Some(offset) = value[cursor..].find(PREFIX) {
        let start = cursor + offset;
        let before = &value[..start];
        let angle = before.ends_with("(<");
        if !angle && !before.ends_with('(') {
            out.push_str(&value[cursor..start + PREFIX.len()]);
            cursor = start + PREFIX.len();
            continue;
        }
        let name_start = start + PREFIX.len();
        let rest = &value[name_start..];
        let name_end = if angle {
            rest.find('>')
        } else {
            [closing_bracket(rest), rest.find(char::is_whitespace)]
                .into_iter()
                .flatten()
                .min()
        };
        let name_end = name_end.map_or(value.len(), |offset| name_start + offset);
        let name = &value[name_start..name_end];
        out.push_str(&value[cursor..start]);
        out.push_str("assets/logseq/");
        out.push_str(name);
        let recorded = format!("assets/{}", percent_decode(name));
        if !assets.contains(&recorded) {
            assets.push(recorded);
        }
        cursor = name_end;
    }
    out.push_str(&value[cursor..]);
    (out, assets)
}

fn rewrite_asset_links(value: &str, dialect: SourceDialect) -> String {
    let format = match dialect {
        SourceDialect::Logseq => "logseq",
        SourceDialect::Obsidian => "obsidian",
    };
    let prefix = format!("#link(\"assets/{format}/");
    let mut out = String::with_capacity(value.len());
    let mut cursor = 0;
    while let Some(offset) = value[cursor..].find(&prefix) {
        let start = cursor + offset;
        out.push_str(&value[cursor..start]);
        let path_start = start + "#link(\"".len();
        let Some(path_end) = find_string_end(value, path_start) else {
            out.push_str(&value[start..]);
            return out;
        };
        if !value[path_end..].starts_with("\")[") {
            out.push_str(&value[start..path_end]);
            cursor = path_end;
            continue;
        }
        let content_start = path_end + 3;
        let Some(content_end) = find_bracket_end(value, content_start) else {
            out.push_str(&value[start..]);
            return out;
        };
        let path = percent_decode(&unescape_typst_string(&value[path_start..path_end]));
        let label = &value[content_start..content_end];
        if is_image_path(&path) {
            out.push_str(&format!("#image({})", typst_string(&format!("/{path}"))));
        } else {
            out.push_str(&format!(
                "#tylog.attachment({}, kind: \"file\")[{}]",
                typst_string(&path),
                label
            ));
        }
        cursor = content_end + 1;
    }
    out.push_str(&value[cursor..]);
    out
}

fn find_string_end(value: &str, start: usize) -> Option<usize> {
    let bytes = value.as_bytes();
    let mut index = start;
    while index < bytes.len() {
        match bytes[index] {
            b'\\' => index += 2,
            b'"' => return Some(index),
            _ => index += 1,
        }
    }
    None
}

fn find_bracket_end(value: &str, start: usize) -> Option<usize> {
    let bytes = value.as_bytes();
    let mut depth = 1;
    let mut index = start;
    while index < bytes.len() {
        match bytes[index] {
            b'\\' => index += 2,
            b'[' => {
                depth += 1;
                index += 1;
            }
            b']' => {
                depth -= 1;
                if depth == 0 {
                    return Some(index);
                }
                index += 1;
            }
            _ => index += 1,
        }
    }
    None
}

fn unescape_typst_string(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    let mut characters = value.chars();
    while let Some(character) = characters.next() {
        if character == '\\' {
            if let Some(next) = characters.next() {
                out.push(next);
            }
        } else {
            out.push(character);
        }
    }
    out
}

fn is_image_path(path: &str) -> bool {
    let path = path.split(['?', '#']).next().unwrap_or(path);
    Path::new(path)
        .extension()
        .and_then(|extension| extension.to_str())
        .is_some_and(|extension| {
            matches!(
                extension.to_ascii_lowercase().as_str(),
                "png" | "jpg" | "jpeg" | "gif" | "webp" | "svg"
            )
        })
}

fn is_attachment_target(path: &str) -> bool {
    Path::new(path)
        .extension()
        .and_then(|extension| extension.to_str())
        .is_some_and(|extension| {
            matches!(
                extension.to_ascii_lowercase().as_str(),
                "pdf"
                    | "png"
                    | "jpg"
                    | "jpeg"
                    | "gif"
                    | "webp"
                    | "svg"
                    | "mp3"
                    | "m4a"
                    | "ogg"
                    | "wav"
                    | "mp4"
                    | "mov"
                    | "zip"
                    | "docx"
                    | "xlsx"
                    | "pptx"
            )
        })
}

fn assemble_note(
    dialect: SourceDialect,
    meta: &NoteMeta,
    source_name: &str,
    converted: &str,
) -> String {
    let mut out = String::new();
    out.push_str("#import \"/_system/tylog.typ\" as tylog\n\n");
    out.push_str("#show: tylog.note.with(\n");
    out.push_str(&format!("  id: {},\n", typst_string(&meta.id)));
    out.push_str(&format!("  title: {},\n", typst_string(&meta.title)));
    out.push_str(&format!("  kind: {},\n", typst_string(&meta.kind)));
    out.push_str(&format!(
        "  date: {},\n",
        meta.date
            .as_deref()
            .map(typst_string)
            .unwrap_or_else(|| "none".to_owned())
    ));
    out.push_str(&format!("  tags: {},\n", typst_tuple(&meta.tags)));
    out.push_str(&format!("  aliases: {},\n", typst_tuple(&meta.aliases)));
    out.push_str("  project: none,\n");
    out.push_str(&format!(
        "  properties: (\"import_format\": {}, \"import_source_name\": {}",
        typst_string(match dialect {
            SourceDialect::Logseq => "logseq",
            SourceDialect::Obsidian => "obsidian",
        }),
        typst_string(source_name)
    ));
    // A Typst dictionary rejects a repeated key outright, so the note stops
    // compiling and every reader falls back to source parsing. Logseq pages
    // routinely repeat a property line — one imported daily carried `login::`
    // and `pswrd::` eleven times each, and had been unqueryable ever since.
    // Suffixing keeps every value: dropping the duplicates would silently
    // delete ten of eleven credentials.
    let mut used: HashSet<String> =
        HashSet::from(["import_format".to_owned(), "import_source_name".to_owned()]);
    // The command line importer adds this key to Obsidian notes afterwards.
    if dialect == SourceDialect::Obsidian {
        used.insert("import_source_path".to_owned());
    }
    for (key, value) in &meta.properties {
        if matches!(key.as_str(), "import_format" | "import_source_name") {
            continue;
        }
        let mut unique = key.clone();
        let mut number = 2;
        while !used.insert(unique.clone()) {
            unique = format!("{key}-{number}");
            number += 1;
        }
        out.push_str(&format!(
            ", {}: {}",
            typst_string(&unique),
            typst_string(value)
        ));
    }
    out.push_str(",),\n)\n\n");
    out.push_str(converted);
    out
}

fn typst_tuple(values: &[String]) -> String {
    if values.is_empty() {
        return "()".to_owned();
    }
    let mut tuple = "(".to_owned();
    for value in values {
        tuple.push_str(&typst_string(value));
        tuple.push_str(", ");
    }
    tuple.pop();
    tuple.push(')');
    tuple
}

fn typst_string(value: &str) -> String {
    format!("\"{}\"", value.replace('\\', "\\\\").replace('"', "\\\""))
}

pub fn percent_decode(value: &str) -> String {
    let bytes = value.as_bytes();
    let mut decoded = Vec::with_capacity(bytes.len());
    let mut index = 0;
    while index < bytes.len() {
        if bytes[index] == b'%'
            && index + 2 < bytes.len()
            && let (Some(high), Some(low)) = (hex(bytes[index + 1]), hex(bytes[index + 2]))
        {
            decoded.push(high * 16 + low);
            index += 3;
        } else {
            decoded.push(bytes[index]);
            index += 1;
        }
    }
    String::from_utf8_lossy(&decoded).into_owned()
}

fn hex(byte: u8) -> Option<u8> {
    match byte {
        b'0'..=b'9' => Some(byte - b'0'),
        b'a'..=b'f' => Some(byte - b'a' + 10),
        b'A'..=b'F' => Some(byte - b'A' + 10),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn header_fixture_parity() {
        let meta = NoteMeta {
            id: "fixture-1".to_owned(),
            title: "He said \"hi\"".to_owned(),
            kind: "person".to_owned(),
            date: None,
            tags: vec!["friend".to_owned()],
            aliases: vec!["Fix".to_owned()],
            properties: vec![
                ("import_format".to_owned(), "logseq".to_owned()),
                ("import_source_name".to_owned(), "Fixture.md".to_owned()),
            ],
        };
        let assembled = assemble_note(SourceDialect::Logseq, &meta, "Fixture.md", "");
        let expected = include_str!("../../../spec/fixtures/header/basic.typ");
        let (import, header) = assembled.split_once("\n\n").unwrap();
        assert_eq!(import, "#import \"/_system/tylog.typ\" as tylog");
        assert!(header.starts_with(expected), "header mismatch: {header}");
    }

    #[test]
    fn parses_journal_link_dates() {
        for (input, expected) in [
            ("2024-2-9", Some("2024-02-09")),
            ("2023_08_24 Thursday", Some("2023-08-24")),
            ("20240229", Some("2024-02-29")),
            ("january 1st, 2024", Some("2024-01-01")),
            ("2023-02-30", None),
            ("1899-12-31", None),
            ("2023-13-01", None),
        ] {
            assert_eq!(date_target(input).as_deref(), expected, "{input}");
        }
    }

    #[test]
    fn link_fixtures() {
        struct Fixture {
            name: String,
            dialect: Option<String>,
            md: Option<String>,
            contains: Option<Vec<String>>,
            absent: Option<Vec<String>>,
            targets: Option<Vec<String>>,
            known: Option<bool>,
            todo: Option<String>,
        }
        fn parse(line: &str) -> Result<Fixture, String> {
            let value: serde_json::Value = serde_json::from_str(line).map_err(|e| e.to_string())?;
            let text = |key: &str| value.get(key).and_then(|v| v.as_str()).map(str::to_owned);
            let list = |key: &str| {
                value.get(key).and_then(|v| v.as_array()).map(|items| {
                    items
                        .iter()
                        .filter_map(|i| i.as_str().map(str::to_owned))
                        .collect()
                })
            };
            Ok(Fixture {
                name: text("name").ok_or("missing name")?,
                dialect: text("dialect"),
                md: text("md"),
                contains: list("contains"),
                absent: list("absent"),
                targets: list("targets"),
                known: value.get("known").and_then(|v| v.as_bool()),
                todo: text("todo"),
            })
        }

        let mut failures = Vec::new();
        for (line_number, line) in include_str!("../../../spec/fixtures/links/cases.jsonl")
            .lines()
            .enumerate()
        {
            let fixture: Fixture = match parse(line) {
                Ok(fixture) => fixture,
                Err(error) => {
                    failures.push(format!(
                        "line {}: invalid fixture JSON: {error}",
                        line_number + 1
                    ));
                    continue;
                }
            };
            let Some(markdown) = fixture.md.as_deref() else {
                continue;
            };
            let dialects: Vec<(&str, SourceDialect, &str)> = match fixture.dialect.as_deref() {
                Some("logseq") => vec![("logseq", SourceDialect::Logseq, "pages/Fixture Note.md")],
                Some("obsidian") => vec![("obsidian", SourceDialect::Obsidian, "Fixture Note.md")],
                Some("both") => vec![
                    ("logseq", SourceDialect::Logseq, "pages/Fixture Note.md"),
                    ("obsidian", SourceDialect::Obsidian, "Fixture Note.md"),
                ],
                other => {
                    failures.push(format!(
                        "{}: invalid or missing dialect {other:?}",
                        fixture.name
                    ));
                    continue;
                }
            };

            for (dialect_name, dialect, path) in dialects {
                let mut case_failures = Vec::new();
                match convert_vault_note(dialect, path, markdown) {
                    None => case_failures.push("conversion returned None".to_string()),
                    Some(note) => {
                        for expected in fixture.contains.as_deref().unwrap_or_default() {
                            let expected = expected.replace("{self}", &note.meta.id);
                            if !note.typst.contains(&expected) {
                                case_failures.push(format!("missing substring {expected:?}"));
                            }
                        }
                        for forbidden in fixture.absent.as_deref().unwrap_or_default() {
                            if note.typst.contains(forbidden) {
                                case_failures.push(format!("unexpected substring {forbidden:?}"));
                            }
                        }
                        if let Some(expected) = &fixture.targets {
                            let mut actual = note.wikilink_targets.clone();
                            let mut expected = expected.clone();
                            actual.sort();
                            expected.sort();
                            if actual != expected {
                                case_failures.push(format!(
                                    "targets: expected {expected:?}, got {actual:?}"
                                ));
                            }
                        }
                        if !case_failures.is_empty() {
                            case_failures.push(format!("produced typst: {}", note.typst));
                        }
                    }
                }

                let known = fixture.known.unwrap_or(false);
                if fixture.todo.is_some() && case_failures.is_empty() {
                    failures.push(format!(
                        "{} ({dialect_name}): todo {} now passes; remove the todo tag",
                        fixture.name,
                        fixture.todo.as_deref().unwrap()
                    ));
                } else if !case_failures.is_empty() && !known && fixture.todo.is_none() {
                    failures.push(format!(
                        "{} ({dialect_name}): {}",
                        fixture.name,
                        case_failures.join("; ")
                    ));
                } else if known && case_failures.is_empty() {
                    eprintln!(
                        "known fixture now passes: {} ({dialect_name})",
                        fixture.name
                    );
                }
            }
        }
        if !failures.is_empty() {
            panic!("link fixture failures:\n{}", failures.join("\n"));
        }
    }

    #[test]
    fn escapes_punctuation_immediately_after_wikilinks() {
        for dialect in [SourceDialect::Logseq, SourceDialect::Obsidian] {
            for (markdown, expected) in [
                (
                    "What is a [[Game Engine]](GE)?",
                    "What is a #tylog.ref-note(\"Game Engine\")[Game Engine]\\(GE)?\n",
                ),
                (
                    "[[Transform|transform]].[[Transform|rotation]] = x",
                    "#tylog.ref-note(\"Transform\")[transform]\\.#tylog.ref-note(\"Transform\")[rotation] \\= x\n",
                ),
                (
                    "Has [[Collider|box collider]](or any other type of [[Collider|collider]])",
                    "Has #tylog.ref-note(\"Collider\")[box collider]\\(or any other type of #tylog.ref-note(\"Collider\")[collider])\n",
                ),
            ] {
                let note = convert_vault_note(dialect, "pages/Bugs.md", markdown).unwrap();
                assert_eq!(note.typst.split_once("= Bugs\n\n").unwrap().1, expected);
            }
        }
    }

    #[test]
    fn flattens_wikilinks_inside_bare_urls() {
        for dialect in [SourceDialect::Logseq, SourceDialect::Obsidian] {
            for (markdown, expected) in [
                (
                    "https://assetstore.[[Unity|unity]].com/",
                    "#link(\"https://assetstore.unity.com/\")[https:\\/\\/assetstore.unity.com\\/]\n",
                ),
                (
                    "https://www.sketchuptextureclub.com/[[Texture|textures]]/[[Material|materials]]/metals",
                    "#link(\"https://www.sketchuptextureclub.com/textures/materials/metals\")[https:\\/\\/www.sketchuptextureclub.com\\/textures\\/materials\\/metals]\n",
                ),
            ] {
                let note = convert_vault_note(dialect, "pages/Bugs.md", markdown).unwrap();
                assert_eq!(note.typst.split_once("= Bugs\n\n").unwrap().1, expected);
                assert!(note.wikilink_targets.is_empty());
            }
        }
    }

    #[test]
    fn preserves_markdown_links_with_nested_brackets() {
        for dialect in [SourceDialect::Logseq, SourceDialect::Obsidian] {
            let note = convert_vault_note(
                dialect,
                "pages/Bugs.md",
                "- [LM Studio vs Ollama 2026: 5x Memory Gap [Tested]](https://tech-insider.org/lm-studio-vs-ollama-2026/)",
            ).unwrap();
            assert_eq!(
                note.typst.split_once("= Bugs\n\n").unwrap().1,
                "- #link(\"https://tech-insider.org/lm-studio-vs-ollama-2026/\")[LM Studio vs Ollama 2026: 5x Memory Gap \\[Tested\\]]\n",
            );
        }
    }

    #[test]
    fn converts_logseq_page_end_to_end() {
        let note = convert_logseq_note(
            "pages/Shopping.md",
            "tags:: #A #B\n\n- TODO [#A] buy [[Milk]]\n  SCHEDULED: <2026-08-10 Mon>\n- See [[Milk]]\n- ![x](../assets/pic.png)\n",
        )
        .unwrap();

        assert!(note.typst.contains("  title: \"Shopping\","));
        assert!(note.typst.contains("  kind: \"note\","));
        assert!(note.typst.contains("  date: none,"));
        assert!(note.typst.contains("  tags: (\"A\", \"B\",),"));
        assert!(note.typst.contains("  aliases: (),"));
        assert!(
            note.typst
                .contains("\"import_format\": \"logseq\", \"import_source_name\": \"Shopping.md\"")
        );
        assert!(note.typst.contains("#tylog.task("));
        assert!(
            note.typst
                .contains("status: \"todo\", priority: \"urgent\", scheduled: \"2026-08-10\"")
        );
        assert!(note.typst.contains("#tylog.ref-note(\"Milk\")[Milk]"));
        assert!(note.typst.contains("#image(\"/assets/logseq/pic.png\")"));
        assert_eq!(note.referenced_assets, ["assets/pic.png"]);
    }

    /// The drawer sits between the task and its SCHEDULED: line, so the scan
    /// has to step over it — it used to stop at the first line that was not
    /// SCHEDULED:/DEADLINE:, hiding the date entirely.
    #[test]
    fn org_bookkeeping_is_dropped_and_stops_hiding_scheduled_dates() {
        let markdown = concat!(
            "- DONE Ship it\n",
            ":LOGBOOK:\n",
            "CLOCK: [2025-12-25 Thu 12:33:43]--[2025-12-27 Sat 09:15:31] =>  44:41:48\n",
            "- State \"DONE\" from \"LATER\" [2023-10-01 Sun]\n",
            ":END:\n",
            "SCHEDULED: <2026-08-10 Mon>\n",
            "- Real content\n",
            "-\n",
            "-\n",
        );

        let note = convert_logseq_note("pages/Log.md", markdown).expect("note");

        assert!(!note.typst.contains("LOGBOOK"));
        assert!(!note.typst.contains("CLOCK:"));
        assert!(!note.typst.contains("State \\\""));
        assert!(note.typst.contains("scheduled: \"2026-08-10\""));
        assert!(note.typst.contains("Real content"));
        // The trailing empty blocks every Logseq page ends with are gone, and
        // nothing else picked up a stray bullet.
        assert!(note.typst.trim_end().ends_with("Real content"));
    }

    #[test]
    fn logseq_namespace_filename_becomes_slash_title_unless_overridden() {
        let note = convert_logseq_note("pages/blender___project___X.md", "- body line\n")
            .expect("namespace note");
        assert_eq!(note.meta.title, "blender/project/X");

        let custom = convert_logseq_note(
            "pages/blender___project___X.md",
            "title:: Custom\n- body line\n",
        )
        .expect("custom-title note");
        assert_eq!(custom.meta.title, "Custom");
    }

    /// An unclosed drawer and an orphan :END: both exist in the real vault; a
    /// drawer parser would either leak them or eat everything after the opener.
    /// Time tracking is the whole point of the drawer: the CLOCK records are
    /// the user's own data and must land on the task, not be discarded.
    #[test]
    fn logbook_clock_records_are_captured_onto_the_task() {
        let markdown = concat!(
            "- DONE Ship it\n",
            "  :LOGBOOK:\n",
            "  CLOCK: [2025-12-25 Thu 12:33:43]--[2025-12-27 Sat 09:15:31] =>  44:41:48\n",
            "  CLOCK: [2025-12-28 Sun 10:02:11]\n",
            "  :END:\n",
        );

        let note = convert_logseq_note("pages/Log.md", markdown).expect("note");

        assert!(note.typst.contains(
            r#"properties: ("clocked": (("2025-12-25T12:33:43", "2025-12-27T09:15:31"), ("2025-12-28T10:02:11", none),),)"#
        ));
        assert!(!note.typst.contains("LOGBOOK"));
        assert!(!note.typst.contains("CLOCK:"));
    }

    /// Both damage patterns seen in the real export: Logseq linkified a number
    /// inside the timestamp, and the trailing `=>` duration is unreliable, so
    /// elapsed time is derived from the stamps instead.
    #[test]
    fn damaged_clock_lines_still_parse() {
        let markdown = concat!(
            "- DONE A\n",
            "  :LOGBOOK:\n",
            "  CLOCK: [2023-02-20 Mon 17:08:32]--[2023-02-20 Mon 18:08:32] =>  1:0:00\n",
            "  CLOCK: [2025-12-23 Tue [[11]]:51:04]--[2025-12-23 Tue 13:13:14] =>  01:22:[[10]]\n",
            "  :END:\n",
        );

        let note = convert_logseq_note("pages/Odd.md", markdown).expect("note");

        assert!(
            note.typst
                .contains(r#"("2023-02-20T17:08:32", "2023-02-20T18:08:32")"#)
        );
        assert!(
            note.typst
                .contains(r#"("2025-12-23T11:51:04", "2025-12-23T13:13:14")"#)
        );
    }

    #[test]
    fn unbalanced_drawers_do_not_swallow_content() {
        let note = convert_logseq_note(
            "pages/Odd.md",
            "- before\n:END:\n- middle\n:LOGBOOK:\nCLOCK: x\n- after\n",
        )
        .expect("note");

        assert!(note.typst.contains("before"));
        assert!(note.typst.contains("middle"));
        assert!(note.typst.contains("after"));
        assert!(!note.typst.contains(":END:"));
        assert!(!note.typst.contains("LOGBOOK"));
    }

    #[test]
    fn repeated_property_keys_do_not_break_the_dictionary() {
        // A Typst dictionary rejects a repeated key, so this note stopped
        // compiling and every reader fell back to source parsing. One imported
        // daily in the real vault carried `login::` and `pswrd::` eleven times
        // each and had been unqueryable since the import.
        let note = convert_logseq_note(
            "journals/2025_03_14.md",
            "login:: a@example.com\npswrd:: one\nlogin:: b@example.com\npswrd:: two\n\n- entry",
        )
        .unwrap();
        let typst = assemble_note(SourceDialect::Logseq, &note.meta, "2025_03_14.md", "");

        assert!(typst.contains("\"login\": \"a@example.com\""));
        assert!(typst.contains("\"login-2\": \"b@example.com\""));
        assert!(typst.contains("\"pswrd\": \"one\""));
        assert!(
            typst.contains("\"pswrd-2\": \"two\""),
            "every value survives - dropping duplicates would delete data"
        );
        // And no key appears twice, which is the whole point.
        let keys: Vec<&str> = typst
            .split(", \"")
            .skip(1)
            .filter_map(|part| part.split("\": ").next())
            .collect();
        let mut unique = keys.clone();
        unique.sort_unstable();
        unique.dedup();
        assert_eq!(keys.len(), unique.len(), "duplicate key in {typst}");
    }

    #[test]
    fn maps_logseq_journal_path() {
        let note = convert_logseq_note("journals/2022_01_05.md", "- journal entry").unwrap();
        assert_eq!(note.rel_path, "daily/2022/01/2022-01-05.typ");
        assert_eq!(note.meta.kind, "daily");
        assert_eq!(note.meta.id, "2022-01-05");
    }

    #[test]
    fn converts_obsidian_note_end_to_end() {
        let note = convert_vault_note(
            SourceDialect::Obsidian,
            "folder/sub/Original.md",
            "---\ntitle: Override\ntags: [#one, two]\naliases:\n  - Other\nextra: value\n---\nSee [[Real|Shown]].\n\n![[pic.png]]\n\n![other](folder/other.jpg)\n\n- [ ] waiting\n",
        )
        .unwrap();

        assert_eq!(note.rel_path, "notes/Original.typ");
        assert_eq!(note.meta.title, "Override");
        assert_eq!(note.meta.tags, ["one", "two"]);
        assert_eq!(note.meta.aliases, ["Other"]);
        assert_eq!(note.meta.properties, [("extra".into(), "value".into())]);
        assert!(note.typst.contains("\"import_format\": \"obsidian\""));
        assert!(note.typst.contains("#tylog.ref-note(\"Real\")[Shown]"));
        assert!(note.typst.contains("#image(\"/assets/obsidian/pic.png\")"));
        assert!(
            note.typst
                .contains("#image(\"/assets/obsidian/folder/other.jpg\")")
        );
        assert!(note.typst.contains("☐ waiting"));
        assert_eq!(note.referenced_assets, ["pic.png", "folder/other.jpg"]);
        assert_eq!(note.wikilink_targets, ["Real"]);
    }

    #[test]
    fn parses_logseq_style_frontmatter_lines() {
        let note = convert_vault_note(
            SourceDialect::Obsidian,
            "folder/Logseqish.md",
            "---\ntitle:: \"01 — Intro\"\ntags:: [lecture, intro]\ncreated:: 2026-05-26\n---\nbody\n",
        )
        .unwrap();

        assert_eq!(note.meta.title, "01 — Intro");
        assert_eq!(note.meta.tags, ["lecture", "intro"]);
        assert_eq!(
            note.meta.properties,
            [("created".into(), "2026-05-26".into())]
        );
    }

    #[test]
    fn maps_obsidian_journal_path() {
        let note = convert_vault_note(
            SourceDialect::Obsidian,
            "daily notes/2024-05-01.md",
            "journal entry",
        )
        .unwrap();

        assert_eq!(note.rel_path, "daily/2024/05/2024-05-01.typ");
        assert_eq!(note.meta.kind, "daily");
        assert_eq!(note.meta.id, "2024-05-01");
        assert_eq!(note.meta.title, "2024-05-01");
    }

    #[test]
    fn converts_logseq_pipe_alias() {
        let note = convert_logseq_note(
            "pages/List.md",
            "- Buy [[Milk|молоко]]\n- TODO [[Eggs|яйца]]",
        )
        .unwrap();

        assert!(note.typst.contains("#tylog.ref-note(\"Milk\")[молоко]"));
        assert!(note.typst.contains("text: \"яйца\""));
        assert!(note.wikilink_targets.iter().any(|target| target == "Milk"));
        assert!(note.wikilink_targets.iter().any(|target| target == "Eggs"));
    }

    #[test]
    fn skips_empty_bullets() {
        assert!(convert_logseq_note("pages/Empty.md", "- \n-").is_none());
    }

    #[test]
    fn converts_logseq_highlights() {
        let note = convert_logseq_note("pages/Highlights.md", "- ==marked== and ^^also^^").unwrap();

        assert!(note.typst.contains("#highlight[marked]"));
        assert!(note.typst.contains("#highlight[also]"));
    }

    #[test]
    fn imported_math_compiles() {
        // Typst math is not LaTeX: one formula that does not compile breaks the
        // whole note (W45.24), so each converted line is compiled on its own.
        if std::process::Command::new("typst")
            .arg("--version")
            .output()
            .is_err()
        {
            return;
        }
        let dir = std::env::temp_dir().join(format!("anthorum_math_{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        for formula in [
            r"$E = mc^2$",
            r"$\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}$",
            r"$e^{i\pi} + 1 = 0$",
            r"$x\frac{a}{b}$",
            r"$a\sqrt{2}$",
            r"$x^\alpha$",
            r"$x_{ij}^2$",
            r"$x2 + y3$",
            r"$\alpha\beta$",
            r"$\sum_{i=1}^{n} i = \frac{n(n+1)}{2}$",
            r"$a \le b \ne c \to d$",
            r"$$\Delta = b^2 - 4ac$$",
            r"$\mathbb{R}^n$",
            r"$10, MRR $",
            r"$h8iB$",
            r"`$a$` and $b$",
            r"$\left( x \right)$",
            r"$a\;b\ c$",
            r"$\{x\}$",
            r"$x^{$",
            r"$\pi r^2$",
            r"$2\pi$",
        ] {
            let note = convert_logseq_note("pages/M.md", &format!("- {formula}")).unwrap();
            let body = note
                .typst
                .lines()
                .filter(|line| line.starts_with("- "))
                .collect::<Vec<_>>()
                .join("\n");
            let page = dir.join("page.typ");
            std::fs::write(&page, &body).unwrap();
            let result = std::process::Command::new("typst")
                .args([
                    "compile",
                    page.to_str().unwrap(),
                    dir.join("page.pdf").to_str().unwrap(),
                ])
                .output()
                .unwrap();
            assert!(
                result.status.success(),
                "{formula} -> {body}: {}",
                String::from_utf8_lossy(&result.stderr)
            );
        }
        std::fs::remove_dir_all(&dir).ok();
    }

    #[test]
    fn preserves_logseq_math() {
        let note = convert_logseq_note("pages/Math.md", "- $E = mc^2$\n- $$\\int x$$").unwrap();

        assert!(note.typst.contains("$E = m c^2$"));
        assert!(!note.typst.contains("\\$E \\= m c^2\\$"));
        assert!(note.typst.contains("$ integral x $"));
    }

    #[test]
    fn promotes_logseq_bullet_headings() {
        let note = convert_logseq_note("pages/Heading.md", "- # Section\n- body line").unwrap();

        assert!(note.typst.lines().any(|line| line == "= Section"));
        assert!(note.typst.lines().any(|line| line == "- body line"));
    }

    #[test]
    fn strips_logseq_image_sizing_hints() {
        let note =
            convert_logseq_note("pages/Image.md", "- ![x](../assets/p.png){:width 320}").unwrap();

        assert!(!note.typst.contains("{:width"));
        assert!(note.typst.contains("#image(\"/assets/logseq/p.png\")"));
    }

    #[test]
    fn converts_logseq_order_list_property() {
        let note = convert_logseq_note(
            "pages/List.md",
            "- logseq.order-list-type:: number\n- First\n  - nested\n- Second\n- Third",
        )
        .unwrap();

        assert!(!note.typst.contains("order-list-type"));
        assert!(note.typst.contains("+ First"));
        assert!(note.typst.contains("- nested"));
        // The shallow bullet splits the list; the second part keeps its number.
        assert!(note.typst.contains("2. Second"));
        assert!(note.typst.contains("+ Third"));
    }

    #[test]
    fn resolves_same_file_logseq_block_refs() {
        let note = convert_logseq_note(
            "pages/Refs.md",
            "- The target block [[topic]]\n  id:: abc12345-6789\n- see ((abc12345-6789))\n- missing ((deadbeef-0000))",
        )
        .unwrap();

        assert!(
            note.typst
                .contains("see The target block #tylog.ref-note(\"topic\")[topic]")
        );
        assert!(note.typst.contains("- missing"));
        assert!(!note.typst.contains("deadbeef-0000"));
        assert_eq!(note.dropped_block_refs, 1);
    }

    fn obsidian(markdown: &str) -> ConvertedNote {
        convert_vault_note(SourceDialect::Obsidian, "Note.md", markdown).unwrap()
    }

    fn logseq(markdown: &str) -> ConvertedNote {
        convert_logseq_note("pages/Note.md", markdown).unwrap()
    }

    /// The `.typ` files are also what anthorum_core's Mermaid reader is tested
    /// on (`test/diagram/mermaid_import_test.dart`).
    #[test]
    fn a_mermaid_block_keeps_its_lines() {
        for (note, expected) in [
            (
                obsidian(include_str!("../../../spec/fixtures/mermaid/obsidian.md")),
                include_str!("../../../spec/fixtures/mermaid/obsidian.typ"),
            ),
            (
                logseq(include_str!("../../../spec/fixtures/mermaid/logseq.md")),
                include_str!("../../../spec/fixtures/mermaid/logseq.typ"),
            ),
        ] {
            let (_, body) = note.typst.split_once(",),\n)\n\n").unwrap();
            assert_eq!(body, expected);
        }
    }

    #[test]
    fn asset_keys_keep_folders_apart() {
        assert_eq!(asset_key("./a//b\\..\\c.png"), "a/b/_up/c.png");
        let note = obsidian(
            "![[one/pic.png]]\n\n![x](two/pic.png)\n\n![[my pics/a (1).png]]\n\n![y](<b (2).png>)\n\n[[docs/f.pdf]]",
        );
        for path in [
            "#image(\"/assets/obsidian/one/pic.png\")",
            "#image(\"/assets/obsidian/two/pic.png\")",
            "#image(\"/assets/obsidian/my pics/a (1).png\")",
            "#image(\"/assets/obsidian/b (2).png\")",
            "#tylog.attachment(\"assets/obsidian/docs/f.pdf\"",
        ] {
            assert!(note.typst.contains(path), "{path}: {}", note.typst);
        }
    }

    #[test]
    fn attachment_wikilinks_are_referenced_assets() {
        let note = obsidian("[[docs/f.pdf]] and [[docs/f.pdf|again]] and ![[A.png]] ![[a.png]]");
        assert_eq!(note.referenced_assets, ["A.png", "a.png", "docs/f.pdf"]);

        let note = logseq("- [[../assets/sub/f.pdf]] [[g.zip]] [x](../assets/g.zip)");
        assert_eq!(note.referenced_assets, ["assets/g.zip", "assets/sub/f.pdf"]);
        assert!(
            note.typst.contains("\"assets/logseq/sub/f.pdf\""),
            "{}",
            note.typst
        );
    }

    #[test]
    fn every_property_key_is_unique() {
        let meta = NoteMeta {
            properties: ["x", "x", "x-2", "import_source_path"]
                .map(|key| (key.to_owned(), "v".to_owned()))
                .to_vec(),
            ..obsidian("body").meta
        };
        let typst = assemble_note(SourceDialect::Obsidian, &meta, "Note.md", "");
        for key in ["x", "x-2", "x-2-2", "import_source_path-2"] {
            assert_eq!(typst.matches(&format!("\"{key}\": ")).count(), 1, "{typst}");
        }
    }

    #[test]
    fn code_and_comments_are_left_alone() {
        let code = "{{query x}}\nTODO\n- TODO task\nCLOCK: [x]\n:END:\nid:: abc\n==a== ^^b^^";
        for markdown in [
            format!("- text\n\n```\n{code}\n```\n"),
            format!("- text\n\n<!--\n{code}\n-->\n"),
        ] {
            let (converted, tasks, _) = extract_tasks(&markdown, &mut Vec::new());
            assert!(tasks.is_empty(), "{converted}");
            assert_eq!(rewrite_macros(&markdown).1, 0);
            assert!(extract_highlights(&markdown).1.is_empty());
            assert_eq!(strip_logseq_noise(&markdown), markdown.trim_end());
        }
        let note = logseq("- ```\n  id:: abc\n  CLOCK: x\n  ```\n- run `{{a}} ==b==`");
        for kept in ["id:: abc", "CLOCK: x", "{{a}} ==b=="] {
            assert!(note.typst.contains(kept), "{kept}: {}", note.typst);
        }
        // `<!--` inside code is not a comment.
        assert!(
            logseq("- `<!--`\n- TODO task")
                .typst
                .contains("#tylog.task(")
        );
    }

    #[test]
    fn commas_inside_quotes_do_not_split_inline_lists() {
        let note = obsidian("---\naliases: [\"red, blue\", 'a, b', don't, c]\n---\nbody");
        assert_eq!(note.meta.aliases, ["red, blue", "a, b", "don't", "c"]);
    }

    #[test]
    fn a_quoted_property_value_is_one_item() {
        let note = logseq("alias:: \"Doe, Jane\", JD\ntags:: \"red, blue\", c\n\n- body");
        assert_eq!(note.meta.aliases, ["Doe, Jane", "JD"]);
        assert_eq!(note.meta.tags, ["red, blue", "c"]);
        assert_eq!(parse_list("#a #b"), ["a", "b"]);
        assert_eq!(parse_list("[[a]] [[b]]"), ["a", "b"]);
        assert_eq!(parse_list("\"one\""), ["one"]);
        assert_eq!(parse_list("'90s, '80s"), ["'90s", "'80s"]);
    }

    #[test]
    fn inline_tags_become_tags() {
        for note in [
            obsidian("#plan A #to-do/home, (see [x](a.md#part)) and #été.\n\n# Head\n"),
            logseq("- #plan A #to-do/home, (see [x](a.md#part)) and #été.\n- # Head"),
        ] {
            for tag in ["plan", "to-do/home", "été"] {
                let call = format!("#tylog.tag(\"{tag}\")");
                assert!(note.typst.contains(&call), "{call}: {}", note.typst);
            }
            assert!(note.typst.contains("Head"), "{}", note.typst);
            assert!(!note.typst.contains("QQTAG"), "{}", note.typst);
        }
        let note = logseq("- ==a #b==");
        assert!(
            note.typst.contains("#highlight[a #tylog.tag(\"b\")]"),
            "{}",
            note.typst
        );
    }

    #[test]
    fn what_only_looks_like_a_tag_stays() {
        for text in [
            "no. #12 a#b https://example.org/#c",
            "`x #y` and [[Page #y]] and [t #y](u.md \"v #y\")",
            "```\n #y\n```",
            "{{query #y}} <a title=\"b #y\">c</a>",
            "\\#y",
        ] {
            assert!(extract_tags(text).1.is_empty(), "{text}");
        }
    }

    #[test]
    fn a_page_with_values_alone_is_kept() {
        let note = convert_logseq_note("pages/Ann.md", "email:: ann@example.org\nalias:: Annie\n")
            .unwrap();
        assert!(note.typst.contains("ann@example.org"), "{}", note.typst);
        assert_eq!(note.meta.aliases, ["Annie"]);
        assert!(convert_logseq_note("pages/Empty.md", "-\n").is_none());
    }

    #[test]
    fn code_and_colons_in_text_stay() {
        let source = "- Use std::vector here\n- std::vector is fast\n- `((some_flag))` and ((0123456789ab))\n- ```sh\n  echo $((attempts))\n  ```\n";
        let note = convert_logseq_note("pages/Code.md", source).unwrap();
        assert!(
            note.meta.properties.is_empty(),
            "{:?}",
            note.meta.properties
        );
        for text in [
            "std::vector here",
            "std::vector is",
            "((some_flag))",
            "$((attempts))",
        ] {
            assert!(note.typst.contains(text), "{text}: {}", note.typst);
        }
        assert!(!note.typst.contains("0123456789ab"));
        assert_eq!(note.dropped_block_refs, 1);
    }

    #[test]
    fn a_picture_on_a_task_comes_along() {
        let note = convert_logseq_note(
            "pages/T.md",
            "- TODO check ![scan](../assets/scan%201.png) and [bill](<../assets/a b.pdf>) [site](https://example.org)\n\t- child\n- DONE ![](../assets/x.png)\n",
        )
        .unwrap();
        assert_eq!(
            note.referenced_assets,
            ["assets/scan 1.png", "assets/a b.pdf", "assets/x.png"]
        );
        for part in [
            "text: \"check scan and bill [site](https://example.org)\"",
            "#image(\"/assets/logseq/scan 1.png\")",
            "text: \"x.png\"",
            "child",
        ] {
            assert!(note.typst.contains(part), "{part}: {}", note.typst);
        }

        let note = convert_logseq_note(
            "pages/T.md",
            "- TODO ![](../assets/image_(1)_0.png) then ![b](../assets/b.png)\n",
        )
        .unwrap();
        assert_eq!(
            note.referenced_assets,
            ["assets/image_(1)_0.png", "assets/b.png"]
        );
        for part in [
            "text: \"image_(1)_0.png then b\"",
            "#image(\"/assets/logseq/image_(1)_0.png\")",
        ] {
            assert!(note.typst.contains(part), "{part}: {}", note.typst);
        }
    }
}
