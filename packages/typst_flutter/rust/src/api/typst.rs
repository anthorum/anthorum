use std::collections::{BTreeSet, HashMap};
use std::sync::Mutex;

use flutter_rust_bridge::frb;
use typst::diag::FileError;
use typst::foundations::{Bytes, Datetime, Dict, Duration, IntoValue};
use typst::syntax::{DiagSpan, DiagSpanKind, FileId, RootedPath, Source, VirtualPath, VirtualRoot};
use typst::text::{Font, FontBook};
use typst::utils::LazyHash;
use typst::{Library, LibraryExt, World};
use typst_layout::PagedDocument;
use typst_utils::Scalar;

use crate::limits::{limited, limited_as};

// ── Public types exposed through the FRB bridge ─────────────────────────────

/// A virtual file to be made available to the Typst compiler.
///
/// The [path] must match exactly the path used in Typst markup.
/// For example, if the markup contains `#image("logo.png")`, the path
/// must be `"logo.png"`.
#[derive(Debug, Clone)]
pub struct VirtualFile {
    /// The virtual path as referenced in Typst markup.
    pub path: String,
    /// The raw file bytes.
    pub bytes: Vec<u8>,
}

/// Result of rendering a single page.
#[derive(Debug, Clone)]
pub struct RenderResult {
    /// Raw RGBA pixel data (4 bytes per pixel, row-major).
    pub bytes: Vec<u8>,
    /// Width of the rendered image in pixels.
    pub width: u32,
    /// Height of the rendered image in pixels.
    pub height: u32,
}

#[derive(Debug, Clone)]
pub struct PageInfo {
    pub width_pt: f64,
    pub height_pt: f64,
}

/// Severity level of a [TypstDiagnostic].
///
/// Mirrors `typst::diag::Severity` but is exposed through the FRB bridge
/// as a plain enum so Dart callers get a typed value rather than a raw string.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TypstSeverity {
    /// A hard error that prevents compilation from succeeding.
    Error,
    /// A warning that does not prevent compilation.
    Warning,
}

/// A source location within a Typst document.
///
/// Lines and columns are **1-based** to match editor conventions.
/// Both fields are `None` when the diagnostic originates from a synthetic
/// span (e.g. built-in library code) that has no user-visible file location.
#[derive(Debug, Clone)]
pub struct TypstSourceLocation {
    /// 1-based line number in the source file.
    pub line: u32,
    /// 1-based column number (Unicode scalar value offset) in the source file.
    pub column: u32,
}

/// A single compiler diagnostic (error or warning).
#[derive(Debug, Clone)]
pub struct TypstDiagnostic {
    /// Severity of the diagnostic.
    pub severity: TypstSeverity,
    /// Human-readable error message.
    pub message: String,
    /// Optional additional hints to help fix the error.
    pub hints: Vec<String>,
    /// Start position of the offending source range, if available.
    pub span_start: Option<TypstSourceLocation>,
    /// End position of the offending source range, if available.
    pub span_end: Option<TypstSourceLocation>,
}

#[derive(Debug, Clone)]
pub struct TypstCompileError {
    pub diagnostics: Vec<TypstDiagnostic>,
}

impl TypstCompileError {
    fn message(message: String) -> Self {
        Self {
            diagnostics: vec![TypstDiagnostic {
                severity: TypstSeverity::Error,
                message,
                hints: vec![],
                span_start: None,
                span_end: None,
            }],
        }
    }
}

// ── CompiledDocument — The Opaque Handle ────────────────────────────────────

#[derive(Debug)]
#[frb(opaque)]
pub struct CompiledDocument {
    pub(crate) inner: PagedDocument,
    pub(crate) warnings: Vec<TypstDiagnostic>,
}

impl CompiledDocument {
    /// Returns the number of pages in the document.
    #[frb(sync)]
    pub fn page_count(&self) -> usize {
        self.inner.pages().len()
    }

    /// Returns any compiler warnings emitted during compilation.
    ///
    /// These are non-fatal diagnostics (e.g. deprecated syntax, ambiguous
    /// layout) that did not prevent compilation but may indicate issues.
    #[frb(sync)]
    pub fn warnings(&self) -> Vec<TypstDiagnostic> {
        self.warnings.clone()
    }

    /// Returns the dimensions of a page in points.
    #[frb(sync)]
    pub fn page_info(&self, index: usize) -> Result<PageInfo, String> {
        if index >= self.inner.pages().len() {
            return Err("Page index out of bounds".into());
        }
        let page = &self.inner.pages()[index];
        Ok(PageInfo {
            width_pt: page.frame.width().to_pt(),
            height_pt: page.frame.height().to_pt(),
        })
    }

    /// Renders a specific page to raw RGBA pixels.
    pub fn render_page(&self, index: usize, pixel_per_pt: f32) -> Result<RenderResult, String> {
        if index >= self.inner.pages().len() {
            return Err("Page index out of bounds".into());
        }
        let page = &self.inner.pages()[index];
        limited(|| {
            let canvas = typst_render::render(
                page,
                &typst_render::RenderOptions {
                    pixel_per_pt: Scalar::new(pixel_per_pt as f64),
                    ..Default::default()
                },
            );
            RenderResult {
                bytes: canvas.data().to_vec(),
                width: canvas.width(),
                height: canvas.height(),
            }
        })
    }

    /// Exports the document to a PDF byte array.
    pub fn export_pdf(&self) -> Result<Vec<u8>, String> {
        limited(|| typst_pdf::pdf(&self.inner, &typst_pdf::PdfOptions::default()))?
            .map_err(|e| format!("{e:?}"))
    }

