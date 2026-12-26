//! Plain C ABI for the macOS Quick Look Preview Extension.
//!
//! Bypasses flutter_rust_bridge entirely (it depends on the Dart VM) and calls
//! the existing [`crate::api::typst::TypstEngine`] directly. Kept in its own
//! module so the Quick Look extension can link against `libtypst_flutter.a`
//! and declare just these symbols in a bridging header.

use std::collections::HashSet;
use std::ffi::{c_char, CStr, CString};
use std::path::Path;
use std::ptr;
use std::slice;

use crate::api::typst::{TypstEngine, VirtualFile};

#[repr(C)]
pub struct TypstQlFile {
    pub path: *const c_char,
    pub bytes: *const u8,
    pub bytes_len: usize,
}

/// Compiles `markup_utf8` as a note of the vault at `root_utf8` and writes the
/// resulting PDF bytes to `out_pdf`/`out_pdf_len`.
///
/// Files are read from the vault only when the note asks for them, so a
/// preview costs what the note uses, not what the vault holds. `files` are
/// the app's own copies of the packages, for a vault that lacks one.
///
/// Returns 0 on success. On failure, returns a non-zero code and writes a
/// human-readable message to `out_error` (owned by the caller — free with
/// [`typst_ql_free_string`]).
///
/// # Safety
/// `markup_utf8` and `root_utf8` must be valid, NUL-terminated UTF-8 C
/// strings. `files` must point to `files_len` valid [`TypstQlFile`] entries
/// whose `path`/`bytes` pointers remain valid for the duration of this call.
/// `out_pdf`, `out_pdf_len` and `out_error` must be valid, non-null
/// out-parameters.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn typst_ql_compile_note(
    markup_utf8: *const c_char,
    root_utf8: *const c_char,
    files: *const TypstQlFile,
    files_len: usize,
    out_pdf: *mut *mut u8,
    out_pdf_len: *mut usize,
    out_error: *mut *mut c_char,
) -> i32 {
    unsafe {
        *out_pdf = ptr::null_mut();
        *out_pdf_len = 0;
        *out_error = ptr::null_mut();
    }

    // A panic inside Typst becomes an error page, not a crashed preview.
    let result = std::panic::catch_unwind(|| {
        let markup = unsafe { text(markup_utf8) }?;
        let root = unsafe { text(root_utf8) }?;
        let bundled = unsafe { bundled_files(files, files_len) }?;
        compile_note(markup, Path::new(&root), bundled)
    })
    .unwrap_or_else(|_| Err("Typst stopped unexpectedly on this note.".into()));
    match result {
        Ok(pdf) => {
            let mut pdf = pdf.into_boxed_slice();
            unsafe {
                *out_pdf_len = pdf.len();
                *out_pdf = pdf.as_mut_ptr();
            }
            std::mem::forget(pdf);
            0
        }
        Err(message) => {
            unsafe {
                *out_error = string_to_c(message);
            }
            1
        }
    }
}

unsafe fn text(utf8: *const c_char) -> Result<String, String> {
    let text = unsafe { CStr::from_ptr(utf8) }.to_str();
    Ok(text.map_err(|_| "text is not valid UTF-8")?.to_string())
}

unsafe fn bundled_files(
    files: *const TypstQlFile,
    files_len: usize,
) -> Result<Vec<VirtualFile>, String> {
    if files_len == 0 {
        return Ok(Vec::new());
    }
    unsafe { slice::from_raw_parts(files, files_len) }
        .iter()
        .map(|file| {
            let path = unsafe { text(file.path) }?;
            let bytes = unsafe { slice::from_raw_parts(file.bytes, file.bytes_len) }.to_vec();
            Ok(VirtualFile { path, bytes })
        })
        .collect()
}

/// What one preview may read. A Quick Look extension that takes more memory
/// than this is ended by macOS.
const MAX_READ: u64 = 100 * 1024 * 1024;

fn compile_note(
    markup: String,
    root: &Path,
    bundled: Vec<VirtualFile>,
) -> Result<Vec<u8>, String> {
    let mut engine = TypstEngine::new();
    engine.add_base_files(bundled, true, false);
    let mut asked = HashSet::new();
    let mut left = MAX_READ;
    loop {
        let result = engine.compile(markup.clone(), vec![], None, None, None);
        // The vault's copy wins over the app's, so a file that was there from
        // the start is looked up in the vault too.
        let mut found = Vec::new();
        for path in engine.take_requested_files() {
            if asked.insert(path.clone())
                && let Some(bytes) = read_inside(root, &path, &mut left)?
            {
                found.push(VirtualFile { path, bytes });
            }
        }
        if !found.is_empty() {
            engine.add_base_files(found, false, false);
            continue;
        }
        return match result {
            Ok(document) => document.export_pdf(),
            Err(error) => {
                let messages = error.diagnostics.iter().map(|d| d.message.clone());
                Err(messages.collect::<Vec<_>>().join("\n"))
            }
        };
    }
}

