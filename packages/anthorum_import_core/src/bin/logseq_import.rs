use std::collections::{BTreeMap, BTreeSet, HashSet};
use std::env;
use std::error::Error;
use std::ffi::{OsStr, OsString};
use std::fs::{self, OpenOptions};
use std::io::{self, Write};
use std::path::{Component, Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};

use anthorum_import_core::vault_import::{
    ConvertedNote, SourceDialect, asset_key, convert_logseq_note, convert_vault_note,
    percent_decode,
};

struct WorkNote {
    source_rel: String,
    key: String,
    note: ConvertedNote,
    append: bool,
}

#[derive(Default)]
struct Report {
    pages: usize,
    journals: usize,
    appended: usize,
    skipped_empty: usize,
    unchanged: usize,
    assets_copied: usize,
    assets_missing: usize,
    dropped_block_refs: usize,
    stripped_macros: usize,
}

fn main() {
    let arguments = env::args_os().skip(1).collect();
    if let Err(error) = run(arguments, &mut io::stdout().lock()) {
        eprintln!("logseq_import: {error}");
        std::process::exit(1);
    }
}

fn run(mut arguments: Vec<OsString>, out: &mut dyn Write) -> Result<(), Box<dyn Error>> {
    let mut dry_run = false;
    let mut obsidian: Option<String> = None;
    let mut only: Option<HashSet<String>> = None;
    let mut assets_from: Option<PathBuf> = None;
    let mut positional = Vec::new();
    while !arguments.is_empty() {
        let argument = arguments.remove(0);
        match argument.to_str() {
            Some("--dry-run") => dry_run = true,
            // ponytail: Obsidian mode takes one vault tag per run; loop in the shell for several vaults.
            Some("--obsidian") if !arguments.is_empty() => {
                obsidian = Some(vault_tag(arguments.remove(0))?);
            }
            Some("--assets-from") if !arguments.is_empty() => {
                assets_from = Some(PathBuf::from(arguments.remove(0)));
            }
            Some("--only") if !arguments.is_empty() => {
                let list = fs::read_to_string(arguments.remove(0))?;
                only = Some(list.lines().map(str::to_owned).collect());
            }
            _ => positional.push(argument),
        }
    }
    let [source_root, target_root] = positional.as_slice() else {
        return Err("usage: logseq_import <vault_dir> <anthorum_vault_dir> [--dry-run] [--obsidian <tag> [--only <rel-path-list>] [--assets-from <dir>]]".into());
    };
    let (source_root, target_root) = (PathBuf::from(source_root), PathBuf::from(target_root));
    if !source_root.is_dir() {
        return Err(format!("source vault does not exist: {}", source_root.display()).into());
    }
    if !dry_run
        && !target_root.join(".anthorum/settings.json").exists()
        && !target_root.join(".tylog/settings.json").exists()
    {
        return Err(format!("target is not an Anthorum vault: {}", target_root.display()).into());
    }

    let mut report = Report::default();
    let mut notes = Vec::new();
    let files = match &obsidian {
        Some(_) => obsidian_files(&source_root, only.as_ref())?,
        None => source_files(&source_root)?,
    };
    let already = imported_sources(&target_root);
    let graph = graph_name(&fs::canonicalize(&source_root)?);
    for (source_rel, source_path, is_journal) in files {
        let bytes = fs::read(&source_path)?;
        let markdown = String::from_utf8_lossy(&bytes).into_owned();
        let source = match &obsidian {
            Some(tag) => format!("{tag}/{source_rel}"),
            // Every graph has a `journals/2024_05_01.md`.
            None => format!("{graph}/{source_rel}"),
        };
        let key = import_key(&source);
        // Logseq pages are not stamped, so only its journals are recognised.
        if (obsidian.is_some() || is_journal) && already.contains(&key) {
            report.unchanged += 1;
            continue;
        }
        let note = match &obsidian {
            Some(tag) => convert_vault_note(SourceDialect::Obsidian, &source, &markdown)
                .map(|note| stamp_obsidian(note, tag, &key)),
            None => convert_logseq_note(&source_rel, &markdown).map(|mut note| {
                if note.meta.kind == "daily" {
                    stamp_source(&mut note, "logseq", &key);
                }
                note
            }),
        };
        let Some(note) = note else {
            report.skipped_empty += 1;
            continue;
        };
        // Earlier versions wrote the day without its graph, and the graph's
        // folder can have another name since.
        if is_journal
            && has_day(&already, &import_key(&source_rel))
            && is_in(&source_root, &target_root, &note)
        {
            report.unchanged += 1;
            continue;
        }
        if is_journal {
            report.journals += 1;
        } else {
            report.pages += 1;
        }
        report.dropped_block_refs += note.dropped_block_refs;
        report.stripped_macros += note.stripped_macros;
        notes.push(WorkNote {
            source_rel,
            key,
            note,
            append: false,
        });
    }

    assign_output_paths(&mut notes, &target_root);
    let assets = match &obsidian {
        Some(tag) => plan_obsidian_assets(
            &source_root,
            assets_from.as_deref(),
            &target_root,
            tag,
            &mut notes,
            &mut report,
            out,
        )?,
        None => plan_assets(&source_root, &target_root, &graph, &mut notes, &mut report),
    };
    report.assets_copied = assets.len();
    report.appended = notes.iter().filter(|work| work.append).count();
    let unresolved = unresolved_wikilinks(&target_root, &notes)?;

    // The whole plan is printed before anything is written.
    for (source, target) in &assets {
        writeln!(out, "copy {} -> {target}", source.display())?;
    }
    for work in &notes {
        let action = if work.append { "append" } else { "write" };
        writeln!(
            out,
            "{action} {} -> {}",
            work.source_rel, work.note.rel_path
        )?;
    }
    if !dry_run {
        for (source, target) in &assets {
            create_file(&target_root.join(target), &fs::read(source)?)?;
        }
        for work in &notes {
            let target = target_root.join(&work.note.rel_path);
            if work.append {
                append_note(&target, &appended_block(work, obsidian.is_some()))?;
            } else {
                create_file(&target, work.note.typst.as_bytes())?;
            }
        }
    }
    print_report(out, &report, &unresolved, &notes)?;
    Ok(())
}

