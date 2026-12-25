//! `anthorum-engine`: Anthorum's own Typst engine.
//!
//! Started by `anthorum lsp` and `anthorum preview` with `--root <dir>`, optionally
//! `--font-path <dir>` (repeatable), `--no-system-fonts`, `--package-path
//! <dir>` (repeatable, `<namespace>/<name>/<version>` inside) and `--offline`
//! (packages only from the vault's `_system/packages` and local folders). It
//! speaks one JSON object per line on stdin/stdout:
//!
//! ```text
//! {"id":1,"op":"open","path":"/abs/a.typ","text":"..."}     -> {"id":1,"result":null}
//! {"id":2,"op":"check","path":"/abs/a.typ"}                 -> {"id":2,"result":{"diagnostics":[...]}}
//! {"id":3,"op":"complete","path":..,"line":0,"character":4} -> {"id":3,"result":{"from":{..},"items":[..]}}
//! {"id":4,"op":"hover","path":..,"line":0,"character":4}    -> {"id":4,"result":{"text":"..","code":false}}
//! {"id":5,"op":"definition","path":..,"line":0,"character":4}
//! {"id":6,"op":"export","path":..,"out":"/abs/a.pdf"}
//! {"id":7,"op":"close","path":..}
//! {"id":8,"op":"render","path":..}  -> {"diagnostics":[..],"pages":[{"svg":"..","width":595.3,"height":841.9}]}
//! {"id":9,"op":"jump","path":..,"page":1,"x":72.0,"y":90.5}  (a click in the preview, in pt)
//!                                    -> {"path":..,"line":3,"character":4} | {"url":".."} | {"page":2,"x":..,"y":..}
//! {"id":10,"op":"locate","path":..,"line":3,"character":4} -> {"positions":[{"page":1,"x":..,"y":..}]}
//! ```
//!
//! `anthorum-engine thumbnail <in.typ> <out.png> [--size N]` renders page 1
//! as a PNG for file-manager thumbnails (src/thumbnail.rs).
//!
//! Positions are LSP positions: zero-based lines, UTF-16 columns. Editor
//! buffers (`open`) win over the files on disk. It builds on the official
//! Typst crates (`typst`, `typst-ide`, `typst-kit`), not on another language
//! server.

mod thumbnail;
mod world;

use std::io::{BufRead, Write};
use std::path::{Path, PathBuf};

use serde_json::{Value, json};
use typst::diag::{Severity, SourceDiagnostic};
use typst::foundations::Repr;
use typst::introspection::PagedPosition;
use typst::layout::{Abs, Point};
use typst::syntax::{FileId, Side, Source};
use typst::{World, WorldExt};
use typst_ide::{Completion, CompletionKind, Definition, Jump, Tooltip};
use typst_layout::PagedDocument;

use world::{EngineWorld, FontOptions, PackageOptions};

fn main() {
    let mut root: Option<PathBuf> = None;
    let mut fonts = FontOptions::default();
    let mut packages = PackageOptions::default();
    let mut args = std::env::args().skip(1).peekable();
    if args.peek().map(String::as_str) == Some("thumbnail") {
        args.next();
        std::process::exit(thumbnail::run(args));
    }
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--root" => root = args.next().map(PathBuf::from),
            "--font-path" => fonts.paths.extend(args.next().map(PathBuf::from)),
            "--no-system-fonts" => fonts.system = false,
            "--package-path" => packages.paths.extend(args.next().map(PathBuf::from)),
            "--offline" => packages.offline = true,
            "--version" => {
                println!("anthorum-engine {} (typst 0.15)", env!("CARGO_PKG_VERSION"));
                return;
            }
            other => {
                eprintln!("anthorum-engine: unknown argument {other}");
                std::process::exit(64);
            }
        }
    }
    let root = root.unwrap_or_else(|| std::env::current_dir().expect("current dir"));
    let root = std::fs::canonicalize(&root).unwrap_or(root);
    let mut engine = Engine::new(EngineWorld::new(root, &fonts, &packages));
    let stdin = std::io::stdin();
    let mut stdout = std::io::stdout().lock();
    for line in stdin.lock().lines() {
        let Ok(line) = line else { break };
        if line.trim().is_empty() {
            continue;
        }
        let reply = match serde_json::from_str::<Value>(&line) {
            Ok(request) => {
                let id = request.get("id").cloned().unwrap_or(Value::Null);
                match engine.handle(&request) {
                    Ok(result) => json!({"id": id, "result": result}),
                    Err(error) => json!({"id": id, "error": error}),
                }
            }
            Err(error) => json!({"id": null, "error": format!("bad request: {error}")}),
        };
        if writeln!(stdout, "{reply}")
            .and_then(|_| stdout.flush())
            .is_err()
        {
            break;
        }
    }
}

