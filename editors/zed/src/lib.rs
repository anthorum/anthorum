//! Anthorum for Zed: starts `anthorum lsp` (docs/editors.md) for Typst files.
//! The server does the work; this file finds it, or downloads it from the last release.
use std::fs;
use zed_extension_api::{
    self as zed,
    http_client::{HttpMethod, HttpRequest, RedirectPolicy},
    settings::LspSettings,
    Architecture, DownloadedFileType, LanguageServerId, LanguageServerInstallationStatus as Status,
    Os, Result,
};

/// Not `latest_github_release`: GitHub answers it 60 times an hour for a whole office or VPN.
const LATEST: &str = "https://github.com/anthorum/anthorum/releases/latest/download";
/// Downloaded versions: `server-<start of the sum>/anthorum`, in the extension's own folder.
const PREFIX: &str = "server-";

struct Anthorum;

fn asset() -> Result<(&'static str, DownloadedFileType, &'static str)> {
    match zed::current_platform() {
        (Os::Mac, Architecture::Aarch64) => Ok((
            "anthorum-cli-macos-arm64.tar.gz",
            DownloadedFileType::GzipTar,
            "anthorum",
        )),
        (Os::Linux, Architecture::X8664) => Ok((
            "anthorum-cli-linux-x64.tar.gz",
            DownloadedFileType::GzipTar,
            "anthorum",
        )),
        // Windows on ARM runs x64 programs.
        (Os::Windows, _) => Ok((
            "anthorum-cli-windows-x64.zip",
            DownloadedFileType::Zip,
            "anthorum.exe",
        )),
        _ => Err("Anthorum has no download for this kind of computer".into()),
    }
}

fn folders() -> Vec<String> {
    let mut found: Vec<String> = fs::read_dir(".")
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|entry| entry.file_name().into_string().ok())
        .filter(|name| name.starts_with(PREFIX))
        .collect();
    found.sort();
    found
}

fn is_file(path: &str) -> bool {
    fs::metadata(path).is_ok_and(|found| found.is_file())
}

/// The start of the last release's SHA-256 sum of [asset]: a new one means a new version.
fn last_sum(asset: &str) -> Result<String> {
    let request = HttpRequest {
        method: HttpMethod::Get,
        url: format!("{LATEST}/{asset}.sha256"),
        headers: vec![],
        body: None,
        redirect_policy: RedirectPolicy::FollowAll,
    };
    let body = request.fetch()?.body;
    let sum = String::from_utf8_lossy(&body);
    match sum.get(..64) {
        Some(sum) if sum.bytes().all(|b| b.is_ascii_hexdigit()) => Ok(sum[..16].to_string()),
        _ => Err(format!("The last release has no sum for {asset}")),
    }
}

/// The last release's server; without a network the one downloaded before.
fn downloaded(id: &LanguageServerId) -> Result<String> {
    let (asset, kind, exe) = asset()?;
    zed::set_language_server_installation_status(id, &Status::CheckingForUpdate);
    let result = last_sum(asset).and_then(|sum| {
        let folder = format!("{PREFIX}{sum}");
        let file = format!("{folder}/{exe}");
        if !is_file(&file) {
            zed::set_language_server_installation_status(id, &Status::Downloading);
            // A download that breaks off must not look like a server.
            let part = "part";
            fs::remove_dir_all(part).ok();
            zed::download_file(&format!("{LATEST}/{asset}"), part, kind)?;
            fs::remove_dir_all(&folder).ok();
            fs::rename(part, &folder).map_err(|e| format!("{folder}: {e}"))?;
        }
        if !is_file(&file) {
            return Err(format!("Server executable is missing: {file}"));
        }
        for old in folders().iter().filter(|name| **name != folder) {
            fs::remove_dir_all(old).ok();
        }
        Ok(file)
    });
    let file = result.or_else(|error| {
        folders()
            .iter()
            .rev()
            .map(|folder| format!("{folder}/{exe}"))
            .find(|file| is_file(file))
            .ok_or(error)
    })?;
    for name in ["anthorum", "anthorum-engine"] {
        let beside = file.replace(exe, &exe.replace("anthorum", name));
        zed::make_file_executable(&beside)?;
    }
    Ok(file)
}

impl zed::Extension for Anthorum {
    fn new() -> Self {
        Self
    }

    fn language_server_command(
        &mut self,
        id: &LanguageServerId,
        worktree: &zed::Worktree,
    ) -> Result<zed::Command> {
        let binary = LspSettings::for_worktree(id.as_ref(), worktree)
            .ok()
            .and_then(|settings| settings.binary);
        let (path, arguments, env) = match binary {
            Some(binary) => (binary.path, binary.arguments, binary.env),
            None => (None, None, None),
        };
        let command = match path.or_else(|| worktree.which("anthorum")) {
            Some(command) => command,
            None => downloaded(id)?,
        };
        let mut environment = worktree.shell_env();
        environment.extend(env.unwrap_or_default());
        Ok(zed::Command {
            command,
            args: arguments.unwrap_or_else(|| vec!["lsp".into()]),
            env: environment,
        })
    }
}

zed::register_extension!(Anthorum);