/// The `--obsidian` value: one plain folder name, used in text and in paths.
fn vault_tag(value: OsString) -> Result<String, String> {
    let invalid = |tag: &str| format!("--obsidian needs a plain folder name, not {tag:?}");
    let tag = value
        .into_string()
        .map_err(|value| invalid(&value.to_string_lossy()))?;
    let forbidden = |c: char| matches!(c, '/' | '\\' | '"' | '\'') || c.is_control();
    if matches!(tag.as_str(), "" | "." | "..")
        || tag.contains(forbidden)
        || Path::new(&tag).file_name() != Some(OsStr::new(&tag))
    {
        return Err(invalid(&tag));
    }
    Ok(tag)
}

/// A source path as it can stand in a Typst string and on a comment line.
/// The folder's name, and a number for where it is: two graphs can both be
/// called `notes`, and a day of the second must not count as imported.
fn graph_name(root: &Path) -> String {
    let name = root.file_name().unwrap_or_default().to_string_lossy();
    // FNV-1a: the same number in every version of the program.
    let place = root
        .to_string_lossy()
        .bytes()
        .fold(0x811c_9dc5_u32, |hash, byte| {
            (hash ^ u32::from(byte)).wrapping_mul(0x0100_0193)
        });
    format!("{name}-{place:08x}")
}

fn import_key(source: &str) -> String {
    source.replace(|c: char| matches!(c, '"' | '\\') || c.is_control(), "")
}

fn appended_block(work: &WorkNote, obsidian: bool) -> String {
    let app = if obsidian { "Obsidian" } else { "Logseq" };
    format!(
        "\n== From {app}\n// import_source_path: \"{}\"\n\n{}",
        work.key,
        note_body(&work.note.typst)
    )
}

/// A complete file beside `target`, to be moved into place.
fn temporary_file(target: &Path, bytes: &[u8]) -> io::Result<PathBuf> {
    static NEXT: AtomicUsize = AtomicUsize::new(0);
    let parent = target.parent().unwrap_or(Path::new("."));
    fs::create_dir_all(parent)?;
    let path = parent.join(format!(
        ".import-{}-{}.tmp",
        std::process::id(),
        NEXT.fetch_add(1, Ordering::Relaxed)
    ));
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&path)?;
    if let Err(error) = file.write_all(bytes).and_then(|()| file.sync_all()) {
        let _ = fs::remove_file(&path);
        return Err(error);
    }
    Ok(path)
}

/// Whether the day at `source` was imported from any graph.
fn has_day(already: &HashSet<String>, source: &str) -> bool {
    already.iter().any(|key| {
        key.strip_suffix(source)
            .is_some_and(|graph| graph.is_empty() || graph.ends_with('/'))
    })
}

/// Whether the vault's page of `note` holds every line of it, and its pictures.
/// When one is missing the day may be another graph's: a day twice is better
/// than one left out.
fn is_in(source_root: &Path, target_root: &Path, note: &ConvertedNote) -> bool {
    let Ok(page) = fs::read_to_string(target_root.join(&note.rel_path)) else {
        return false;
    };
    let lines: HashSet<_> = page.lines().map(without_graph_folder).collect();
    note_body(&note.typst)
        .lines()
        .map(without_graph_folder)
        .all(|line| line.is_empty() || lines.contains(&line))
        && note.referenced_assets.iter().all(|asset| {
            let Ok(bytes) = fs::read(source_root.join(asset)) else {
                return true;
            };
            let name = Path::new(asset).file_name();
            // A task keeps only the name of its picture.
            if !shown(&note.typst).any(|path| Path::new(path).file_name() == name) {
                return true;
            }
            shown(&page)
                .filter(|path| Path::new(path).file_name() == name)
                .filter_map(|path| fs::read(target_root.join(FOLDER).join(path)).ok())
                .any(|there| there == bytes)
        })
}

/// The files of the import that `page` shows, below `assets/logseq/`.
fn shown(page: &str) -> impl Iterator<Item = &str> {
    page.split(FOLDER)
        .skip(1)
        .filter_map(|rest| rest.split('"').next())
}

const FOLDER: &str = "assets/logseq/";