struct Engine {
    world: EngineWorld,
    /// The last good document per main file, for label completion and hover.
    documents: std::collections::HashMap<FileId, PagedDocument>,
}

impl Engine {
    fn new(world: EngineWorld) -> Self {
        Self {
            world,
            documents: Default::default(),
        }
    }

    fn handle(&mut self, request: &Value) -> Result<Value, String> {
        let op = request["op"].as_str().ok_or("missing op")?;
        let path = || -> Result<&Path, String> {
            request["path"]
                .as_str()
                .map(Path::new)
                .ok_or_else(|| "missing path".into())
        };
        match op {
            "open" => {
                let text = request["text"].as_str().ok_or("missing text")?;
                self.world.set_overlay(path()?, text.to_string())?;
                Ok(Value::Null)
            }
            "close" => {
                self.world.remove_overlay(path()?)?;
                Ok(Value::Null)
            }
            "check" => self.check(path()?),
            "complete" => self.complete(
                path()?,
                position(request)?,
                request["explicit"].as_bool().unwrap_or(false),
            ),
            "hover" => self.hover(path()?, position(request)?),
            "definition" => self.definition(path()?, position(request)?),
            "render" => self.render(path()?),
            "jump" => self.jump(path()?, request),
            "locate" => self.locate(path()?, position(request)?),
            "export" => {
                let out = request["out"].as_str().ok_or("missing out")?;
                self.export(path()?, Path::new(out))
            }
            other => Err(format!("unknown op {other}")),
        }
    }

    fn check(&mut self, path: &Path) -> Result<Value, String> {
        Ok(self.compile(path)?.0)
    }

    /// The diagnostics, and whether the text as it is now compiled.
    fn compile(&mut self, path: &Path) -> Result<(Value, bool), String> {
        let main = self.world.file_id(path)?;
        self.world.reset(main);
        let warned = typst::compile::<PagedDocument>(&self.world);
        let mut diagnostics: Vec<Value> = warned
            .warnings
            .iter()
            .filter_map(|d| self.diagnostic(d))
            .collect();
        let compiled = warned.output.is_ok();
        match warned.output {
            Ok(document) => {
                self.documents.insert(main, document);
            }
            Err(errors) => diagnostics.extend(errors.iter().filter_map(|d| self.diagnostic(d))),
        }
        comemo::evict(10);
        Ok((json!({ "diagnostics": diagnostics }), compiled))
    }

    fn diagnostic(&self, diagnostic: &SourceDiagnostic) -> Option<Value> {
        let id = diagnostic.span.id()?;
        let range = self.world.range(diagnostic.span)?;
        let source = self.world.source_of(id).ok()?;
        let file = self.world.real_path(id)?;
        Some(json!({
            "path": file.to_string_lossy(),
            "severity": match diagnostic.severity {
                Severity::Error => "error",
                Severity::Warning => "warning",
            },
            "message": diagnostic.message.to_string(),
            "hints": diagnostic.hints.iter().map(|h| h.v.to_string()).collect::<Vec<_>>(),
            "range": lsp_range(&source, range),
        }))
    }

    fn complete(
        &mut self,
        path: &Path,
        (line, character): (usize, usize),
        explicit: bool,
    ) -> Result<Value, String> {
        let (source, cursor) = self.cursor(path, line, character)?;
        let document = self.documents.get(&self.world.main());
        let Some((from, items)) =
            typst_ide::autocomplete(&self.world, document, &source, cursor, explicit)
        else {
            return Ok(Value::Null);
        };
        Ok(json!({
            "from": lsp_position(&source, from),
            "to": lsp_position(&source, cursor),
            "items": items.iter().map(completion).collect::<Vec<_>>(),
        }))
    }

    fn hover(&mut self, path: &Path, (line, character): (usize, usize)) -> Result<Value, String> {
        let (source, cursor) = self.cursor(path, line, character)?;
        let document = self.documents.get(&self.world.main());
        Ok(
            match typst_ide::tooltip(&self.world, document, &source, cursor, Side::After) {
                Some(Tooltip::Text(text)) => json!({"text": text.as_str(), "code": false}),
                Some(Tooltip::Code(code)) => json!({"text": code.as_str(), "code": true}),
                None => Value::Null,
            },
        )
    }

