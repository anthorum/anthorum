//! Explorer thumbnails and preview pane for Anthorum notes (`.typ`)
//! (docs/app-folders.md → File previews).
//!
//! A per-user in-process COM server: no admin rights, registered under
//! `HKCU\Software\Classes` by `DllRegisterServer` (the app runs
//! `regsvr32 /s` on its copy in `System\shell\<version>`). Both handlers run
//! `anthorum-engine thumbnail` from `System\bin` and show page 1.

pub mod render;

#[cfg(windows)]
mod com;