/// `line` with each asset of the import directly in `assets/logseq/`: the
/// folder in between is the graph's name, which can change between imports.
fn without_graph_folder(line: &str) -> String {
    let mut parts = line.trim().split(FOLDER);
    let mut out = parts.next().unwrap_or_default().to_owned();
    for part in parts {
        let end = part.find('"').unwrap_or(part.len());
        let name = part[..end].rfind('/').map_or(0, |slash| slash + 1);
        out.push_str(FOLDER);
        out.push_str(&part[name..]);
    }
    out
}

/// Writes a new file in one step and fails if `target` exists.
fn create_file(target: &Path, bytes: &[u8]) -> io::Result<()> {
    let temporary = temporary_file(target, bytes)?;
    // A hard link, unlike a rename, never replaces a file.
    let result = match fs::hard_link(&temporary, target) {
        Err(error) if error.kind() != io::ErrorKind::AlreadyExists => {
            // No hard links here (exFAT, some shares): claim the name, then rename.
            OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(target)
                .and_then(|_| fs::rename(&temporary, target))
        }
        result => result,
    };
    let _ = fs::remove_file(&temporary);
    result.map_err(|error| io::Error::new(error.kind(), format!("{}: {error}", target.display())))
}

fn append_note(target: &Path, block: &str) -> io::Result<()> {
    let before = fs::read(target)?;
    let mut text = before.clone();
    text.extend_from_slice(block.as_bytes());
    replace_file(target, &before, &text)
}

/// Replaces `target` in one step, unless it no longer reads as `before`.
fn replace_file(target: &Path, before: &[u8], text: &[u8]) -> io::Result<()> {
    let temporary = temporary_file(target, text)?;
    let result = fs::metadata(target)
        .and_then(|metadata| fs::set_permissions(&temporary, metadata.permissions()))
        .and_then(|()| {
            if fs::read(target)? != before {
                return Err(io::Error::other(format!(
                    "{} changed during the import; run it again",
                    target.display()
                )));
            }
            fs::rename(&temporary, target)
        });
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result
}

fn source_files(source_root: &Path) -> io::Result<Vec<(String, PathBuf, bool)>> {
    let mut files = Vec::new();
    for (directory, is_journal) in [("pages", false), ("journals", true)] {
        let path = source_root.join(directory);
        let entries = match fs::read_dir(path) {
            Ok(entries) => entries,
            Err(error) if error.kind() == io::ErrorKind::NotFound => continue,
            Err(error) => return Err(error),
        };
        for entry in entries {
            let entry = entry?;
            if !entry.file_type()?.is_file()
                || !entry
                    .path()
                    .extension()
                    .and_then(OsStr::to_str)
                    .is_some_and(|extension| extension.eq_ignore_ascii_case("md"))
            {
                continue;
            }
            let name = entry.file_name().to_string_lossy().into_owned();
            files.push((format!("{directory}/{name}"), entry.path(), is_journal));
        }
    }
    files.sort_by(|left, right| left.0.cmp(&right.0));
    Ok(files)
}

fn assign_output_paths(notes: &mut [WorkNote], target_root: &Path) {
    let mut used = HashSet::new();
    for work in notes {
        let canonical = PathBuf::from(&work.note.rel_path);
        let target = target_root.join(&canonical);
        if work.note.meta.kind == "daily" && target.exists() && used.insert(canonical.clone()) {
            work.append = true;
            continue;
        }

        let mut candidate = canonical.clone();
        let mut number = 2;
        while target_root.join(&candidate).exists() || used.contains(&candidate) {
            candidate = suffixed_path(&canonical, number);
            number += 1;
        }
        used.insert(candidate.clone());
        work.note.rel_path = candidate.to_string_lossy().replace('\\', "/");
    }
}

fn suffixed_path(path: &Path, number: usize) -> PathBuf {
    let stem = path.file_stem().and_then(OsStr::to_str).unwrap_or_default();
    path.with_file_name(format!("{stem} ({number}).typ"))
}

fn note_body(typst: &str) -> &str {
    let Some(heading) = typst.find("\n= ").map(|index| index + 1) else {
        return typst;
    };
    let Some(end) = typst[heading..].find('\n').map(|index| heading + index + 1) else {
        return "";
    };
    typst[end..].trim_start_matches('\n')
}

/// `(source file, target path in the vault)` for each asset still to copy.
fn plan_assets(
    source_root: &Path,
    target_root: &Path,
    graph: &str,
    notes: &mut [WorkNote],
    report: &mut Report,
) -> Vec<(PathBuf, String)> {
    let assets: BTreeSet<_> = notes
        .iter()
        .flat_map(|work| work.note.referenced_assets.iter().cloned())
        .collect();
    let mut plan = Vec::new();
    for asset in assets {
        let Some(name) = asset.strip_prefix("assets/").and_then(safe_relative_path) else {
            report.assets_missing += 1;
            continue;
        };
        let source = source_root.join("assets").join(&name);
        let slashed = |path: PathBuf| path.to_string_lossy().replace('\\', "/");
        if !source.is_file() {
            report.assets_missing += 1;
            continue;
        }
        let mut target = slashed(Path::new("assets/logseq").join(&name));
        let bytes = fs::read(&source).ok();
        let taken = |target: &str| {
            let file = target_root.join(target);
            file.exists() && fs::read(file).ok() != bytes
        };
        if taken(&target) {
            // Another graph has a file of this name, or this picture changed
            // since an earlier import: it gets a folder of its own, and the
            // notes show that.
            let folder = |n: usize| match n {
                1 => graph.to_owned(),
                n => format!("{graph}-{n}"),
            };
            let own = (1..)
                .map(|n| slashed(Path::new("assets/logseq").join(folder(n)).join(&name)))
                .find(|own| !taken(own))
                .expect("some folder is free");
            for work in notes.iter_mut() {
                work.note.typst = work
                    .note
                    .typst
                    .replace(&format!("{target}\""), &format!("{own}\""));
            }
            target = own;
        }
        if !target_root.join(&target).exists() {
            plan.push((source, target));
        }
    }
    plan
}