    /// Exports a specific page to an SVG string.
    pub fn export_svg(&self, index: usize) -> Result<String, String> {
        if index >= self.inner.pages().len() {
            return Err("Page index out of bounds".into());
        }
        let page = &self.inner.pages()[index];
        limited(|| typst_svg::svg(page, &typst_svg::SvgOptions::default()))
    }
}

// ── TypstEngine — Stateless Compiler ────────────────────────────────────────

#[frb(opaque)]
pub struct TypstEngine {
    world: SimpleWorld,
}

impl TypstEngine {
    /// Creates a new Typst engine with bundled default fonts.
    #[frb(sync)]
    pub fn new() -> Self {
        Self {
            world: SimpleWorld::new(),
        }
    }

    /// Adds additional fonts to the engine.
    pub fn add_fonts(&mut self, font_data: Vec<Vec<u8>>) {
        self.world.add_fonts(font_data);
    }

    /// Streams one chunk of the persistent base layer of virtual files that
    /// survives [`compile`] calls.
    ///
    /// A vault-wide metadata scan compiles thousands of notes against the same
    /// support files (package, templates, attachments). Passing that file set
    /// through [`compile`]'s `files` parameter serialises the whole set across
    /// the FFI boundary once per note — for a vault with hundreds of megabytes
    /// of assets that copy dwarfs the compile itself. Callers send the shared
    /// set once per scan and pass only per-compile extras (usually none) to
    /// [`compile`]; per-compile `files` shadow base entries at the same path.
    ///
    /// Chunked because one message carrying the whole set is a single
    /// contiguous allocation of the vault's asset volume — enough to abort
    /// the process on memory-constrained Android devices. `first` starts a
    /// new generation, `last` drops base entries the generation didn't
    /// mention; unchanged bytes are preserved to keep the comemo cache warm.
    /// The same path twice in a row is one file in parts.
    /// A single call with `first` and `last` set and no files clears the
    /// layer.
    pub fn add_base_files(&mut self, files: Vec<VirtualFile>, first: bool, last: bool) {
        self.world.add_base_files(files, first, last);
    }

    /// Returns the canonical VFS paths requested since the previous call.
    ///
    /// Paths are recorded by the world's real `source` and `file` resolvers,
    /// so imports, assets, data files, and vendored package files all use the
    /// same canonical key as their lookup. The returned set is drained.
    pub fn take_requested_files(&mut self) -> Vec<String> {
        self.world.take_requested_files()
    }

    /// Compile Typst markup into a CompiledDocument handle.
    ///
    /// With a `number` from [`new_drawing`], [`stop_drawing`] ends it.
    pub fn compile(
        &mut self,
        markup: String,
        files: Vec<VirtualFile>,
        sys_time: Option<i64>,
        inputs: Option<HashMap<String, String>>,
        number: Option<u32>,
    ) -> Result<CompiledDocument, TypstCompileError> {
        self.world.set_markup(markup);
        self.world.set_files(files);
        self.world.set_sys_time(sys_time);
        self.world.set_inputs(inputs);

        let warned = limited_as(number, || typst::compile::<PagedDocument>(&self.world))
            .map_err(TypstCompileError::message)?;

        crate::limits::tidy();

        let warnings: Vec<TypstDiagnostic> = warned
            .warnings
            .iter()
            .map(|w| map_diagnostic(w, &self.world))
            .collect();

        let document: PagedDocument = warned
            .output
            .map_err(|errs| map_errors(&errs, &self.world))?;

        Ok(CompiledDocument {
            inner: document,
            warnings,
        })
    }

    pub fn query(
        &mut self,
        document: &CompiledDocument,
        selector: String,
    ) -> Result<String, String> {
        use comemo::Track;
        use typst::engine::Sink;
        use typst::foundations::{Context, IntoValue, LocatableSelector, Scope};
        use typst::introspection::{EmptyIntrospector, Introspector};
        use typst::routines::SpanMode;
        use typst::syntax::{Span, SyntaxMode};
        use typst::World;
        use typst_eval::eval_string;

        let sel_value = eval_string(
            (&self.world as &dyn World).track(),
            self.world.library(),
            Sink::new().track_mut(),
            EmptyIntrospector.track(),
            Context::none().track(),
            &selector,
            SpanMode::Uniform(Span::detached()),
            SyntaxMode::Code,
            Scope::default(),
        )
        .map_err(|errors| {
            let mut message = String::from("failed to evaluate selector");
            for (i, error) in errors.into_iter().enumerate() {
                message.push_str(if i == 0 { ": " } else { ", " });
                message.push_str(&error.message);
            }
            message
        })?;

        let locatable = sel_value
            .cast::<LocatableSelector>()
            .map_err(|e| format!("Invalid selector: {:?}", e))?;

        let elements = document
            .inner
            .introspector()
            .query(&locatable.0)
            .into_iter()
            .collect::<Vec<_>>();

        let array: typst::foundations::Array =
            elements.into_iter().map(IntoValue::into_value).collect();
        serde_json::to_string(&array).map_err(|e| format!("JSON error: {}", e))
    }
}

// ── SimpleWorld — in-memory Typst World implementation ───────────────────────

