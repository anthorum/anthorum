//! `anthorum-engine thumbnail <in.typ> <out.png> [--size N] [--root DIR]`:
//! page 1 of a note as a PNG, for the file managers' thumbnails and previews
//! (docs/app-folders.md → File previews): the Linux `.thumbnailer`, the
//! macOS Quick Look thumbnail and the Windows thumbnail handler all call it.
//!
//! Never downloads packages (a thumbnailer must be quick and offline) and
//! skips system fonts unless `--system-fonts` is given (a full font scan
//! costs more than the render). The vault root is the nearest folder above
//! the note that has `.anthorum`, `.tylog` or `_system`, else its own folder.

use std::path::{Path, PathBuf};

use typst::WorldExt;
use typst_layout::PagedDocument;

use crate::world::{EngineWorld, FontOptions, PackageOptions};

/// Runs the subcommand; returns the process exit code.
pub fn run(args: impl Iterator<Item = String>) -> i32 {
    let mut positional = Vec::new();
    let mut size: u32 = 256;
    let mut root: Option<PathBuf> = None;
    let mut fonts = FontOptions {
        system: false,
        ..FontOptions::default()
    };
    let mut args = args;
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--size" => size = args.next().and_then(|s| s.parse().ok()).unwrap_or(size),
            "--root" => root = args.next().map(PathBuf::from),
            "--system-fonts" => fonts.system = true,
            _ => positional.push(PathBuf::from(arg)),
        }
    }
    let [input, output] = positional.as_slice() else {
        eprintln!("usage: anthorum-engine thumbnail <in.typ> <out.png> [--size N] [--root DIR]");
        return 64;
    };
    match thumbnail(input, output, size.clamp(16, 4096), root, &fonts) {
        Ok(()) => 0,
        Err(message) => {
            eprintln!("anthorum-engine thumbnail: {message}");
            1
        }
    }
}

/// A home folder is no vault, also when a tool keeps a `.tylog` in it. The
/// macOS extensions have the same rule (VaultLookup.swift).
pub fn is_home_or_above(dir: &Path) -> bool {
    let above = |p: &Path| ["/Users", "/home"].iter().any(|h| p == Path::new(h));
    dir == Path::new("/") || above(dir) || dir.parent().is_some_and(above)
}

/// The nearest folder at or above [file]'s folder that looks like a vault.
pub fn vault_root(file: &Path) -> PathBuf {
    let start = file.parent().unwrap_or(Path::new("."));
    for dir in start.ancestors() {
        if is_home_or_above(dir) {
            break;
        }
        // `.tylog`: a vault not converted yet. The macOS extensions use the
        // same three (macos/TypstQuickLook/VaultLookup.swift).
        if [".anthorum", ".tylog", "_system"]
            .iter()
            .any(|marker| dir.join(marker).is_dir())
        {
            return dir.to_path_buf();
        }
    }
    start.to_path_buf()
}

pub fn thumbnail(
    input: &Path,
    output: &Path,
    size: u32,
    root: Option<PathBuf>,
    fonts: &FontOptions,
) -> Result<(), String> {
    let input = std::fs::canonicalize(input).map_err(|e| format!("{}: {e}", input.display()))?;
    let root = root.unwrap_or_else(|| vault_root(&input));
    let root = std::fs::canonicalize(&root).unwrap_or(root);
    let packages = PackageOptions {
        offline: true,
        confined: true,
        ..PackageOptions::default()
    };
    let mut world = EngineWorld::new(root, fonts, &packages);
    let main = world.file_id(&input)?;
    world.reset(main);
    let document = typst::compile::<PagedDocument>(&world)
        .output
        .map_err(|errors| {
            errors
                .first()
                .map(|e| {
                    let at = world
                        .range(e.span)
                        .map(|r| format!(" (byte {})", r.start))
                        .unwrap_or_default();
                    format!("{}{at}", e.message)
                })
                .unwrap_or_else(|| "compile failed".into())
        })?;
    let page = document.pages().first().ok_or("the note has no pages")?;
    let (width, height) = (page.frame.width().to_pt(), page.frame.height().to_pt());
    let longest = width.max(height).max(1.0);
    let options = typst_render::RenderOptions {
        pixel_per_pt: typst::utils::Scalar::new(size as f64 / longest),
        ..Default::default()
    };
    let pixmap = typst_render::render(page, &options);
    let png = pixmap.encode_png().map_err(|e| e.to_string())?;
    std::fs::write(output, png).map_err(|e| format!("cannot write {}: {e}", output.display()))
}