/// The bytes of `path` inside `root`; None when it is missing, hidden, or a
/// link that leads to a hidden file or out of the vault.
fn read_inside(root: &Path, path: &str, left: &mut u64) -> Result<Option<Vec<u8>>, String> {
    if path.split('/').any(|part| part.is_empty() || part.starts_with('.')) {
        return Ok(None);
    }
    let (Ok(root), Ok(file)) = (root.canonicalize(), root.join(path).canonicalize()) else {
        return Ok(None);
    };
    let Some(size) = file.metadata().ok().filter(|m| m.is_file()).map(|m| m.len()) else {
        return Ok(None);
    };
    // Where a link leads counts, not how it is called.
    let hidden = |p: &Path| p.components().any(|c| c.as_os_str().to_string_lossy().starts_with('.'));
    if file.strip_prefix(&root).map_or(true, hidden) {
        return Ok(None);
    }
    *left = left
        .checked_sub(size)
        .ok_or("This note uses too many large files for a preview.")?;
    Ok(std::fs::read(file).ok())
}

/// Frees a buffer previously returned via `out_pdf`.
///
/// # Safety
/// `ptr` must be a pointer previously returned by [`typst_ql_compile_note`] in
/// `out_pdf`, with the matching `len`, and must not be freed twice.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn typst_ql_free_bytes(ptr: *mut u8, len: usize) {
    if ptr.is_null() {
        return;
    }
    drop(unsafe { Vec::from_raw_parts(ptr, len, len) });
}

/// Frees a string previously returned via `out_error`.
///
/// # Safety
/// `ptr` must be a pointer previously returned by [`typst_ql_compile_note`] in
/// `out_error`, and must not be freed twice.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn typst_ql_free_string(ptr: *mut c_char) {
    if ptr.is_null() {
        return;
    }
    drop(unsafe { CString::from_raw(ptr) });
}

fn string_to_c(message: String) -> *mut c_char {
    CString::new(message.replace('\0', ""))
        .unwrap_or_default()
        .into_raw()
}

#[cfg(test)]
mod tests {
    use super::*;

    struct Vault(std::path::PathBuf);
    impl Drop for Vault {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }

    fn vault(name: &str, files: &[(&str, &str)]) -> Vault {
        let root = std::env::temp_dir().join(format!("anthorum_ql_{name}_{}", std::process::id()));
        for (path, text) in files {
            let path = root.join(path);
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(path, text).unwrap();
        }
        Vault(root)
    }

    fn compile(vault: &Vault, markup: &str, bundled: &[(&str, &str)]) -> Result<Vec<u8>, String> {
        let bundled = bundled.iter().map(|(path, text)| VirtualFile {
            path: path.to_string(),
            bytes: text.as_bytes().to_vec(),
        });
        compile_note(markup.into(), &vault.0, bundled.collect())
    }

    #[test]
    fn reads_the_files_a_note_asks_for_step_by_step() {
        let vault = vault(
            "steps",
            &[
                ("_system/a.typ", "#import \"b.typ\": b\n#let a = b"),
                ("_system/b.typ", "#let b = [two steps away]"),
            ],
        );
        let pdf = compile(&vault, "#import \"/_system/a.typ\": a\n#a", &[]);
        assert!(pdf.unwrap().starts_with(b"%PDF"));
        let error = compile(&vault, "#include \"missing.typ\"", &[]).unwrap_err();
        assert!(error.contains("not found"), "{error}");
    }

    #[test]
    fn the_vaults_copy_wins_over_the_apps() {
        let vault = vault("wins", &[("_system/x.typ", "#let ok = true")]);
        let bundled = [
            ("_system/x.typ", "#let ok = false"),
            ("_system/only.typ", "#let bundled = true"),
        ];
        let markup = "#import \"/_system/x.typ\": ok\n#import \"/_system/only.typ\": bundled\n#assert(ok and bundled)";
        compile(&vault, markup, &bundled).unwrap();
    }

    #[cfg(unix)]
    #[test]
    fn nothing_outside_the_vault_or_hidden_is_read() {
        let outside = vault("outside", &[("secret.txt", "secret")]);
        let vault = vault("inside", &[(".anthorum/key.txt", "key"), ("a.txt", "fine")]);
        std::os::unix::fs::symlink(outside.0.join("secret.txt"), vault.0.join("link.txt")).unwrap();
        std::os::unix::fs::symlink(vault.0.join(".anthorum/key.txt"), vault.0.join("key.txt")).unwrap();
        compile(&vault, "#read(\"a.txt\")", &[]).unwrap();
        for path in ["link.txt", "key.txt", ".anthorum/key.txt", "../secret.txt"] {
            assert!(compile(&vault, &format!("#read(\"{path}\")"), &[]).is_err(), "{path}");
        }
    }

    #[test]
    fn a_note_with_too_much_beside_it_is_refused() {
        let vault = vault("large", &[("a.txt", "12345")]);
        let mut left = 4;
        assert!(read_inside(&vault.0, "a.txt", &mut left).is_err());
        assert_eq!(read_inside(&vault.0, "none.txt", &mut left), Ok(None));
    }
}