struct SimpleWorld {
    library: LazyHash<Library>,
    book: LazyHash<FontBook>,
    fonts: Vec<Font>,
    source: Source,
    /// Virtual file system: normalised path string → file bytes.
    files: HashMap<String, Bytes>,
    /// Persistent base layer under [`Self::files`]; survives `set_files`.
    /// Lookups check `files` first, so per-compile files shadow base entries.
    base_files: HashMap<String, Bytes>,
    /// Keys staged by the in-progress `add_base_files` generation.
    staged_base_keys: std::collections::HashSet<String>,
    /// The base file that came last; the next message may go on with it.
    staged_base_file: Option<String>,
    /// Canonical non-main VFS keys requested by Typst since the last drain.
    requested_files: Mutex<BTreeSet<String>>,
    sys_time: Option<i64>,
    /// The inputs [`Self::library`] was built with.
    inputs: HashMap<String, String>,
}

impl SimpleWorld {
    fn new() -> Self {
        let mut fonts = Vec::new();

        // Bundled core fonts
        let bundled = [
            include_bytes!("../../assets/fonts/LibertinusSerif-Regular.otf").as_slice(),
            include_bytes!("../../assets/fonts/LibertinusSerif-Bold.otf").as_slice(),
            include_bytes!("../../assets/fonts/LibertinusSerif-Italic.otf").as_slice(),
            include_bytes!("../../assets/fonts/LibertinusSerif-BoldItalic.otf").as_slice(),
            include_bytes!("../../assets/fonts/NewCMMath-Book.otf").as_slice(),
            include_bytes!("../../assets/fonts/DejaVuSansMono.ttf").as_slice(),
        ];

        for data in bundled {
            fonts.extend(Font::iter(Bytes::new(data.to_vec())));
        }

        Self {
            library: LazyHash::new(Library::builder().build()),
            book: LazyHash::new(FontBook::from_fonts(&fonts)),
            fonts,
            source: Source::new(
                FileId::new(RootedPath::new(
                    VirtualRoot::Project,
                    VirtualPath::new("main.typ").unwrap(),
                )),
                "".into(),
            ),
            files: HashMap::new(),
            base_files: HashMap::new(),
            staged_base_keys: std::collections::HashSet::new(),
            staged_base_file: None,
            requested_files: Mutex::new(BTreeSet::new()),
            sys_time: None,
            inputs: HashMap::new(),
        }
    }

    fn add_fonts(&mut self, font_data: Vec<Vec<u8>>) {
        for data in font_data {
            let bytes = Bytes::new(data);
            self.fonts.extend(Font::iter(bytes));
        }
        self.book = LazyHash::new(FontBook::from_fonts(&self.fonts));
    }

    fn set_markup(&mut self, markup: String) {
        if self.source.text() != markup {
            self.source = Source::new(self.source.id(), markup);
        }
    }

    /// Replaces the entire virtual file system for the next compilation.
    ///
    /// The VFS is reset on every call so that stale files from a previous
    /// compilation do not bleed into the next one. Callers pass the complete
    /// desired file set each time (an empty `virtual_files` means no files).
    fn set_files(&mut self, virtual_files: Vec<VirtualFile>) {
        let mut new_keys = std::collections::HashSet::new();
        for vf in virtual_files {
            let normalised = vf.path.replace('\\', "/");
            new_keys.insert(normalised.clone());

            let new_bytes = Bytes::new(vf.bytes);
            if self
                .files
                .get(&normalised)
                .is_some_and(|existing| existing.as_slice() == new_bytes.as_slice())
            {
                continue; // Skip if bytes are identical to preserve cache
            }
            self.files.insert(normalised, new_bytes);
        }
        self.files.retain(|k, _| new_keys.contains(k));
    }

    /// Stages one chunk of the base file layer (see
    /// [`TypstEngine::add_base_files`]). Same replace-with-cache-preservation
    /// contract as [`Self::set_files`], split across a generation of chunked
    /// calls: `first` resets the staged key set, every chunk upserts (with
    /// the identical-bytes skip), and `last` retains only the keys this
    /// generation staged.
    fn add_base_files(&mut self, virtual_files: Vec<VirtualFile>, first: bool, last: bool) {
        if first {
            self.staged_base_keys.clear();
            self.staged_base_file = None;
        }
        for vf in virtual_files {
            let normalised = vf.path.replace('\\', "/");
            let mut new_bytes = vf.bytes;
            if self.staged_base_file.as_ref() == Some(&normalised) {
                // The next part of a file too large for one message.
                if let Some(start) = self.base_files.get(&normalised) {
                    new_bytes = [start.as_slice(), &new_bytes].concat();
                }
            }
            self.staged_base_keys.insert(normalised.clone());
            self.staged_base_file = Some(normalised.clone());

            if self
                .base_files
                .get(&normalised)
                .is_some_and(|existing| existing.as_slice() == new_bytes)
            {
                continue; // Skip if bytes are identical to preserve cache
            }
            self.base_files.insert(normalised, Bytes::new(new_bytes));
        }
        if last {
            self.staged_base_file = None;
            let staged = std::mem::take(&mut self.staged_base_keys);
            self.base_files.retain(|k, _| staged.contains(k));
        }
    }

    /// Two-layer VFS lookup: per-compile files shadow the persistent base.
    fn vfs_get(&self, key: &str) -> Option<&Bytes> {
        self.files.get(key).or_else(|| self.base_files.get(key))
    }

    fn record_file_request(&self, id: FileId) -> String {
        let key = self.vfs_key(id);
        if id != self.source.id() {
            self.requested_files
                .lock()
                .unwrap_or_else(|e| e.into_inner())
                .insert(key.clone());
        }
        key
    }