    fn definition(
        &mut self,
        path: &Path,
        (line, character): (usize, usize),
    ) -> Result<Value, String> {
        let (source, cursor) = self.cursor(path, line, character)?;
        let document = self.documents.get(&self.world.main());
        Ok(
            match typst_ide::definition(&self.world, document, &source, cursor, Side::After) {
                Some(Definition::Span(span)) => {
                    let Some(id) = span.id() else {
                        return Ok(Value::Null);
                    };
                    let (Some(range), Some(file), Ok(target)) = (
                        self.world.range(span),
                        self.world.real_path(id),
                        self.world.source_of(id),
                    ) else {
                        return Ok(Value::Null);
                    };
                    json!({"path": file.to_string_lossy(), "range": lsp_range(&target, range)})
                }
                Some(Definition::File(id)) => match self.world.real_path(id) {
                    Some(file) => json!({"path": file.to_string_lossy(), "range": {
                    "start": {"line": 0, "character": 0}, "end": {"line": 0, "character": 0}}}),
                    None => Value::Null,
                },
                Some(Definition::Std(value)) => json!({"std": value.repr().as_str()}),
                None => Value::Null,
            },
        )
    }

    fn render(&mut self, path: &Path) -> Result<Value, String> {
        let checked = self.check(path)?;
        let main = self.world.main();
        let pages: Vec<Value> = match self.documents.get(&main) {
            Some(document) => document
                .pages()
                .iter()
                .map(|page| {
                    json!({
                        "svg": typst_svg::svg(page, &typst_svg::SvgOptions::default()),
                        "width": page.frame.width().to_pt(),
                        "height": page.frame.height().to_pt(),
                    })
                })
                .collect(),
            None => Vec::new(),
        };
        Ok(json!({"diagnostics": checked["diagnostics"], "pages": pages}))
    }

    /// Where a click on a rendered page leads: a place in a source file, a
    /// URL, or another place in the document (an internal link).
    fn jump(&mut self, path: &Path, request: &Value) -> Result<Value, String> {
        let main = self.world.file_id(path)?;
        let Some(document) = self.documents.get(&main) else {
            return Ok(Value::Null);
        };
        let page = request["page"]
            .as_u64()
            .and_then(|p| std::num::NonZeroUsize::new(p as usize))
            .ok_or("missing page")?;
        let x = request["x"].as_f64().ok_or("missing x")?;
        let y = request["y"].as_f64().ok_or("missing y")?;
        let position = PagedPosition {
            page,
            point: Point::new(Abs::pt(x), Abs::pt(y)),
        };
        Ok(
            match typst_ide::jump_from_click(&self.world, document, &position) {
                Some(Jump::File(id, offset)) => {
                    let (Some(file), Ok(source)) =
                        (self.world.real_path(id), self.world.source_of(id))
                    else {
                        return Ok(Value::Null);
                    };
                    let mut at = lsp_position(&source, offset);
                    at["path"] = json!(file.to_string_lossy());
                    at
                }
                Some(Jump::Url(url)) => json!({"url": url.as_str()}),
                Some(Jump::Position(position)) => json!({
                    "page": position.page.get(),
                    "x": position.point.x.to_pt(),
                    "y": position.point.y.to_pt(),
                }),
                None => Value::Null,
            },
        )
    }

    /// Where the text at an editor cursor sits in the last rendered document.
    fn locate(&mut self, path: &Path, (line, character): (usize, usize)) -> Result<Value, String> {
        let main = self.world.main();
        let id = self.world.file_id(path)?;
        let Some(document) = self.documents.get(&main) else {
            return Ok(json!({"positions": []}));
        };
        let source = self.world.source_of(id).map_err(|e| e.to_string())?;
        let cursor = byte_offset(&source, line, character);
        let positions: Vec<Value> = typst_ide::jump_from_cursor(document, &source, cursor)
            .iter()
            .map(|p| json!({"page": p.page.get(), "x": p.point.x.to_pt(), "y": p.point.y.to_pt()}))
            .collect();
        Ok(json!({"positions": positions}))
    }

    fn export(&mut self, path: &Path, out: &Path) -> Result<Value, String> {
        let (checked, compiled) = self.compile(path)?;
        // [documents] still holds the last good version after an error: that
        // one is for completion and hover, never for a file.
        let document = self.documents.get(&self.world.main());
        let Some(document) = document.filter(|_| compiled) else {
            return Ok(checked);
        };
        let pdf =
            typst_pdf::pdf(document, &typst_pdf::PdfOptions::default()).map_err(|errors| {
                errors
                    .first()
                    .map(|e| e.message.to_string())
                    .unwrap_or_default()
            })?;
        write_whole(out, |file| file.write_all(&pdf))
            .map_err(|e| format!("cannot write {}: {e}", out.display()))?;
        Ok(json!({"diagnostics": checked["diagnostics"], "written": out.to_string_lossy()}))
    }