fn safe_relative_path(value: &str) -> Option<PathBuf> {
    let path = Path::new(value);
    path.components()
        .all(|component| matches!(component, Component::Normal(_)))
        .then(|| path.to_owned())
}

fn unresolved_wikilinks(target_root: &Path, notes: &[WorkNote]) -> io::Result<Vec<String>> {
    let mut resolved = BTreeSet::new();
    for work in notes {
        resolved.insert(work.note.meta.title.to_lowercase());
        resolved.extend(
            work.note
                .meta
                .aliases
                .iter()
                .map(|alias| alias.to_lowercase()),
        );
        if let Some(date) = &work.note.meta.date {
            resolved.insert(date.to_lowercase());
        }
        // Planned files count as present, so a dry run lists what a real run does.
        if let Some(stem) = Path::new(&work.note.rel_path).file_stem() {
            resolved.insert(stem.to_string_lossy().to_lowercase());
        }
    }
    for directory in ["notes", "articles", "projects", "daily"] {
        collect_typst_stems(&target_root.join(directory), &mut resolved)?;
    }

    let mut unresolved = BTreeMap::new();
    for target in notes
        .iter()
        .flat_map(|work| work.note.wikilink_targets.iter())
    {
        let folded = target.to_lowercase();
        if !resolved.contains(&folded) {
            unresolved.entry(folded).or_insert_with(|| target.clone());
        }
    }
    Ok(unresolved.into_values().collect())
}

fn collect_typst_stems(directory: &Path, resolved: &mut BTreeSet<String>) -> io::Result<()> {
    let entries = match fs::read_dir(directory) {
        Ok(entries) => entries,
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(error),
    };
    for entry in entries {
        let entry = entry?;
        let file_type = entry.file_type()?;
        if file_type.is_dir() {
            collect_typst_stems(&entry.path(), resolved)?;
        } else if file_type.is_file()
            && entry
                .path()
                .extension()
                .and_then(OsStr::to_str)
                .is_some_and(|extension| extension.eq_ignore_ascii_case("typ"))
            && let Some(stem) = entry.path().file_stem().and_then(OsStr::to_str)
        {
            resolved.insert(stem.to_lowercase());
        }
    }
    Ok(())
}

fn print_report(
    out: &mut dyn Write,
    report: &Report,
    unresolved: &[String],
    notes: &[WorkNote],
) -> io::Result<()> {
    writeln!(out, "pages converted: {}", report.pages)?;
    writeln!(out, "journals converted: {}", report.journals)?;
    writeln!(out, "journals appended-to-existing: {}", report.appended)?;
    writeln!(out, "files skipped-empty: {}", report.skipped_empty)?;
    writeln!(out, "unchanged (already imported): {}", report.unchanged)?;
    writeln!(out, "assets copied: {}", report.assets_copied)?;
    writeln!(out, "assets missing: {}", report.assets_missing)?;
    writeln!(out, "unresolved wikilink targets: {}", unresolved.len())?;
    for target in unresolved.iter().take(50) {
        writeln!(out, "- {target}")?;
    }
    writeln!(out, "dropped block refs: {}", report.dropped_block_refs)?;
    writeln!(out, "stripped macros: {}", report.stripped_macros)?;
    for work in notes {
        for diagnostic in &work.note.diagnostics {
            writeln!(out, "{}: {}", work.source_rel, diagnostic)?;
        }
    }
    Ok(())
}

/// Every `.md` under `root` outside dot-directories; `--only` narrows by relative path.
fn obsidian_files(
    root: &Path,
    only: Option<&HashSet<String>>,
) -> io::Result<Vec<(String, PathBuf, bool)>> {
    fn walk(dir: &Path, root: &Path, out: &mut Vec<(String, PathBuf, bool)>) -> io::Result<()> {
        for entry in fs::read_dir(dir)? {
            let entry = entry?;
            let path = entry.path();
            if entry.file_name().to_string_lossy().starts_with('.') {
                continue;
            }
            if entry.file_type()?.is_dir() {
                walk(&path, root, out)?;
            } else if path.extension().and_then(OsStr::to_str) == Some("md") {
                let rel = path
                    .strip_prefix(root)
                    .unwrap()
                    .to_string_lossy()
                    .replace('\\', "/");
                out.push((rel, path, false));
            }
        }
        Ok(())
    }
    let mut files = Vec::new();
    walk(root, root, &mut files)?;
    if let Some(only) = only {
        files.retain(|(rel, _, _)| only.contains(rel));
    }
    files.sort_by(|a, b| a.0.cmp(&b.0));
    Ok(files)
}