    fn take_requested_files(&self) -> Vec<String> {
        std::mem::take(
            &mut *self
                .requested_files
                .lock()
                .unwrap_or_else(|e| e.into_inner()),
        )
        .into_iter()
        .collect()
    }

    fn set_sys_time(&mut self, sys_time: Option<i64>) {
        self.sys_time = sys_time;
    }

    fn set_inputs(&mut self, inputs: Option<HashMap<String, String>>) {
        let inputs = inputs.unwrap_or_default();
        // A vault scan compiles thousands of notes with the same inputs.
        if inputs == self.inputs {
            return;
        }
        let mut dict = Dict::new();
        for (k, v) in &inputs {
            dict.insert(k.as_str().into(), v.as_str().into_value());
        }
        self.inputs = inputs;
        self.library = LazyHash::new(Library::builder().with_inputs(dict).build());
    }

    /// Computes the in-memory VFS lookup key for a [FileId].
    ///
    /// Project-rooted files (the common case) key on their bare normalised
    /// vpath, as before. Package-rooted files — i.e. those reached through a
    /// Typst-Universe-style import such as `#import "@preview/name:version"`
    /// — are remapped onto the vault's existing package-vendoring layout,
    /// `_system/packages/{name}/{version}/{vpath}`. The namespace
    /// (`@preview` vs `@local`) is intentionally ignored: both resolve to the
    /// same vendored location.
    fn vfs_key(&self, id: FileId) -> String {
        let vpath = id.vpath().get_without_slash().replace('\\', "/");
        match id.root() {
            VirtualRoot::Project => vpath,
            VirtualRoot::Package(spec) => {
                format!("_system/packages/{}/{}/{}", spec.name, spec.version, vpath)
            }
        }
    }
}

impl typst::World for SimpleWorld {
    fn library(&self) -> &LazyHash<Library> {
        &self.library
    }

    fn book(&self) -> &LazyHash<FontBook> {
        &self.book
    }

    fn main(&self) -> FileId {
        self.source.id()
    }

    fn source(&self, id: FileId) -> Result<Source, FileError> {
        // Fast path: the main file.
        if id == self.source.id() {
            return Ok(self.source.clone());
        }

        // Included `.typ` files: look them up in the virtual file system,
        // parse the bytes as UTF-8, and return a fresh Source.
        let key = self.record_file_request(id);

        match self.vfs_get(&key) {
            Some(bytes) => {
                let text = std::str::from_utf8(bytes).map_err(|_| FileError::InvalidUtf8)?;
                Ok(Source::new(id, text.to_string()))
            }
            None => Err(FileError::NotFound(id.vpath().get_without_slash().into())),
        }
    }

    fn font(&self, index: usize) -> Option<Font> {
        self.fonts.get(index).cloned()
    }

    fn file(&self, id: FileId) -> Result<Bytes, FileError> {
        // Resolve the file id to its VFS lookup key (accounting for
        // package-rooted paths) and look it up in our in-memory virtual file
        // system.
        let key = self.record_file_request(id);

        self.vfs_get(&key)
            .cloned()
            .ok_or_else(|| FileError::NotFound(id.vpath().get_without_slash().into()))
    }

    fn today(&self, offset: Option<Duration>) -> Option<Datetime> {
        let base_timestamp = self.sys_time.unwrap_or_else(|| {
            // Fallback to current system time if none provided
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.as_secs() as i64)
                .unwrap_or(0)
        });

        // `datetime.today()` is the date here; `today(offset: ..)` counts
        // from UTC.
        let offset_secs = match offset {
            Some(offset) => offset.seconds() as i64,
            None => local_offset_secs(base_timestamp),
        };
        let final_timestamp = base_timestamp + offset_secs;

        time::OffsetDateTime::from_unix_timestamp(final_timestamp)
            .ok()
            .and_then(|dt| Datetime::from_ymd(dt.year(), dt.month() as u8, dt.day()))
    }
}

// ── Helpers ──────────────────────────────────────────────────────────────────

/// This device's distance from UTC at `timestamp`, summer time included.
fn local_offset_secs(timestamp: i64) -> i64 {
    use chrono::{Offset, TimeZone};
    chrono::Local
        .timestamp_opt(timestamp, 0)
        .single()
        .map_or(0, |at| at.offset().fix().local_minus_utc() as i64)
}

/// Resolves a [DiagSpan] against [world] to a 1-based (line, column) pair.
///
/// Returns `None` if the span is detached (no file id) or the source cannot
/// be retrieved — this is expected for diagnostics generated from built-in
/// Typst library code.
fn resolve_span(
    diag_span: DiagSpan,
    world: &SimpleWorld,
) -> Option<(TypstSourceLocation, TypstSourceLocation)> {
    let (id, range) = match diag_span.get() {
        DiagSpanKind::Number { id, num, sub_range } => {
            (id, world.source(id).ok()?.range(num, sub_range)?)
        }
        DiagSpanKind::Range { id, range } => (id, range),
        DiagSpanKind::Detached => return None,
    };

    let source = world.source(id).ok()?;
    let lines = source.lines();

    let (start_line, start_col) = lines.byte_to_line_column(range.start)?;
    let end_byte = range.end.saturating_sub(1);
    let (end_line, end_col) = lines
        .byte_to_line_column(end_byte)
        .unwrap_or((start_line, start_col));

    Some((
        TypstSourceLocation {
            line: (start_line + 1) as u32,
            column: (start_col + 1) as u32,
        },
        TypstSourceLocation {
            line: (end_line + 1) as u32,
            column: (end_col + 1) as u32,
        },
    ))
}

