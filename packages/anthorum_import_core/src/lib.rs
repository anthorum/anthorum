use comrak::nodes::{AstNode, ListType, NodeList, NodeValue};
use comrak::{Arena, Options, parse_document};
use url::Url;

pub mod vault_import;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ImportDiagnostic {
    pub code: String,
    pub message: String,
    pub line: Option<usize>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MarkdownConversion {
    pub typst: String,
    pub diagnostics: Vec<ImportDiagnostic>,
}

pub fn convert_markdown(markdown: &str, title: &str, base_url: Option<&str>) -> MarkdownConversion {
    let arena = Arena::new();
    let mut options = Options::default();
    options.extension.strikethrough = true;
    options.extension.tagfilter = true;
    options.extension.table = true;
    options.extension.autolink = true;
    options.extension.tasklist = true;
    options.parse.sourcepos_chars = true;

    let root = parse_document(&arena, markdown, &options);
    let mut renderer = TypstRenderer {
        base_url: base_url.and_then(|value| Url::parse(value).ok()),
        diagnostics: Vec::new(),
        depth: 0,
    };
    if base_url.is_some() && renderer.base_url.is_none() {
        renderer.diagnostics.push(ImportDiagnostic {
            code: "invalid-base-url".into(),
            message: "Article URL is invalid; relative links were left unresolved".into(),
            line: None,
        });
    }

    let mut typst = format!("= {}\n\n", escape_markup(title.trim()));
    let mut first = true;
    for child in root.children() {
        if first && is_matching_title(child, title) {
            first = false;
            continue;
        }
        first = false;
        renderer.render_block(child, 0, &mut typst);
    }

    MarkdownConversion {
        typst: typst.trim_end().to_owned() + "\n",
        diagnostics: renderer.diagnostics,
    }
}

/// Quotes and lists inside one another that are still shown as such (books
/// keep the same number). Typst gives up on a page nested some sixty deep.
const MAX_NESTING: usize = 8;

struct TypstRenderer {
    /// Quotes and lists around the block being written.
    depth: usize,
    base_url: Option<Url>,
    diagnostics: Vec<ImportDiagnostic>,
}

impl TypstRenderer {
    fn render_block<'a>(&mut self, node: &'a AstNode<'a>, indent: usize, out: &mut String) {
        let value = node.data().value.clone();
        match value {
            NodeValue::Paragraph => {
                self.render_inline_children(node, out);
                out.push_str("\n\n");
            }
            NodeValue::Heading(heading) => {
                out.push_str(&"=".repeat(usize::from(heading.level)));
                out.push(' ');
                self.render_inline_children(node, out);
                out.push_str("\n\n");
            }
            // Deeper than that, a quote is its paragraphs (the last arm).
            NodeValue::BlockQuote if self.depth < MAX_NESTING => {
                out.push_str("#quote(block: true)[\n");
                self.depth += 1;
                for child in node.children() {
                    self.render_block(child, indent + 1, out);
                }
                self.depth -= 1;
                out.push_str("]\n\n");
            }
            NodeValue::List(list) if self.depth < MAX_NESTING => {
                self.depth += 1;
                self.render_list(node, list, indent, out);
                self.depth -= 1;
            }
            // And a list inside quotes that deep is its items' paragraphs.
            NodeValue::CodeBlock(code) => {
                write_raw_block(out, &code.literal, &code.info);
                out.push_str("\n\n");
            }
            NodeValue::ThematicBreak => out.push_str("#line(length: 100%)\n\n"),
            NodeValue::Table(table) => self.render_table(node, table.num_columns, out),
            NodeValue::HtmlBlock(html) => {
                if html_tag(&html.literal)
                    .is_some_and(|tag| matches!(tag.name.as_str(), "script" | "style"))
                {
                    return;
                }
                self.warn(node, "html-block", "HTML block preserved as raw text");
                write_raw_block(out, &html.literal, "html");
                out.push_str("\n\n");
            }
            NodeValue::Document => {
                for child in node.children() {
                    self.render_block(child, indent, out);
                }
            }
            NodeValue::FrontMatter(front) => {
                self.warn(
                    node,
                    "front-matter",
                    "Unexpected nested frontmatter preserved as raw text",
                );
                write_raw_block(out, &front, "yaml");
                out.push_str("\n\n");
            }
            NodeValue::FootnoteDefinition(_) | NodeValue::DescriptionList => {
                self.warn(
                    node,
                    "unsupported-block",
                    "Unsupported Markdown block preserved as text",
                );
                self.render_inline_children(node, out);
                out.push_str("\n\n");
            }
            _ => {
                if node.first_child().is_some() {
                    for child in node.children() {
                        self.render_block(child, indent, out);
                    }
                }
            }
        }
    }