/// `import_source_path` values already present in the target, so a re-run is a
/// no-op: the header property, and the comment line of an appended block.
fn imported_sources(target_root: &Path) -> HashSet<String> {
    const PROPERTY: &str = "\"import_source_path\": \"";
    const COMMENT: &str = "// import_source_path: \"";
    fn walk(dir: &Path, found: &mut HashSet<String>) {
        let Ok(entries) = fs::read_dir(dir) else {
            return;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                walk(&path, found);
            } else if path.extension().and_then(OsStr::to_str) == Some("typ")
                && let Ok(text) = fs::read_to_string(&path)
            {
                let properties = text
                    .match_indices(PROPERTY)
                    .map(|(at, key)| &text[at + key.len()..]);
                let comments = text
                    .lines()
                    .filter_map(|line| line.trim_start().strip_prefix(COMMENT));
                found.extend(
                    properties
                        .chain(comments)
                        .filter_map(|rest| rest.split_once('"'))
                        .map(|(key, _)| key.to_owned()),
                );
            }
        }
    }
    let mut found = HashSet::new();
    walk(&target_root.join("notes"), &mut found);
    walk(&target_root.join("daily"), &mut found);
    found
}

fn stamp_source(note: &mut ConvertedNote, format: &str, key: &str) {
    note.typst = note.typst.replacen(
        &format!("\"import_format\": \"{format}\", "),
        &format!("\"import_format\": \"{format}\", \"import_source_path\": \"{key}\", "),
        1,
    );
}

/// Tags the note with its vault and records the source path.
fn stamp_obsidian(mut note: ConvertedNote, tag: &str, key: &str) -> ConvertedNote {
    note.typst = note
        .typst
        .replacen("tags: (", &format!("tags: (\"{tag}\", "), 1);
    stamp_source(&mut note, "obsidian", key);
    note.meta.tags.insert(0, tag.to_owned());
    note
}

/// The non-Markdown files of a folder, as `/` paths relative to it.
fn index_files(root: &Path) -> BTreeSet<String> {
    fn walk(dir: &Path, root: &Path, out: &mut BTreeSet<String>) {
        let Ok(entries) = fs::read_dir(dir) else {
            return;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if entry.file_name().to_string_lossy().starts_with('.') {
                continue;
            }
            if path.is_dir() {
                walk(&path, root, out);
            } else if path.extension().and_then(OsStr::to_str) != Some("md")
                && let Ok(rel) = path.strip_prefix(root)
                && let Some(rel) = rel.to_str()
            {
                out.insert(rel.replace('\\', "/"));
            }
        }
    }
    let mut files = BTreeSet::new();
    walk(root, root, &mut files);
    files
}

/// `folder/reference` with `.` and `..` applied; none when it leaves the root.
fn join_reference(folder: &str, reference: &str) -> Option<String> {
    let mut parts = Vec::new();
    for part in folder.split('/').chain(reference.split(['/', '\\'])) {
        match part {
            "" | "." => {}
            ".." => {
                parts.pop()?;
            }
            _ => parts.push(part),
        }
    }
    Some(parts.join("/"))
}

/// Finds a reference beside its note, at the vault root, then as a path suffix.
/// The flag says that several files matched the suffix.
fn resolve_asset<'a>(
    files: &'a BTreeSet<String>,
    folder: &str,
    reference: &str,
) -> Option<(&'a String, bool)> {
    let decoded = percent_decode(reference);
    let spellings = [reference, decoded.as_str()];
    for folder in [folder, ""] {
        for spelling in spellings {
            if let Some(found) = join_reference(folder, spelling).and_then(|path| files.get(&path))
            {
                return Some((found, false));
            }
        }
    }
    for spelling in spellings {
        let suffix = asset_key(spelling)
            .split('/')
            .filter(|part| *part != "_up")
            .collect::<Vec<_>>()
            .join("/");
        let below = format!("/{suffix}");
        let matches: Vec<_> = files
            .iter()
            .filter(|file| **file == suffix || file.ends_with(&below))
            .collect();
        if let Some(found) = matches.iter().min_by_key(|file| file.len()) {
            return Some((found, matches.len() > 1));
        }
    }
    None
}

/// Whether the nearest existing folder above `target` is inside the vault,
/// which a symbolic link in the vault could break.
fn inside_vault(target_root: &Path, target: &Path) -> bool {
    if !target_root.exists() {
        return true;
    }
    let existing = target.ancestors().skip(1).find(|path| path.exists());
    matches!(
        (existing.map(Path::canonicalize), target_root.canonicalize()),
        (Some(Ok(existing)), Ok(root)) if existing.starts_with(&root)
    )
}