/// Maps a single Typst [SourceDiagnostic] into our FRB-bridged [TypstDiagnostic].
///
/// Used for both compile errors and compile warnings.
fn map_diagnostic(e: &typst::diag::SourceDiagnostic, world: &SimpleWorld) -> TypstDiagnostic {
    let severity = match e.severity {
        typst::diag::Severity::Error => TypstSeverity::Error,
        typst::diag::Severity::Warning => TypstSeverity::Warning,
    };
    let (span_start, span_end) = resolve_span(e.span, world)
        .map(|(s, e)| (Some(s), Some(e)))
        .unwrap_or((None, None));
    TypstDiagnostic {
        severity,
        message: e.message.to_string(),
        hints: e.hints.iter().map(|h| h.v.to_string()).collect(),
        span_start,
        span_end,
    }
}

fn map_errors(errs: &[typst::diag::SourceDiagnostic], world: &SimpleWorld) -> TypstCompileError {
    TypstCompileError {
        diagnostics: errs.iter().map(|e| map_diagnostic(e, world)).collect(),
    }
}

/// A number for one [`TypstEngine::compile`].
#[frb(sync)]
pub fn new_drawing() -> u32 {
    crate::limits::new_number()
}

/// Ends the compile with this number, also one that still waits. Its error
/// means only that nobody needs it.
#[frb(sync)]
pub fn stop_drawing(number: u32) {
    crate::limits::stop(number);
}

#[frb(sync)]
pub fn get_typst_version() -> String {
    env!("TYPST_VERSION").to_string()
}

const EVERYTHING: &str = "= Title\n_a_ *b* `c` $ sum_(i=0)^n x_i / 2 $\n\
        ```rust\nfn main() {}\n```\n#table[a][b]\n#lorem(50)\n\
        #set text(hyphenate: true, lang: \"de\")\n#lorem(50)\n\
        #cite(<a>)\n#bibliography(bytes(\"@book{a, title={T}, author={A}, year={2000}}\"))";