    fn render_list<'a>(
        &mut self,
        node: &'a AstNode<'a>,
        list: NodeList,
        indent: usize,
        out: &mut String,
    ) {
        for (position, item) in node.children().enumerate() {
            out.push_str(&"  ".repeat(indent));
            if list.list_type != ListType::Ordered {
                out.push('-');
            } else if position == 0 && list.start != 1 {
                // Typst numbers the following `+` items from here.
                out.push_str(&format!("{}.", list.start));
            } else {
                out.push('+');
            }
            out.push(' ');
            if let NodeValue::TaskItem(task) = item.data().value {
                out.push_str(if task.symbol.is_some() {
                    "☒ "
                } else {
                    "☐ "
                });
            }

            let mut wrote = false;
            for child in item.children() {
                match child.data().value.clone() {
                    // A heading inside an item (often a stray setext `-` under a
                    // Logseq block) stays inline text, ending its own line.
                    NodeValue::Paragraph | NodeValue::Heading(_) => {
                        if wrote {
                            out.push_str(&"  ".repeat(indent + 1));
                        }
                        self.render_inline_children(child, out);
                        out.push('\n');
                        wrote = true;
                    }
                    NodeValue::List(nested) => {
                        if !wrote {
                            out.push('\n');
                            wrote = true;
                        }
                        if self.depth < MAX_NESTING {
                            self.depth += 1;
                            self.render_list(child, nested, indent + 1, out);
                            self.depth -= 1;
                        } else {
                            // Too deep: its items go on beside this one.
                            self.render_list(child, nested, indent, out);
                        }
                    }
                    // Code, quotes, tables and other blocks inside a Logseq bullet
                    // render as blocks continued at the item's indent; inline
                    // rendering dropped code and flattened tables (W45.22).
                    _ => {
                        let mut block = String::new();
                        self.render_block(child, indent + 1, &mut block);
                        let pad = "  ".repeat(indent + 1);
                        for (index, line) in block.trim_end_matches('\n').lines().enumerate() {
                            if (index > 0 || wrote) && !line.is_empty() {
                                out.push_str(&pad);
                            }
                            out.push_str(line);
                            out.push('\n');
                        }
                        wrote = true;
                    }
                }
            }
            if !wrote {
                out.push('\n');
            }
        }
        if indent == 0 {
            out.push('\n');
        }
    }

    fn render_table<'a>(&mut self, node: &'a AstNode<'a>, columns: usize, out: &mut String) {
        out.push_str(&format!("#table(\n  columns: {columns},\n"));
        for row in node.children() {
            let header = matches!(row.data().value, NodeValue::TableRow(true));
            if header {
                out.push_str("  table.header(");
            } else {
                out.push_str("  ");
            }
            for cell in row.children() {
                out.push('[');
                self.render_inline_children(cell, out);
                out.push_str("], ");
            }
            if header {
                out.push_str("),\n");
            } else {
                out.push('\n');
            }
        }
        out.push_str(")\n\n");
    }

    fn render_inline_children<'a>(&mut self, node: &'a AstNode<'a>, out: &mut String) {
        let children: Vec<_> = node.children().collect();
        self.render_inline_slice(&children, out);
    }

    fn render_inline_slice<'a>(&mut self, nodes: &[&'a AstNode<'a>], out: &mut String) {
        let mut index = 0;
        while index < nodes.len() {
            if let NodeValue::HtmlInline(html) = &nodes[index].data().value
                && let Some(tag) = html_tag(html)
                && !tag.closing
                && !tag.self_closing
                && let Some(end) = matching_html_close(nodes, index, &tag.name)
            {
                if matches!(tag.name.as_str(), "script" | "style") {
                    self.warn_dropped_html(nodes[index]);
                    index = end + 1;
                    continue;
                }
                let wrapper = match tag.name.as_str() {
                    "ins" => Some(("#underline[", "]")),
                    "del" => Some(("#strike[", "]")),
                    "mark" => Some(("#highlight[", "]")),
                    "sup" => Some(("#super[", "]")),
                    "sub" => Some(("#sub[", "]")),
                    _ => None,
                };
                if tag.name == "kbd" {
                    write_raw_inline(out, &collect_inline_text(&nodes[index + 1..end]));
                    index = end + 1;
                    continue;
                }
                if let Some((before, after)) = wrapper {
                    out.push_str(before);
                    self.render_inline_slice(&nodes[index + 1..end], out);
                    out.push_str(after);
                    index = end + 1;
                    continue;
                }
            }

            self.render_inline(nodes[index], out);
            if needs_markup_boundary(nodes[index]) {
                out.push(' ');
            }
            index += 1;
        }
    }

    fn render_inline<'a>(&mut self, node: &'a AstNode<'a>, out: &mut String) {
        let value = node.data().value.clone();
        match value {
            NodeValue::Text(text) => out.push_str(&escape_markup(&text)),
            NodeValue::SoftBreak => out.push('\n'),
            NodeValue::LineBreak => out.push_str("\\\n"),
            NodeValue::Code(code) => write_raw_inline(out, &code.literal),
            NodeValue::Emph => self.wrap_inline(node, "#emph[", "]", out),
            NodeValue::Strong => self.wrap_inline(node, "#strong[", "]", out),
            NodeValue::Strikethrough => self.wrap_inline(node, "#strike[", "]", out),
            NodeValue::Link(link) => {
                let label = collect_plain_text(node);
                if let Some(url) = self.resolve_link(node, &link.url) {
                    out.push_str("#link(");
                    out.push_str(&typst_string(&url));
                    out.push_str(")[");
                    self.render_inline_children(node, out);
                    out.push(']');
                } else if label.is_empty() {
                    out.push_str(&escape_markup(&link.url));
                } else {
                    self.render_inline_children(node, out);
                }
            }
            NodeValue::Image(link) => {
                self.warn(
                    node,
                    "remote-image",
                    "Image kept as a link; asset import is not part of article import",
                );
                let alt = collect_plain_text(node);
                let label = if alt.trim().is_empty() {
                    "Image"
                } else {
                    alt.trim()
                };
                if let Some(url) = self.resolve_link(node, &link.url) {
                    out.push_str("#link(");
                    out.push_str(&typst_string(&url));
                    out.push_str(")[Image: ");
                    out.push_str(&escape_markup(label));
                    out.push(']');
                } else {
                    out.push_str("Image: ");
                    out.push_str(&escape_markup(label));
                }
            }
            NodeValue::HtmlInline(html) => match html_tag(&html) {
                // `\ ` and not a newline, which would end a heading or list item.
                Some(tag) if tag.name == "br" && !tag.closing => out.push_str("\\ "),
                Some(_) => self.warn_dropped_html(node),
                None => {}
            },
            NodeValue::TaskItem(task) => {
                out.push_str(if task.symbol.is_some() {
                    "☒ "
                } else {
                    "☐ "
                });
                self.render_inline_children(node, out);
            }
            NodeValue::FootnoteReference(reference) => {
                self.warn(node, "footnote", "Footnote reference preserved as text");
                out.push('[');
                out.push_str(&escape_markup(&reference.name));
                out.push(']');
            }
            _ => self.render_inline_children(node, out),
        }
    }

    fn wrap_inline<'a>(
        &mut self,
        node: &'a AstNode<'a>,
        before: &str,
        after: &str,
        out: &mut String,
    ) {
        out.push_str(before);
        self.render_inline_children(node, out);
        out.push_str(after);
    }

    fn resolve_link<'a>(&mut self, node: &'a AstNode<'a>, target: &str) -> Option<String> {
        if target.starts_with("assets/logseq/") || target.starts_with("assets/obsidian/") {
            return Some(target.to_owned());
        }
        let parsed = Url::parse(target).ok().or_else(|| {
            self.base_url
                .as_ref()
                .and_then(|base| base.join(target).ok())
        });
        let Some(url) = parsed else {
            self.warn(
                node,
                "unresolved-link",
                "Relative link has no valid article URL base",
            );
            return None;
        };
        if matches!(url.scheme(), "http" | "https" | "mailto") {
            Some(url.to_string())
        } else {
            self.warn(
                node,
                "unsafe-link",
                "Unsupported link scheme was kept as plain text",
            );
            None
        }
    }

    /// One diagnostic per note, however many tags go.
    fn warn_dropped_html<'a>(&mut self, node: &'a AstNode<'a>) {
        if !self
            .diagnostics
            .iter()
            .any(|item| item.code == "html-inline")
        {
            self.warn(node, "html-inline", "Unsupported inline HTML was dropped");
        }
    }

    fn warn<'a>(&mut self, node: &'a AstNode<'a>, code: &str, message: &str) {
        self.diagnostics.push(ImportDiagnostic {
            code: code.into(),
            message: message.into(),
            line: Some(node.data().sourcepos.start.line),
        });
    }
}

