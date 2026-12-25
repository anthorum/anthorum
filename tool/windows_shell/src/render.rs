//! The platform-neutral part: run the engine, decode its PNG.

use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{Duration, Instant};

/// A page as 32-bit BGRA rows, top-down, opaque (composited on white).
pub struct Image {
    pub width: u32,
    pub height: u32,
    pub bgra: Vec<u8>,
}

/// `System\bin\anthorum-engine.exe` for a DLL in `System\shell\<version>`.
pub fn engine_beside(dll: &Path) -> PathBuf {
    let name = if cfg!(windows) { "anthorum-engine.exe" } else { "anthorum-engine" };
    let system = dll.parent().and_then(Path::parent).and_then(Path::parent);
    match system {
        Some(system) => system.join("bin").join(name),
        None => PathBuf::from(name),
    }
}

/// Page 1 of [note], [size] px on its long side. Gives up after [timeout].
pub fn render(engine: &Path, note: &Path, root: Option<&Path>, size: u32, timeout: Duration) -> Result<Image, String> {
    let out = std::env::temp_dir().join(format!(
        "anthorum-thumb-{}-{}.png",
        std::process::id(),
        std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0)
    ));
    let mut command = Command::new(engine);
    command.arg("thumbnail").arg(note).arg(&out).arg("--size").arg(size.to_string());
    if let Some(root) = root {
        command.arg("--root").arg(root);
    }
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
    let mut child = command.spawn().map_err(|e| format!("{}: {e}", engine.display()))?;
    let started = Instant::now();
    let status = loop {
        if let Some(status) = child.try_wait().map_err(|e| e.to_string())? {
            break status;
        }
        if started.elapsed() > timeout {
            let _ = child.kill();
            let _ = child.wait();
            let _ = std::fs::remove_file(&out);
            return Err(format!("It took longer than {} seconds.", timeout.as_secs()));
        }
        std::thread::sleep(Duration::from_millis(15));
    };
    let bytes = std::fs::read(&out);
    let _ = std::fs::remove_file(&out);
    if !status.success() {
        return Err("Open it in Anthorum to see what is wrong.".into());
    }
    decode(&bytes.map_err(|e| e.to_string())?)
}

/// PNG (8-bit gray, RGB or RGBA) to opaque BGRA on white.
pub fn decode(png_bytes: &[u8]) -> Result<Image, String> {
    let mut decoder = png::Decoder::new(std::io::Cursor::new(png_bytes));
    decoder.set_transformations(png::Transformations::EXPAND | png::Transformations::STRIP_16);
    let mut reader = decoder.read_info().map_err(|e| e.to_string())?;
    let mut buf = vec![0; reader.output_buffer_size().ok_or("image too large")?];
    let info = reader.next_frame(&mut buf).map_err(|e| e.to_string())?;
    let (width, height) = (info.width, info.height);
    let channels = info.color_type.samples();
    let mut bgra = Vec::with_capacity(width as usize * height as usize * 4);
    for row in buf[..info.buffer_size()].chunks(info.line_size) {
        for px in row[..width as usize * channels].chunks(channels) {
            let (r, g, b, a) = match channels {
                1 => (px[0], px[0], px[0], 255),
                2 => (px[0], px[0], px[0], px[1]),
                3 => (px[0], px[1], px[2], 255),
                _ => (px[0], px[1], px[2], px[3]),
            };
            let over = |c: u8| ((c as u32 * a as u32 + 255 * (255 - a as u32)) / 255) as u8;
            bgra.extend_from_slice(&[over(b), over(g), over(r), 255]);
        }
    }
    Ok(Image { width, height, bgra })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn engine_path_from_versioned_dll() {
        let dll = Path::new("/A/System/shell/1.0/anthorum_shell.dll");
        let name = if cfg!(windows) { "anthorum-engine.exe" } else { "anthorum-engine" };
        assert_eq!(engine_beside(dll), Path::new("/A/System/bin").join(name));
    }

    #[test]
    fn decodes_rgba_on_white() {
        let mut png_bytes = Vec::new();
        {
            let mut encoder = png::Encoder::new(&mut png_bytes, 2, 1);
            encoder.set_color(png::ColorType::Rgba);
            encoder.set_depth(png::BitDepth::Eight);
            let mut writer = encoder.write_header().unwrap();
            // Opaque red, then fully transparent.
            writer.write_image_data(&[255, 0, 0, 255, 0, 0, 0, 0]).unwrap();
        }
        let image = decode(&png_bytes).unwrap();
        assert_eq!((image.width, image.height), (2, 1));
        assert_eq!(image.bgra, vec![0, 0, 255, 255, 255, 255, 255, 255]);
    }

    /// End to end with a built engine (set ANTHORUM_ENGINE to run it).
    #[test]
    fn renders_with_the_engine() {
        let Ok(engine) = std::env::var("ANTHORUM_ENGINE") else { return };
        let dir = std::env::temp_dir().join(format!("anthorum-shell-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let note = dir.join("a.typ");
        std::fs::write(&note, "#set page(width: 50pt, height: 100pt)\nHi").unwrap();
        let image = render(Path::new(&engine), &note, None, 100, Duration::from_secs(20)).unwrap();
        assert_eq!((image.width, image.height), (50, 100));
        std::fs::remove_dir_all(dir).unwrap();
    }
}