/// Draws a page with everything that Typst or its PDF export builds once and
/// keeps. Runs without the limit, see `limits.rs`.
pub(crate) fn draw_everything_once() {
    let mut world = SimpleWorld::new();
    world.set_markup(EVERYTHING.to_string());
    if let Ok(document) = typst::compile::<PagedDocument>(&world).output {
        let _ = typst_pdf::pdf(&document, &typst_pdf::PdfOptions::default());
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_engine_initialization() {
        let engine = TypstEngine::new();
        // Check that bundled fonts are loaded
        assert!(engine.world.fonts.len() >= 3);
    }

    #[test]
    fn test_bundles_libertinus_bold_and_italic() {
        // Without these, bold and italic fell back to Regular, so app-built
        // PDFs broke lines differently from `typst compile`.
        use typst::text::{FontStyle, FontWeight};
        let engine = TypstEngine::new();
        let has = |weight: FontWeight, style: FontStyle| {
            engine.world.fonts.iter().any(|font| {
                let info = font.info();
                info.family == "Libertinus Serif"
                    && info.variant.weight == weight
                    && info.variant.style == style
            })
        };
        assert!(has(FontWeight::BOLD, FontStyle::Normal));
        assert!(has(FontWeight::REGULAR, FontStyle::Italic));
        assert!(has(FontWeight::BOLD, FontStyle::Italic));
    }

    #[test]
    fn test_a_base_file_in_parts_is_joined() {
        let mut engine = TypstEngine::new();
        let part = |path: &str, text: &str| VirtualFile {
            path: path.into(),
            bytes: text.into(),
        };
        let text = |engine: &TypstEngine, path: &str| {
            let bytes = engine.world.vfs_get(path).unwrap();
            String::from_utf8(bytes.as_slice().to_vec()).unwrap()
        };
        for _ in 0..2 {
            // The second time over what the first one left.
            engine.add_base_files(vec![part("a.csv", "1"), part("big.csv", "one,")], true, false);
            engine.add_base_files(vec![part("big.csv", "two,")], false, false);
            engine.add_base_files(vec![part("big.csv", "three"), part("b.csv", "2")], false, false);
            engine.add_base_files(vec![], false, true);
            assert_eq!(text(&engine, "big.csv"), "one,two,three");
            assert_eq!(text(&engine, "a.csv") + &text(&engine, "b.csv"), "12");
        }
        engine.add_base_files(vec![part("big.csv", "new")], true, true);
        assert_eq!(text(&engine, "big.csv"), "new");
        assert!(engine.world.vfs_get("a.csv").is_none());
    }

    #[test]
    fn test_vfs_normalization() {
        let mut world = SimpleWorld::new();
        let files = vec![VirtualFile {
            path: "subdir\\test.typ".to_string(),
            bytes: b"= Test".to_vec(),
        }];
        world.set_files(files);
        // Backslashes should be normalized to forward slashes
        assert!(world.files.contains_key("subdir/test.typ"));
        assert_eq!(
            world.files.get("subdir/test.typ").unwrap().as_slice(),
            b"= Test"
        );
    }

    #[test]
    fn test_basic_compilation() {
        let mut engine = TypstEngine::new();
        let doc = engine
            .compile("= Hello".to_string(), vec![], None, None, None)
            .unwrap();
        let pdf = doc.export_pdf().unwrap();
        assert!(!pdf.is_empty());
        assert_eq!(doc.page_count(), 1);
    }

    #[test]
    fn test_compile_error() {
        let mut engine = TypstEngine::new();
        let result = engine.compile("#invalid_call()".to_string(), vec![], None, None, None);
        assert!(result.is_err());
        let err = result.unwrap_err();
        assert!(!err.diagnostics.is_empty());
        assert_eq!(err.diagnostics[0].severity, TypstSeverity::Error);
    }

    #[test]
    fn a_page_with_a_huge_loop_ends_with_a_message() {
        let mut engine = TypstEngine::new();
        for page in [
            "#let all = range(1000000000)",
            "#for i in range(100000000) [word #i ]",
        ] {
            let error = engine.compile(page.to_string(), vec![], None, None, None).unwrap_err();
            assert_eq!(error.diagnostics[0].message, crate::limits::TOO_MUCH_MEMORY);
        }
        // The engine draws the next page as before.
        assert!(engine.compile("= Hello".to_string(), vec![], None, None, None).is_ok());
    }

    #[test]
    fn the_page_with_everything_is_valid() {
        let mut engine = TypstEngine::new();
        let page = EVERYTHING.to_string();
        let document = engine.compile(page, vec![], None, None, None).unwrap();
        assert!(document.export_pdf().is_ok());
    }

    #[test]
    fn a_stop_at_any_moment_leaves_typst_whole() {
        use crate::limits::{MIB, TOO_MUCH_MEMORY, limited_to};
        let time = std::time::Duration::from_secs(60);
        // Page breaks make Typst lay out on several threads.
        let page = |i: usize| {
            format!(
                "#set page(height: {}pt)\n= Part {i}\n#lorem(900)\n\
                 $ sum_(i=0)^n vec(x_i, {i}) / sqrt(y) $\n\
                 ```rust\nfn main() {{ let a = {i}; }}\n```\n\
                 #table(columns: 4, ..range(80).map(str))\n",
                400 + i
            )
        };
        // The app does it when a page gets near the limit.
        draw_everything_once();
        let mut engine = TypstEngine::new();
        let mut stopped = 0;
        for limit in 1..40 {
            // A page of its own each time: nothing comes from Typst's cache.
            let source: String = (limit * 20..limit * 20 + 12).map(page).collect();
            engine.world.set_markup(source);
            let world = &engine.world;
            let result = limited_to(limit as i64 * MIB, time, || {
                let document = typst::compile::<PagedDocument>(world).output.unwrap();
                typst_pdf::pdf(&document, &typst_pdf::PdfOptions::default())
                    .unwrap()
                    .len()
            });
            if let Err(reason) = result {
                assert_eq!(reason, TOO_MUCH_MEMORY);
                stopped += 1;
            }
        }
        assert!(stopped > 5, "only {stopped} were stopped");
        let whole = engine
            .compile((0..12).map(page).collect(), vec![], None, None, None)
            .unwrap();
        assert!(whole.page_count() > 12);
        assert!(!whole.export_pdf().unwrap().is_empty());
    }

    #[test]
    fn test_svg_export() {
        let mut engine = TypstEngine::new();
        let doc = engine
            .compile("= Hello".to_string(), vec![], None, None, None)
            .unwrap();
        let svg = doc.export_svg(0).unwrap();
        assert!(svg.contains("<svg"));
    }

    #[test]
    fn test_page_info() {
        let mut engine = TypstEngine::new();
        let doc = engine
            .compile("= Hello".to_string(), vec![], None, None, None)
            .unwrap();
        let info = doc.page_info(0).unwrap();
        assert!(info.width_pt > 0.0);
        assert!(info.height_pt > 0.0);

        let err = doc.page_info(1);
        assert!(err.is_err());
    }

    #[test]
    fn test_render_page() {
        let mut engine = TypstEngine::new();
        let doc = engine
            .compile("= Hello".to_string(), vec![], None, None, None)
            .unwrap();
        let render = doc.render_page(0, 2.0).unwrap();
        assert!(render.width > 0);
        assert!(render.height > 0);
        assert!(!render.bytes.is_empty());

        let err = doc.render_page(1, 2.0);
        assert!(err.is_err());
    }

    #[test]
    fn test_query() {
        let mut engine = TypstEngine::new();
        let doc = engine
            .compile("= Heading 1\n<my-label>".to_string(), vec![], None, None, None)
            .unwrap();
        let json = engine.query(&doc, "<my-label>".to_string()).unwrap();
        assert!(json.contains("Heading 1"));
    }

    #[test]
    fn test_export_svg_out_of_bounds() {
        let mut engine = TypstEngine::new();
        let doc = engine
            .compile("= Hello".to_string(), vec![], None, None, None)
            .unwrap();
        let err = doc.export_svg(1);
        assert!(err.is_err());
    }

    #[test]
    fn test_add_fonts() {
        let mut engine = TypstEngine::new();
        let initial_len = engine.world.fonts.len();
        engine.add_fonts(vec![]);
        assert_eq!(engine.world.fonts.len(), initial_len);
    }

    #[test]
    fn test_vfs_source_and_file() {
        use typst::World;
        let mut world = SimpleWorld::new();
        let files = vec![
            VirtualFile {
                path: "test.png".to_string(),
                bytes: b"fake_png_data".to_vec(),
            },
            VirtualFile {
                path: "inc.typ".to_string(),
                bytes: b"Hello".to_vec(),
            },
            VirtualFile {
                path: "bad_utf8.typ".to_string(),
                bytes: vec![0xFF, 0xFE, 0xFD],
            },
        ];
        world.set_files(files);

        let inc_id = FileId::new(RootedPath::new(
            VirtualRoot::Project,
            VirtualPath::new("inc.typ").unwrap(),
        ));
        let png_id = FileId::new(RootedPath::new(
            VirtualRoot::Project,
            VirtualPath::new("test.png").unwrap(),
        ));
        let bad_utf8_id = FileId::new(RootedPath::new(
            VirtualRoot::Project,
            VirtualPath::new("bad_utf8.typ").unwrap(),
        ));
        let missing_id = FileId::new(RootedPath::new(
            VirtualRoot::Project,
            VirtualPath::new("missing.typ").unwrap(),
        ));

        // test source()
        let source_inc = world.source(inc_id).unwrap();
        assert_eq!(source_inc.text(), "Hello");

        assert!(world.source(missing_id).is_err());
        assert!(world.source(bad_utf8_id).is_err());

        // test file()
        let file_png = world.file(png_id).unwrap();
        assert_eq!(file_png.as_slice(), b"fake_png_data");

        assert!(world.file(missing_id).is_err());
    }

    #[test]
    fn test_sys_time() {
        use typst::World;
        let mut world = SimpleWorld::new();
        world.set_sys_time(Some(1609459200)); // 2021-01-01T00:00:00Z
        let utc = Duration::construct(0, 0, 0, 0, 0);
        let today = world.today(Some(utc)).unwrap();
        assert_eq!(today.year(), Some(2021));
        assert_eq!(today.month(), Some(1));
        assert_eq!(today.day(), Some(1));
    }

    /// The time zone is read once per process, so each zone gets its own.
    #[cfg(unix)]
    #[test]
    fn today_is_the_date_in_the_local_time_zone() {
        use typst::World;
        const NAME: &str = "api::typst::tests::today_is_the_date_in_the_local_time_zone";
        if let Ok(day) = std::env::var("ANTHORUM_TEST_DAY") {
            let mut world = SimpleWorld::new();
            world.set_sys_time(Some(1609459200 + 11 * 3600)); // 11:00 UTC, 1 January 2021
            let today = world.today(None).unwrap();
            assert_eq!(today.day(), Some(day.parse().unwrap()));
            return;
        }
        for (zone, day) in [
            ("UTC", "1"),
            ("Pacific/Kiritimati", "2"), // UTC+14
            ("Pacific/Niue", "1"),       // UTC-11
            ("Etc/GMT+12", "31"),        // UTC-12
        ] {
            let status = std::process::Command::new(std::env::current_exe().unwrap())
                .args(["--exact", NAME])
                .env("TZ", zone)
                .env("ANTHORUM_TEST_DAY", day)
                .status()
                .unwrap();
            assert!(status.success(), "{zone}");
        }
    }

    #[test]
    fn inputs_change_between_compiles_and_go_away() {
        let mut engine = TypstEngine::new();
        let mut compile = |inputs: Option<&str>| {
            let inputs = inputs.map(|v| HashMap::from([("a".to_string(), v.to_string())]));
            let markup = "#metadata(sys.inputs.at(\"a\", default: \"none\")) <x>";
            let doc = engine
                .compile(markup.into(), vec![], None, inputs, None)
                .unwrap();
            engine.query(&doc, "<x>".into()).unwrap()
        };
        assert!(compile(Some("one")).contains("one"));
        assert!(compile(Some("one")).contains("one"));
        assert!(compile(Some("two")).contains("two"));
        assert!(compile(None).contains("none"));
    }

    #[test]
    fn test_coverage_extra() {
        use typst::World;
        let mut engine = TypstEngine::new();

        let font_data = include_bytes!("../../assets/fonts/DejaVuSansMono.ttf").to_vec();
        engine.add_fonts(vec![font_data]);

        let world = SimpleWorld::new();
        let today = world.today(None);
        assert!(today.is_some());

        // Test Detached span via syntax error or manual
        let markup = "#set text(font: \"__NonExistent__\")\n= Test\n#assert(1 == 1)".to_string();
        let doc = engine.compile(markup, vec![], None, None, None).unwrap();
        let _warnings = doc.warnings();

        // 1. Cover query evaluate selector error (lines 245-251)
        let query_err = engine.query(&doc, "<invalid> syntax".to_string());
        assert!(query_err.is_err());

        // 2. Cover DiagSpanKind::Range or Detached
        // We can just construct a SourceDiagnostic and map it directly
        use typst::diag::SourceDiagnostic;
        use typst::syntax::Span;
        let diag = SourceDiagnostic::error(Span::detached(), "Detached error");
        let mapped = map_diagnostic(&diag, &world);
        assert!(mapped.span_start.is_none());

        // 3. Cover set_inputs loop
        let mut inputs = HashMap::new();
        inputs.insert("test_key".to_string(), "test_val".to_string());
        let _ = engine.compile(
            "#sys.inputs.test_key".to_string(),
            vec![],
            None,
            Some(inputs),
            None,
        );
    }

    #[test]
    fn test_vfs_identical_cache_continue() {
        let mut world = SimpleWorld::new();
        let files = vec![VirtualFile {
            path: "test.png".to_string(),
            bytes: b"fake_png_data".to_vec(),
        }];
        world.set_files(files.clone());
        world.set_files(files); // This should hit the 'continue'
    }

    #[test]
    fn resolves_package_rooted_fileid_via_name_version_key() {
        use typst::syntax::package::{PackageSpec, PackageVersion};
        use typst::World;

        let mut world = SimpleWorld::new();
        let files = vec![VirtualFile {
            path: "_system/packages/tylog/0.1.0/lib.typ".to_string(),
            bytes: b"= Vendored package".to_vec(),
        }];
        world.set_files(files);

        let spec = PackageSpec {
            namespace: "preview".into(),
            name: "tylog".into(),
            version: PackageVersion {
                major: 0,
                minor: 1,
                patch: 0,
            },
        };
        let pkg_id = FileId::new(RootedPath::new(
            VirtualRoot::Package(spec),
            VirtualPath::new("lib.typ").unwrap(),
        ));

        let source = world.source(pkg_id).unwrap();
        assert_eq!(source.text(), "= Vendored package");

        let file = world.file(pkg_id).unwrap();
        assert_eq!(file.as_slice(), b"= Vendored package");
    }

    #[test]
    fn project_rooted_fileid_resolution_unchanged() {
        use typst::World;

        let mut world = SimpleWorld::new();
        let files = vec![VirtualFile {
            path: "_system/tylog.typ".to_string(),
            bytes: b"= Project file".to_vec(),
        }];
        world.set_files(files);

        let project_id = FileId::new(RootedPath::new(
            VirtualRoot::Project,
            VirtualPath::new("/_system/tylog.typ").unwrap(),
        ));

        let source = world.source(project_id).unwrap();
        assert_eq!(source.text(), "= Project file");

        let file = world.file(project_id).unwrap();
        assert_eq!(file.as_slice(), b"= Project file");
    }

    #[test]
    fn requested_files_are_canonical_drained_and_retry_safe() {
        let mut engine = TypstEngine::new();
        let markup = r#"
#import "static.typ": static
#let dynamic_path = "dynamic.typ"
#import dynamic_path: dynamic
#static()
#dynamic()
"#;

        // The first failed attempt names only the static import. Its key is
        // drained before a caller supplies the requested bytes for a retry.
        assert!(engine.compile(markup.into(), vec![], None, None, None).is_err());
        assert_eq!(engine.take_requested_files(), vec!["static.typ"]);
        assert!(engine.take_requested_files().is_empty());

        // Supplying the static file exposes its transitive request.
        assert!(engine
            .compile(
                markup.into(),
                vec![VirtualFile {
                    path: "static.typ".into(),
                    bytes: b"#import \"transitive.typ\": transitive\n#let static() = transitive()"
                        .to_vec(),
                }],
                None,
                None,
                None,
            )
            .is_err());
        assert_eq!(
            engine.take_requested_files(),
            vec!["static.typ", "transitive.typ"]
        );

        // After the transitive retry succeeds, Typst evaluates the dynamic
        // import and records the concrete path from the same resolver.
        assert!(engine
            .compile(
                markup.into(),
                vec![
                    VirtualFile {
                        path: "static.typ".into(),
                        bytes:
                            b"#import \"transitive.typ\": transitive\n#let static() = transitive()"
                                .to_vec(),
                    },
                    VirtualFile {
                        path: "transitive.typ".into(),
                        bytes: b"#let transitive() = [transitive]".to_vec(),
                    },
                ],
                None,
                None,
                None,
            )
            .is_err());
        assert_eq!(
            engine.take_requested_files(),
            vec!["dynamic.typ", "static.typ", "transitive.typ"]
        );

        engine
            .compile(
                markup.into(),
                vec![
                    VirtualFile {
                        path: "static.typ".into(),
                        bytes:
                            b"#import \"transitive.typ\": transitive\n#let static() = transitive()"
                                .to_vec(),
                    },
                    VirtualFile {
                        path: "transitive.typ".into(),
                        bytes: b"#let transitive() = [transitive]".to_vec(),
                    },
                    VirtualFile {
                        path: "dynamic.typ".into(),
                        bytes: b"#let dynamic() = [dynamic]".to_vec(),
                    },
                ],
                None,
                None,
                None,
            )
            .unwrap();
        assert_eq!(
            engine.take_requested_files(),
            vec!["dynamic.typ", "static.typ", "transitive.typ"]
        );
        assert!(engine.take_requested_files().is_empty());
    }

    #[test]
    fn requested_package_file_uses_vendored_vfs_key() {
        use typst::syntax::package::{PackageSpec, PackageVersion};
        use typst::World;

        let world = SimpleWorld::new();
        let id = FileId::new(RootedPath::new(
            VirtualRoot::Package(PackageSpec {
                namespace: "preview".into(),
                name: "tylog".into(),
                version: PackageVersion {
                    major: 0,
                    minor: 1,
                    patch: 0,
                },
            }),
            VirtualPath::new("lib.typ").unwrap(),
        ));

        assert!(world.source(id).is_err());
        assert_eq!(
            world.take_requested_files(),
            vec!["_system/packages/tylog/0.1.0/lib.typ"]
        );
        assert!(world.take_requested_files().is_empty());
    }

    #[test]
    fn test_diag_span_range() {
        use typst::syntax::{DiagSpan, FileId, RootedPath, VirtualPath, VirtualRoot};
        let world = SimpleWorld::new();
        let id = FileId::new(RootedPath::new(
            VirtualRoot::Project,
            VirtualPath::new("main.typ").unwrap(),
        ));
        let diag_span = DiagSpan::from_range(id, 0..1);
        let res = resolve_span(diag_span, &world);
        assert!(res.is_some());
    }
}