struct HtmlTag {
    name: String,
    closing: bool,
    self_closing: bool,
}

fn html_tag(value: &str) -> Option<HtmlTag> {
    let tag = value.trim_start().strip_prefix('<')?;
    let tag = tag[..tag.find('>')?].trim();
    if tag.starts_with(['!', '?']) {
        return None;
    }
    let (closing, tag) = tag
        .strip_prefix('/')
        .map_or((false, tag), |tag| (true, tag.trim_start()));
    let name_end = tag
        .find(|character: char| !character.is_ascii_alphanumeric() && character != '-')
        .unwrap_or(tag.len());
    (name_end > 0).then(|| HtmlTag {
        name: tag[..name_end].to_ascii_lowercase(),
        closing,
        self_closing: tag.trim_end().ends_with('/'),
    })
}

fn matching_html_close<'a>(nodes: &[&'a AstNode<'a>], start: usize, name: &str) -> Option<usize> {
    let mut depth = 1;
    for (index, node) in nodes.iter().enumerate().skip(start + 1) {
        let NodeValue::HtmlInline(html) = &node.data().value else {
            continue;
        };
        let Some(tag) = html_tag(html).filter(|tag| tag.name == name) else {
            continue;
        };
        if tag.closing {
            depth -= 1;
            if depth == 0 {
                return Some(index);
            }
        } else if !tag.self_closing {
            depth += 1;
        }
    }
    None
}