/// Chooses the target of every referenced file and rewrites the notes to it.
fn plan_obsidian_assets(
    source_root: &Path,
    assets_from: Option<&Path>,
    target_root: &Path,
    tag: &str,
    notes: &mut [WorkNote],
    report: &mut Report,
    out: &mut dyn Write,
) -> io::Result<Vec<(PathBuf, String)>> {
    let roots: Vec<_> = [Some(source_root), assets_from]
        .into_iter()
        .flatten()
        .map(|root| (root, index_files(root)))
        .collect();
    let mut planned: BTreeMap<String, PathBuf> = BTreeMap::new();
    let mut missing = BTreeSet::new();
    for work in notes {
        let folder = work
            .source_rel
            .rsplit_once('/')
            .map_or("", |(folder, _)| folder);
        let mut paths = BTreeMap::new();
        for reference in &work.note.referenced_assets {
            let key = asset_key(reference);
            let found = roots.iter().find_map(|(root, files)| {
                resolve_asset(files, folder, reference)
                    .map(|(rel, ambiguous)| (root.join(rel), rel, ambiguous))
            });
            let path = match found {
                Some((source, rel, ambiguous)) => {
                    if ambiguous {
                        writeln!(
                            out,
                            "ambiguous asset: {reference} in {}, took {rel}",
                            work.source_rel
                        )?;
                    }
                    let bytes = fs::read(&source)?;
                    let mut path = format!("assets/obsidian/{tag}/{rel}");
                    let mut number = 2;
                    loop {
                        let target = target_root.join(&path);
                        if !inside_vault(target_root, &target) {
                            return Err(io::Error::other(format!("{path} leaves the vault")));
                        }
                        let taken = planned
                            .get(&path)
                            .cloned()
                            .or_else(|| target.exists().then(|| target.clone()));
                        let Some(other) = taken else {
                            planned.insert(path.clone(), source);
                            break;
                        };
                        if fs::read(&other).is_ok_and(|other| other == bytes) {
                            break;
                        }
                        path = format!("assets/obsidian/{tag}/{}", numbered(rel, number));
                        number += 1;
                    }
                    path
                }
                None => {
                    if missing.insert(reference.clone()) {
                        report.assets_missing += 1;
                        writeln!(out, "missing asset: {reference}")?;
                    }
                    format!("assets/obsidian/{tag}/{key}")
                }
            };
            // The converter emits image paths percent-decoded, wikilinks not.
            for form in [percent_decode(&key), key] {
                paths.insert(format!("assets/obsidian/{form}"), path.clone());
            }
        }
        work.note.typst = rewrite_paths(&work.note.typst, &paths);
    }
    Ok(planned
        .into_iter()
        .map(|(path, source)| (source, path))
        .collect())
}

/// `a/pic.png` becomes `a/pic (2).png`.
fn numbered(path: &str, number: usize) -> String {
    let name_start = path.rfind('/').map_or(0, |index| index + 1);
    let dot = path[name_start..]
        .rfind('.')
        .filter(|index| *index > 0)
        .map_or(path.len(), |index| name_start + index);
    format!("{} ({number}){}", &path[..dot], &path[dot..])
}

