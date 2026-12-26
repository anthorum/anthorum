//! The engine's [`World`]: project files from the vault root on disk,
//! editor buffers on top, packages from the vault's `_system/packages`, then
//! `--package-path` folders, the local Typst package folders, and Typst
//! Universe (never with `--offline`), embedded and system fonts.

use std::collections::HashMap;
use std::path::{Path, PathBuf};

use typst::diag::{FileError, FileResult, PackageError};
use typst::foundations::{Bytes, Datetime, Duration};
use typst::syntax::package::PackageSpec;
use typst::syntax::{FileId, RootedPath, Source, VirtualPath, VirtualRoot};
use typst::text::{Font, FontBook};
use typst::utils::LazyHash;
use typst::{Library, LibraryExt, World};
use typst_ide::IdeWorld;
use typst_kit::datetime::Time;
use typst_kit::downloader::SystemDownloader;
use typst_kit::files::{FileLoader, FileStore, FsRoot};
use typst_kit::fonts::{self, FontStore};
use typst_kit::packages::{FsPackages, SystemPackages};

/// Where fonts come from (`--font-path`, `--no-system-fonts`).
pub struct FontOptions {
    pub paths: Vec<PathBuf>,
    pub system: bool,
}

impl Default for FontOptions {
    fn default() -> Self {
        Self {
            paths: Vec::new(),
            system: true,
        }
    }
}

/// Where packages come from (`--package-path`, `--offline`).
#[derive(Default)]
pub struct PackageOptions {
    /// Folders laid out like Typst's package folders: `<namespace>/<name>/<version>`.
    pub paths: Vec<PathBuf>,
    /// Never download: a package not found locally is an error.
    pub offline: bool,
    /// Only plain, visible files inside the root are read (thumbnails, which
    /// the system makes by itself).
    pub confined: bool,
}

/// Project files from the vault; packages from, in order: the vault's
/// `_system/packages/<name>/<version>` (the layout the app vendors into, the
/// namespace ignored as in the app), [PackageOptions::paths], Typst's data and
/// cache folders, and, unless offline, a download from Typst Universe into
/// the cache.
pub struct EngineFiles {
    project: FsRoot,
    vault_packages: PathBuf,
    local: Vec<FsPackages>,
    system: SystemPackages,
    offline: bool,
    confined: bool,
}

impl EngineFiles {
    fn new(root: &Path, options: &PackageOptions) -> Self {
        let mut local: Vec<FsPackages> = options.paths.iter().map(FsPackages::new).collect();
        local.extend(FsPackages::system_data());
        local.extend(FsPackages::system_cache());
        Self {
            project: FsRoot::new(root.to_path_buf()),
            vault_packages: root.join("_system").join("packages"),
            local,
            system: SystemPackages::new(SystemDownloader::new(concat!(
                "anthorum-engine/",
                env!("CARGO_PKG_VERSION")
            ))),
            offline: options.offline,
            confined: options.confined,
        }
    }

    fn package_root(&self, spec: &PackageSpec) -> FileResult<FsRoot> {
        let vendored = self
            .vault_packages
            .join(spec.name.as_str())
            .join(spec.version.to_string());
        if vendored.is_dir() {
            return Ok(FsRoot::new(vendored));
        }
        if let Some(root) = self.local.iter().find_map(|dir| dir.obtain(spec)) {
            return Ok(root);
        }
        if self.offline {
            return Err(PackageError::Other(Some(
                format!(
                    "{spec} is not in the vault's _system/packages or a local package \
                     folder, and downloads are off (--offline)"
                )
                .into(),
            ))
            .into());
        }
        Ok(self.system.obtain(spec)?)
    }

    pub fn resolve(&self, id: FileId) -> FileResult<PathBuf> {
        self.root(id)?.resolve(id.vpath())
    }

    fn root(&self, id: FileId) -> FileResult<FsRoot> {
        match id.root() {
            VirtualRoot::Project => Ok(self.project.clone()),
            VirtualRoot::Package(spec) => self.package_root(spec),
        }
    }
}

/// Refuses all but a plain, visible file inside [root]; where a link leads
/// counts. The macOS preview has the same rule (`read_inside` in
/// packages/typst_flutter/rust/src/quicklook_ffi.rs).
fn confined(root: &FsRoot, id: FileId) -> FileResult<()> {
    let hidden = |p: &Path| {
        p.components()
            .any(|c| c.as_os_str().to_string_lossy().starts_with('.'))
    };
    let written = Path::new(id.vpath().get_without_slash());
    let path = root.resolve(id.vpath())?;
    let real = |p: &Path| std::fs::canonicalize(p).map_err(|e| FileError::from_io(e, p));
    let (file, base) = (real(&path)?, real(root.path())?);
    if hidden(written) || file.strip_prefix(&base).map_or(true, hidden) || !file.is_file() {
        return Err(FileError::AccessDenied);
    }
    Ok(())
}

impl FileLoader for EngineFiles {
    fn load(&self, id: FileId) -> FileResult<typst::foundations::Bytes> {
        let root = self.root(id)?;
        if self.confined {
            confined(&root, id)?;
        }
        root.load(id.vpath())
    }
}