    /// Makes [path] the main file and returns its source and the byte cursor.
    fn cursor(
        &mut self,
        path: &Path,
        line: usize,
        character: usize,
    ) -> Result<(Source, usize), String> {
        let id = self.world.file_id(path)?;
        if self.world.main() != id {
            self.world.reset(id);
        }
        let source = self.world.source_of(id).map_err(|e| e.to_string())?;
        let cursor = byte_offset(&source, line, character);
        Ok((source, cursor))
    }
}

/// Writes [out] through a file beside it that takes its place at the end, so
/// a failed or interrupted write never damages the file that was there. A
/// link at [out] stays a link, and the old file's permissions are kept.
fn write_whole(
    out: &Path,
    write: impl FnOnce(&mut std::fs::File) -> std::io::Result<()>,
) -> std::io::Result<()> {
    let target = std::fs::canonicalize(out).unwrap_or_else(|_| out.to_path_buf());
    let mut name = std::ffi::OsString::from(".");
    name.push(target.file_name().unwrap_or_default());
    name.push(format!(".{}.tmp", std::process::id()));
    let part = target.with_file_name(name);
    let written = (|| {
        let mut file = std::fs::File::create(&part)?;
        write(&mut file)?;
        file.sync_all()?;
        drop(file);
        if let Ok(old) = std::fs::metadata(&target) {
            std::fs::set_permissions(&part, old.permissions())?;
        }
        std::fs::rename(&part, &target)
    })();
    if written.is_err() {
        let _ = std::fs::remove_file(&part);
    }
    written
}

fn position(request: &Value) -> Result<(usize, usize), String> {
    let line = request["line"].as_u64().ok_or("missing line")? as usize;
    let character = request["character"].as_u64().ok_or("missing character")? as usize;
    Ok((line, character))
}

/// LSP (line, UTF-16 column) to a byte offset, clamped to the line.
fn byte_offset(source: &Source, line: usize, character: usize) -> usize {
    let lines = source.lines();
    let Some(range) = lines.line_to_range(line) else {
        return source.text().len();
    };
    let start16 = lines.byte_to_utf16(range.start).unwrap_or(0);
    lines
        .utf16_to_byte(start16 + character)
        .unwrap_or(range.end)
        .clamp(range.start, range.end)
}

fn lsp_position(source: &Source, byte: usize) -> Value {
    let lines = source.lines();
    let byte = byte.min(source.text().len());
    let line = lines.byte_to_line(byte).unwrap_or(0);
    let start = lines.line_to_byte(line).unwrap_or(0);
    let character =
        lines.byte_to_utf16(byte).unwrap_or(0) - lines.byte_to_utf16(start).unwrap_or(0);
    json!({"line": line, "character": character})
}

fn lsp_range(source: &Source, range: std::ops::Range<usize>) -> Value {
    json!({"start": lsp_position(source, range.start), "end": lsp_position(source, range.end)})
}

fn completion(item: &Completion) -> Value {
    json!({
        "label": item.label.as_str(),
        "kind": match &item.kind {
            CompletionKind::Syntax => "syntax",
            CompletionKind::Func => "function",
            CompletionKind::Type => "type",
            CompletionKind::Param => "param",
            CompletionKind::Constant => "constant",
            CompletionKind::Path => "path",
            CompletionKind::Package => "package",
            CompletionKind::Label => "label",
            CompletionKind::Font => "font",
            CompletionKind::Symbol(_) => "symbol",
        },
        "snippet": snippet(item.apply.as_deref().unwrap_or(item.label.as_str())),
        "detail": item.detail.as_ref().map(|d| d.as_str()),
    })
}

/// Typst's `${name}` placeholders to LSP snippets (`${1:name}`), with `$` and
/// `\` in plain text escaped.
fn snippet(apply: &str) -> String {
    let mut out = String::new();
    let mut n = 0;
    let mut rest = apply;
    while let Some(start) = rest.find("${") {
        let Some(len) = rest[start..].find('}') else {
            break;
        };
        out.push_str(&escape_snippet(&rest[..start]));
        n += 1;
        let name = &rest[start + 2..start + len];
        out.push_str(&format!("${{{n}:{}}}", name.replace('}', "\\}")));
        rest = &rest[start + len + 1..];
    }
    out.push_str(&escape_snippet(rest));
    out
}

fn escape_snippet(text: &str) -> String {
    text.replace('\\', "\\\\")
        .replace('$', "\\$")
        .replace('}', "\\}")
}

#[cfg(test)]
mod tests;