fn collect_inline_text<'a>(nodes: &[&'a AstNode<'a>]) -> String {
    let mut value = String::new();
    for node in nodes {
        match &node.data().value {
            NodeValue::Text(text) => value.push_str(text),
            NodeValue::Code(code) => value.push_str(&code.literal),
            NodeValue::SoftBreak | NodeValue::LineBreak => value.push(' '),
            NodeValue::HtmlInline(_) => {}
            _ => value.push_str(&collect_plain_text(node)),
        }
    }
    value
}

fn is_matching_title<'a>(node: &'a AstNode<'a>, title: &str) -> bool {
    matches!(node.data().value, NodeValue::Heading(ref heading) if heading.level == 1)
        && normalize_title(&collect_plain_text(node)) == normalize_title(title)
}

fn normalize_title(value: &str) -> String {
    value
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase()
}

fn collect_plain_text<'a>(node: &'a AstNode<'a>) -> String {
    let mut value = String::new();
    for child in node.descendants() {
        match &child.data().value {
            NodeValue::Text(text) => value.push_str(text),
            NodeValue::Code(code) => value.push_str(&code.literal),
            NodeValue::SoftBreak | NodeValue::LineBreak => value.push(' '),
            _ => {}
        }
    }
    value
}

fn needs_markup_boundary<'a>(node: &'a AstNode<'a>) -> bool {
    if !matches!(
        node.data().value,
        NodeValue::Link(_)
            | NodeValue::Image(_)
            | NodeValue::Emph
            | NodeValue::Strong
            | NodeValue::Strikethrough
    ) {
        return false;
    }
    let Some(next) = node.next_sibling() else {
        return false;
    };
    matches!(
        &next.data().value,
        NodeValue::Text(text)
            if text.starts_with('(') || text.starts_with('[') || text.starts_with('{')
    )
}