pub struct EngineWorld {
    root: PathBuf,
    main: FileId,
    library: LazyHash<Library>,
    fonts: FontStore,
    files: FileStore<EngineFiles>,
    overlays: HashMap<FileId, Source>,
    time: Time,
}

impl EngineWorld {
    /// [font_paths] first (files or folders), then the vault's own
    /// `_system/fonts`, then system fonts unless turned off; Typst's
    /// embedded fonts are always there. Turning system fonts off makes
    /// output the same on every machine.
    ///
    /// Packages come from [packages] (see [EngineFiles]).
    pub fn new(root: PathBuf, options: &FontOptions, packages: &PackageOptions) -> Self {
        let mut fonts = FontStore::new();
        for path in &options.paths {
            fonts.extend(fonts::scan(path));
        }
        let vault_fonts = root.join("_system").join("fonts");
        if vault_fonts.is_dir() {
            fonts.extend(fonts::scan(&vault_fonts));
        }
        fonts.extend(fonts::embedded());
        if options.system {
            fonts.extend(fonts::system());
        }
        let files = FileStore::new(EngineFiles::new(&root, packages));
        let main =
            RootedPath::new(VirtualRoot::Project, VirtualPath::new("/main.typ").unwrap()).intern();
        Self {
            root,
            main,
            library: LazyHash::new(Library::default()),
            fonts,
            files,
            overlays: HashMap::new(),
            time: Time::system(),
        }
    }

    /// The file id of a real path inside the root.
    pub fn file_id(&self, path: &Path) -> Result<FileId, String> {
        let absolute = if path.is_absolute() {
            path.to_path_buf()
        } else {
            self.root.join(path)
        };
        let absolute = std::fs::canonicalize(&absolute).unwrap_or(absolute);
        let vpath = VirtualPath::virtualize(&self.root, &absolute)
            .map_err(|_| format!("{} is outside {}", path.display(), self.root.display()))?;
        Ok(RootedPath::new(VirtualRoot::Project, vpath).intern())
    }

    /// The real path of a file id: the vault file, or the package file in the cache.
    pub fn real_path(&self, id: FileId) -> Option<PathBuf> {
        self.files.loader().resolve(id).ok()
    }

    /// Starts a new compile of [main]: files on disk are read again where
    /// they changed, unchanged ones keep their parsed state.
    pub fn reset(&mut self, main: FileId) {
        self.main = main;
        self.files.reset();
        self.time.reset();
    }

    pub fn set_overlay(&mut self, path: &Path, text: String) -> Result<(), String> {
        let id = self.file_id(path)?;
        match self.overlays.get_mut(&id) {
            Some(source) => {
                source.replace(&text);
            }
            None => {
                self.overlays.insert(id, Source::new(id, text));
            }
        }
        Ok(())
    }

    pub fn remove_overlay(&mut self, path: &Path) -> Result<(), String> {
        let id = self.file_id(path)?;
        self.overlays.remove(&id);
        Ok(())
    }

    pub fn source_of(&self, id: FileId) -> FileResult<Source> {
        World::source(self, id)
    }
}

impl World for EngineWorld {
    fn library(&self) -> &LazyHash<Library> {
        &self.library
    }

    fn book(&self) -> &LazyHash<FontBook> {
        self.fonts.book()
    }

    fn main(&self) -> FileId {
        self.main
    }

    fn source(&self, id: FileId) -> FileResult<Source> {
        match self.overlays.get(&id) {
            Some(source) => Ok(source.clone()),
            None => self.files.source(id),
        }
    }

    fn file(&self, id: FileId) -> FileResult<Bytes> {
        match self.overlays.get(&id) {
            Some(source) => Ok(Bytes::from_string(source.text().to_string())),
            None => self.files.file(id),
        }
    }

    fn font(&self, index: usize) -> Option<Font> {
        self.fonts.font(index)
    }

    fn today(&self, offset: Option<Duration>) -> Option<Datetime> {
        self.time.today(offset)
    }
}

impl IdeWorld for EngineWorld {
    fn upcast(&self) -> &dyn World {
        self
    }

    fn files(&self) -> Vec<FileId> {
        let mut out = Vec::new();
        let mut stack = vec![self.root.clone()];
        while let Some(dir) = stack.pop() {
            let Ok(entries) = std::fs::read_dir(&dir) else {
                continue;
            };
            for entry in entries.flatten() {
                let path = entry.path();
                let name = entry.file_name();
                if name.to_string_lossy().starts_with('.') {
                    continue;
                }
                // A linked folder is not entered: it can leave the vault or
                // lead back up. Linked files count when they are inside.
                let Ok(kind) = entry.file_type() else {
                    continue;
                };
                if kind.is_dir() {
                    stack.push(path);
                } else if kind.is_symlink() && path.is_dir() {
                    continue;
                } else if let Ok(id) = self.file_id(&path) {
                    out.push(id);
                }
                if out.len() > 5000 {
                    return out;
                }
            }
        }
        out
    }
}