/// Replaces whole Typst strings in one pass, so a new path is never rewritten again.
fn rewrite_paths(typst: &str, paths: &BTreeMap<String, String>) -> String {
    let literal = |slash: &str, path: &str| {
        let path = path.replace('\\', "\\\\").replace('"', "\\\"");
        format!("\"{slash}{path}\"")
    };
    let literals: Vec<_> = paths
        .iter()
        .flat_map(|(old, new)| ["", "/"].map(|slash| (literal(slash, old), literal(slash, new))))
        .collect();
    let mut out = String::with_capacity(typst.len());
    let mut rest = typst;
    while let Some(start) = rest.find('"') {
        out.push_str(&rest[..start]);
        rest = &rest[start..];
        match literals
            .iter()
            .find(|(old, _)| rest.starts_with(old.as_str()))
        {
            Some((old, new)) => {
                out.push_str(new);
                rest = &rest[old.len()..];
            }
            None => {
                out.push('"');
                rest = &rest[1..];
            }
        }
    }
    out.push_str(rest);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A source vault and a target vault in a folder removed afterwards.
    struct Folder(PathBuf);

    impl Folder {
        fn new() -> Self {
            static NEXT: AtomicUsize = AtomicUsize::new(0);
            let path = env::temp_dir().join(format!(
                "anthorum_import_{}_{}",
                std::process::id(),
                NEXT.fetch_add(1, Ordering::Relaxed)
            ));
            let folder = Self(path);
            folder.write("vault/.anthorum/settings.json", "{}");
            fs::create_dir_all(folder.0.join("source")).unwrap();
            folder
        }

        fn write(&self, path: &str, text: &str) {
            let path = self.0.join(path);
            fs::create_dir_all(path.parent().unwrap()).unwrap();
            fs::write(path, text).unwrap();
        }

        fn read(&self, path: &str) -> String {
            fs::read_to_string(self.0.join(path)).unwrap()
        }

        fn import(&self, flags: &[&str]) -> Result<String, String> {
            let mut arguments = vec![
                self.0.join("source").into_os_string(),
                self.0.join("vault").into_os_string(),
            ];
            arguments.extend(flags.iter().map(OsString::from));
            let mut out = Vec::new();
            run(arguments, &mut out).map_err(|error| error.to_string())?;
            Ok(String::from_utf8(out).unwrap())
        }

        /// Every folder and file, with the file's bytes.
        fn tree(&self) -> Vec<(PathBuf, Vec<u8>)> {
            fn walk(dir: &Path, out: &mut Vec<(PathBuf, Vec<u8>)>) {
                for entry in fs::read_dir(dir).unwrap().flatten() {
                    let path = entry.path();
                    if path.is_dir() {
                        out.push((path.clone(), Vec::new()));
                        walk(&path, out);
                    } else {
                        out.push((path.clone(), fs::read(&path).unwrap()));
                    }
                }
            }
            let mut out = Vec::new();
            walk(&self.0, &mut out);
            out.sort();
            out
        }
    }

    impl Drop for Folder {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    const DAY: &str = "vault/daily/2024/05/2024-05-01.typ";

    #[test]
    fn dry_run_writes_nothing_and_prints_the_real_plan() {
        let folder = Folder::new();
        folder.write(DAY, "= 2024-05-01\n");
        folder.write("source/2024-05-01.md", "![[pic.png]] [[Other]]");
        folder.write("source/Other.md", "text");
        folder.write("source/pic.png", "png");
        let before = folder.tree();

        let dry = folder.import(&["--obsidian", "t", "--dry-run"]).unwrap();
        assert_eq!(folder.tree(), before);
        let line = "append 2024-05-01.md -> daily/2024/05/2024-05-01.typ";
        assert!(dry.contains(line), "{dry}");
        assert_eq!(folder.import(&["--obsidian", "t"]).unwrap(), dry);
    }

    #[test]
    fn writes_never_replace_a_file_that_appeared_or_changed() {
        let folder = Folder::new();
        folder.write("vault/a.typ", "theirs");
        let target = folder.0.join("vault/a.typ");

        assert!(create_file(&target, b"ours").is_err());
        assert!(replace_file(&target, b"stale", b"ours").is_err());
        assert_eq!(folder.read("vault/a.typ"), "theirs");
        append_note(&target, " and ours").unwrap();
        assert_eq!(folder.read("vault/a.typ"), "theirs and ours");
        let files = fs::read_dir(folder.0.join("vault")).unwrap().count();
        assert_eq!(files, 2, "no temporary files");
    }

    #[test]
    fn a_bad_tag_stops_before_anything_is_written() {
        let folder = Folder::new();
        folder.write("source/Note.md", "text");
        let before = folder.tree();
        for tag in [
            "", ".", "..", "a/b", "a\\b", "/a", "a/", "a\"b", "a'b", "a\nb",
        ] {
            assert!(folder.import(&["--obsidian", tag]).is_err(), "{tag:?}");
        }
        assert_eq!(folder.tree(), before);
    }

    #[test]
    fn obsidian_assets_resolve_and_keep_existing_files() {
        let folder = Folder::new();
        folder.write(
            "source/sub/Note.md",
            "![[pic.png]] ![x](my%20doc.pdf) [[deep/f.pdf]]\n\n![[t/pic.png]]",
        );
        folder.write("source/sub/pic.png", "near");
        folder.write("source/pic.png", "root");
        folder.write("source/my doc.pdf", "doc");
        folder.write("source/x/y/deep/f.pdf", "long");
        folder.write("source/z/deep/f.pdf", "short");
        folder.write("source/t/pic.png", "other");
        folder.write("vault/assets/obsidian/t/sub/pic.png", "kept");

        let out = folder.import(&["--obsidian", "t"]).unwrap();

        let note = folder.read("vault/notes/Note.typ");
        for (path, text) in [
            ("sub/pic (2).png", "near"),
            ("my doc.pdf", "doc"),
            ("z/deep/f.pdf", "short"),
            ("t/pic.png", "other"),
        ] {
            let used = format!("assets/obsidian/t/{path}\"");
            assert!(note.contains(&used), "{path}: {note}");
            assert_eq!(
                folder.read(&format!("vault/assets/obsidian/t/{path}")),
                text
            );
        }
        assert_eq!(folder.read("vault/assets/obsidian/t/sub/pic.png"), "kept");
        assert!(out.contains("ambiguous asset: deep/f.pdf"), "{out}");
    }

    #[cfg(unix)]
    #[test]
    fn assets_stay_inside_the_vault() {
        let folder = Folder::new();
        folder.write("source/Note.md", "![[pic.png]]");
        folder.write("source/pic.png", "png");
        let outside = folder.0.join("outside");
        fs::create_dir_all(&outside).unwrap();
        std::os::unix::fs::symlink(&outside, folder.0.join("vault/assets")).unwrap();

        assert!(folder.import(&["--obsidian", "t"]).is_err());
        assert_eq!(fs::read_dir(outside).unwrap().count(), 0);
    }

    #[test]
    fn a_changed_picture_and_a_renamed_graph() {
        let folder = Folder::new();
        folder.write("vault/assets/logseq/pic.png", "another graph");
        folder.write("source/journals/2024_05_01.md", "- ![](../assets/pic.png)");
        folder.write("source/assets/pic.png", "one");
        folder.import(&[]).unwrap();
        let graph = graph_name(&fs::canonicalize(folder.0.join("source")).unwrap());
        let own = format!("vault/assets/logseq/{graph}/pic.png");
        assert_eq!(folder.read(&own), "one");
        folder.write("source/assets/pic.png", "two");
        folder.write("source/journals/2024_05_02.md", "- ![](../assets/pic.png)");
        folder.import(&[]).unwrap();
        assert_eq!(folder.read(&own), "one");
        assert_eq!(
            folder.read(&format!("vault/assets/logseq/{graph}-2/pic.png")),
            "two"
        );

        fs::rename(folder.0.join("source"), folder.0.join("old")).unwrap();
        let mut out = Vec::new();
        run(
            vec![
                folder.0.join("old").into_os_string(),
                folder.0.join("vault").into_os_string(),
            ],
            &mut out,
        )
        .unwrap();
        // The day's picture is another one now, so the day is not the same.
        assert_eq!(folder.read(DAY).matches("pic.png").count(), 2);
    }

    #[test]
    fn a_day_with_a_picture_on_a_task_comes_once() {
        let folder = Folder::new();
        folder.write(
            "source/journals/2024_05_01.md",
            "- DONE ![](../assets/x.png)",
        );
        folder.write("source/assets/x.png", "one");
        folder.import(&[]).unwrap();
        let before = folder.read(DAY);
        fs::rename(folder.0.join("source"), folder.0.join("old")).unwrap();
        run(
            vec![
                folder.0.join("old").into_os_string(),
                folder.0.join("vault").into_os_string(),
            ],
            &mut Vec::new(),
        )
        .unwrap();
        assert_eq!(folder.read(DAY), before);
    }

    #[test]
    fn a_day_whose_picture_is_gone_from_the_vault_is_imported_again() {
        let folder = Folder::new();
        folder.write("source/journals/2024_05_01.md", "- ![](../assets/pic.png)");
        folder.write("source/assets/pic.png", "one");
        folder.import(&[]).unwrap();
        fs::rename(folder.0.join("source"), folder.0.join("old")).unwrap();
        fs::remove_dir_all(folder.0.join("vault/assets/logseq")).unwrap();
        run(
            vec![
                folder.0.join("old").into_os_string(),
                folder.0.join("vault").into_os_string(),
            ],
            &mut Vec::new(),
        )
        .unwrap();
        assert_eq!(folder.read("vault/assets/logseq/pic.png"), "one");
    }

    #[test]
    fn a_second_graph_adds_its_own_days() {
        let folder = Folder::new();
        folder.write("source/journals/2024_05_01.md", "- first\n- of A");
        folder.import(&[]).unwrap();
        // The next graph, in a folder of another name.
        fs::rename(folder.0.join("source"), folder.0.join("graph-a")).unwrap();
        folder.write("graph-b/journals/2024_05_01.md", "- second");
        let mut out = Vec::new();
        let import = |from: &str, out: &mut Vec<u8>| {
            run(
                vec![
                    folder.0.join(from).into_os_string(),
                    folder.0.join("vault").into_os_string(),
                ],
                out,
            )
            .unwrap()
        };
        import("graph-b", &mut out);
        let day = folder.read(DAY);
        assert!(day.contains("first") && day.contains("second"), "{day}");

        // A day that an earlier version imported, without the graph's name.
        folder.write(
            DAY,
            &day.lines()
                .map(|line| match line.split_once("/journals/") {
                    Some((before, day)) => {
                        let quote = before.rfind('"').unwrap();
                        format!("{}journals/{day}\n", &before[..=quote])
                    }
                    None => format!("{line}\n"),
                })
                .collect::<String>(),
        );
        for graph in ["graph-a", "graph-b"] {
            import(graph, &mut out);
        }
        let again = folder.read(DAY);
        assert_eq!(again.matches("first").count(), 1, "{again}");
        assert_eq!(again.matches("second").count(), 1, "{again}");

        // The graph's folder has another name now.
        fs::rename(folder.0.join("graph-a"), folder.0.join("old-a")).unwrap();
        import("old-a", &mut out);
        assert_eq!(folder.read(DAY), again);

        // Half of the third graph's day is on the page already.
        folder.write("graph-c/journals/2024_05_01.md", "- first\n- third");
        import("graph-c", &mut out);
        assert!(folder.read(DAY).contains("third"));
    }

    #[test]
    fn a_graph_with_the_same_folder_name_adds_its_own_days() {
        let folder = Folder::new();
        for (graph, text) in [("one/notes", "- first"), ("two/notes", "- second")] {
            folder.write(&format!("{graph}/journals/2024_05_01.md"), text);
            run(
                vec![
                    folder.0.join(graph).into_os_string(),
                    folder.0.join("vault").into_os_string(),
                ],
                &mut Vec::new(),
            )
            .unwrap();
        }
        let day = folder.read(DAY);
        assert!(day.contains("first") && day.contains("second"), "{day}");
    }

    #[test]
    fn a_rerun_imports_no_dated_note_again() {
        for (flags, source, existing) in [
            (&["--obsidian", "t"][..], "source/2024-05-01.md", true),
            (&["--obsidian", "t"][..], "source/2024-05-01.md", false),
            (&[][..], "source/journals/2024_05_01.md", true),
            (&[][..], "source/journals/2024_05_01.md", false),
        ] {
            let folder = Folder::new();
            folder.write(source, "- entry");
            if existing {
                // A second key in the same file must be read too.
                folder.write(DAY, "= 2024-05-01\n// import_source_path: \"other.md\"\n");
            }
            folder.import(flags).unwrap();
            let after = folder.tree();
            let again = folder.import(flags).unwrap();
            assert_eq!(folder.tree(), after, "{again}");
            assert!(again.contains("unchanged (already imported): 1"), "{again}");
        }
    }
}