pub(crate) fn escape_markup(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for character in value.chars() {
        if matches!(
            character,
            '\\' | '#'
                | '$'
                | '*'
                | '_'
                | '`'
                | '<'
                | '>'
                | '@'
                | '['
                | ']'
                | '~'
                | '='
                | '-'
                | '+'
                | '/'
        ) {
            out.push('\\');
        }
        out.push(character);
    }
    out
}

fn typst_string(value: &str) -> String {
    format!("\"{}\"", value.replace('\\', "\\\\").replace('"', "\\\""))
}

fn raw_fence(value: &str, minimum: usize) -> String {
    let longest = value
        .split(|character| character != '`')
        .map(str::len)
        .max()
        .unwrap_or_default();
    "`".repeat(minimum.max(longest + 1))
}

fn write_raw_inline(out: &mut String, value: &str) {
    if value.contains('`') {
        // Two backticks are an empty raw text in Typst, and three name a language.
        out.push_str(&format!("#raw({});", typst_string(value)));
        return;
    }
    out.push('`');
    out.push_str(value);
    out.push('`');
}

fn write_raw_block(out: &mut String, value: &str, info: &str) {
    let fence = raw_fence(value, 3);
    out.push_str(&fence);
    let language = info.split_whitespace().next().unwrap_or_default();
    if !language.is_empty()
        && language
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_'))
    {
        out.push_str(language);
    }
    out.push('\n');
    out.push_str(value.trim_end());
    out.push('\n');
    out.push_str(&fence);
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn converts_core_gfm_to_editable_typst() {
        let converted = convert_markdown(
            "# Article\n\nHello **strong** and *soft* with [docs](/guide).\n\n- one\n- [x] done\n\n| A | B |\n| - | - |\n| 1 | 2 |\n\n```rust\nfn main() {}\n```\n",
            "Article",
            Some("https://example.com/post"),
        );
        assert!(
            converted
                .typst
                .starts_with("= Article\n\nHello #strong[strong] and #emph[soft]")
        );
        assert!(
            converted
                .typst
                .contains("#link(\"https://example.com/guide\")[docs]")
        );
        assert!(converted.typst.contains("- one"));
        assert!(converted.typst.contains("☒ done"));
        assert!(converted.typst.contains("#table("));
        assert!(converted.typst.contains("```rust"));
    }

    #[test]
    fn escapes_typst_and_reports_unsupported_content() {
        let converted = convert_markdown(
            "Text with #hash, $money, @ref, [brackets], and <span>html</span>.\n\n<div>block</div>\n",
            "A *literal* title",
            None,
        );
        assert!(converted.typst.starts_with("= A \\*literal\\* title"));
        assert!(converted.typst.contains("\\#hash"));
        assert!(converted.typst.contains("\\$money"));
        assert!(
            converted
                .diagnostics
                .iter()
                .any(|item| item.code.starts_with("html-"))
        );
    }

    #[test]
    fn unsafe_and_unresolved_links_degrade_to_text() {
        let converted = convert_markdown(
            "[relative](page.md) [unsafe](javascript:alert(1))",
            "Links",
            None,
        );
        assert_eq!(converted.typst, "= Links\n\nrelative unsafe\n");
        assert_eq!(converted.diagnostics.len(), 2);
    }

    #[test]
    fn converts_nested_structure_and_line_markup() {
        let converted = convert_markdown(
            "> Quoted **text**\n\n1. first\n2. second\n   - nested\n\n- [ ] waiting\n\n~~gone~~ and `a ` b`  \nnext\n\n---\n",
            "Structure",
            None,
        );
        assert!(converted.typst.contains("#quote(block: true)["));
        assert!(converted.typst.contains("+ first"));
        assert!(converted.typst.contains("  - nested"));
        assert!(converted.typst.contains("☐ waiting"));
        assert!(converted.typst.contains("#strike[gone]"));
        assert!(converted.typst.contains("next"));
        assert!(converted.typst.contains("#line(length: 100%)"));
    }

    #[test]
    fn images_become_resolved_links_and_unicode_is_preserved() {
        let converted = convert_markdown(
            "![схема](images/plan.png) and <https://typst.app> — café 中文",
            "Unicode",
            Some("https://example.com/articles/post"),
        );
        assert!(
            converted
                .typst
                .contains("#link(\"https://example.com/articles/images/plan.png\")[Image: схема]")
        );
        assert!(converted.typst.contains("café 中文"));
        assert!(
            converted
                .diagnostics
                .iter()
                .any(|item| item.code == "remote-image")
        );
    }

    #[test]
    fn raw_fences_expand_around_embedded_backticks() {
        let converted = convert_markdown(
            "````txt\nvalue ``` inside\n````\n\nInline ``a ` b``.",
            "Raw",
            None,
        );
        assert!(converted.typst.contains("````txt\nvalue ``` inside\n````"));
        assert!(converted.typst.contains("#raw(\"a ` b\");."));
    }

    #[test]
    fn separates_typst_functions_from_adjacent_delimiters() {
        let converted = convert_markdown(
            "[WikiPron](https://example.com)(CUNY-CL) and **bold**(detail)",
            "Boundaries",
            None,
        );
        assert!(converted.typst.contains("[WikiPron] (CUNY\\-CL)"));
        assert!(converted.typst.contains("#strong[bold] (detail)"));
    }

    #[test]
    fn converts_allowlisted_inline_html_and_drops_other_tags() {
        let converted = convert_markdown(
            "<ins>a</ins> <del>b</del> <mark>m</mark> <kbd>Ctrl</kbd> <sup>2</sup> <sub>n</sub> <blink>x</blink> <script>bad()</script>\n\n<style>also bad</style>",
            "HTML",
            None,
        );

        assert!(converted.typst.contains("#underline[a]"));
        assert!(converted.typst.contains("#strike[b]"));
        assert!(converted.typst.contains("#highlight[m]"));
        assert!(converted.typst.contains("`Ctrl`"));
        assert!(converted.typst.contains("#super[2]"));
        assert!(converted.typst.contains("#sub[n]"));
        assert!(converted.typst.contains(" x"));
        assert!(!converted.typst.contains("blink"));
        assert!(!converted.typst.contains("bad"));
    }

    #[test]
    fn inline_breaks_survive_and_dropped_html_is_reported_once() {
        let converted = convert_markdown("a<br>b<BR/>c<br />d", "T", None);
        assert_eq!(converted.typst, "= T\n\na\\ b\\ c\\ d\n");
        assert!(converted.diagnostics.is_empty());

        let converted = convert_markdown(
            "<span>a</span> <blink>b</blink> <script>x</script> <!-- c -->",
            "T",
            None,
        );
        let codes: Vec<_> = converted.diagnostics.iter().map(|d| &d.code).collect();
        assert_eq!(codes, ["html-inline"]);
    }

    #[test]
    fn deep_nesting_is_flattened_and_keeps_the_text() {
        let quotes = convert_markdown(&format!("{}deep", "> ".repeat(60)), "T", None).typst;
        assert_eq!(quotes.matches("#quote(").count(), MAX_NESTING);
        assert!(quotes.contains("deep"), "{quotes}");

        let list: String = (0..60)
            .map(|level| format!("{}- item{level}\n", "  ".repeat(level)))
            .collect();
        let typst = convert_markdown(&list, "T", None).typst;
        let deepest = typst
            .lines()
            .map(|line| line.len() - line.trim_start().len())
            .max();
        assert_eq!(deepest, Some(2 * (MAX_NESTING - 1)), "{typst}");
        assert!((0..60).all(|level| typst.contains(&format!("- item{level}\n"))));

        let mixed = convert_markdown(&format!("{}deep", "> - ".repeat(30)), "T", None).typst;
        assert!(mixed.matches("#quote(").count() <= MAX_NESTING, "{mixed}");
        assert!(mixed.contains("deep"), "{mixed}");
    }

    #[test]
    fn ordered_lists_keep_their_start() {
        let typst =
            convert_markdown("5. a\n6. b\n\n   3. n\n\ntext\n\n1. c\n\n> 7. q", "T", None).typst;
        assert!(typst.contains("5. a\n+ b\n  3. n\n"), "{typst}");
        assert!(typst.contains("\n+ c\n"), "{typst}");
        assert!(typst.contains("7. q"), "{typst}");
    }
}
