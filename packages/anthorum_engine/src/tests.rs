use super::*;

fn engine_with(files: &[(&str, &str)]) -> (Engine, tempdir::Dir) {
    let dir = tempdir::Dir::new();
    for (name, text) in files {
        let path = dir.0.join(name);
        std::fs::create_dir_all(path.parent().unwrap()).unwrap();
        std::fs::write(path, text).unwrap();
    }
    let root = std::fs::canonicalize(&dir.0).unwrap();
    // Embedded fonts only: the same output on every machine (LSP.18).
    let fonts = FontOptions {
        paths: Vec::new(),
        system: false,
    };
    // Offline: tests never reach the network (LSP.18).
    let packages = PackageOptions {
        paths: Vec::new(),
        offline: true,
        ..Default::default()
    };
    (Engine::new(EngineWorld::new(root, &fonts, &packages)), dir)
}

mod tempdir {
    pub struct Dir(pub std::path::PathBuf);
    impl Dir {
        pub fn new() -> Self {
            // The clock alone gives two tests at once the same folder.
            static NEXT: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
            let n = NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
            let n = format!(
                "{}_{n}",
                std::time::UNIX_EPOCH.elapsed().unwrap().as_nanos()
            );
            let path =
                std::env::temp_dir().join(format!("anthorum_engine_{n}_{}", std::process::id()));
            std::fs::create_dir_all(&path).unwrap();
            Dir(path)
        }
    }
    impl Drop for Dir {
        fn drop(&mut self) {
            let _ = std::fs::remove_dir_all(&self.0);
        }
    }
}

fn req(engine: &mut Engine, value: Value) -> Value {
    engine.handle(&value).unwrap()
}

#[test]
fn check_reports_errors_with_lsp_ranges() {
    let (mut engine, dir) = engine_with(&[(
        "notes/a.typ",
        "= Title\n#let x = 1\nAé #undefined-thing here\n",
    )]);
    let path = dir.0.join("notes/a.typ");
    let result = req(&mut engine, json!({"op": "check", "path": path}));
    let diagnostics = result["diagnostics"].as_array().unwrap();
    assert_eq!(diagnostics.len(), 1, "{result}");
    let d = &diagnostics[0];
    assert_eq!(d["severity"], "error");
    assert!(
        d["message"].as_str().unwrap().contains("undefined-thing"),
        "{d}"
    );
    // "Aé " is 3 UTF-16 units; the identifier starts after the '#'.
    assert_eq!(d["range"]["start"], json!({"line": 2, "character": 4}));
    assert!(d["path"].as_str().unwrap().ends_with("notes/a.typ"));
}

#[test]
fn editor_buffer_wins_over_disk_and_imports_resolve() {
    let (mut engine, dir) = engine_with(&[
        ("lib.typ", "#let greet(name) = [Hi #name]\n"),
        ("a.typ", "#import \"/lib.typ\": greet\n#greet(\"x\")\n"),
    ]);
    let path = dir.0.join("a.typ");
    assert_eq!(
        req(&mut engine, json!({"op": "check", "path": path}))["diagnostics"],
        json!([])
    );
    req(
        &mut engine,
        json!({"op": "open", "path": path, "text": "#import \"/lib.typ\": greet\n#greet(\"x\", 2)\n"}),
    );
    let broken = req(&mut engine, json!({"op": "check", "path": path}));
    assert_eq!(
        broken["diagnostics"].as_array().unwrap().len(),
        1,
        "{broken}"
    );
    req(&mut engine, json!({"op": "close", "path": path}));
    assert_eq!(
        req(&mut engine, json!({"op": "check", "path": path}))["diagnostics"],
        json!([])
    );
}

#[test]
fn completes_hovers_and_finds_definitions() {
    let (mut engine, dir) = engine_with(&[
        (
            "lib.typ",
            "/// Says hello.\n#let greet(name) = [Hi #name]\n",
        ),
        (
            "a.typ",
            "#import \"/lib.typ\": greet\n#greet(\"x\")\n#tex\n",
        ),
    ]);
    let path = dir.0.join("a.typ");
    let completion = req(
        &mut engine,
        json!({"op": "complete", "path": path, "line": 2, "character": 4}),
    );
    let labels: Vec<&str> = completion["items"]
        .as_array()
        .unwrap()
        .iter()
        .map(|i| i["label"].as_str().unwrap())
        .collect();
    assert!(labels.contains(&"text"), "{labels:?}");
    assert_eq!(completion["from"], json!({"line": 2, "character": 1}));

    let hover = req(
        &mut engine,
        json!({"op": "hover", "path": path, "line": 1, "character": 3}),
    );
    assert!(
        hover["text"].as_str().unwrap().contains("Says hello"),
        "{hover}"
    );

    let definition = req(
        &mut engine,
        json!({"op": "definition", "path": path, "line": 1, "character": 3}),
    );
    assert!(
        definition["path"].as_str().unwrap().ends_with("lib.typ"),
        "{definition}"
    );
    assert_eq!(definition["range"]["start"]["line"], 1);
}

#[test]
fn exports_pdf() {
    let (mut engine, dir) = engine_with(&[("a.typ", "Hello\n")]);
    let out = dir.0.join("a.pdf");
    let result = req(
        &mut engine,
        json!({"op": "export", "path": dir.0.join("a.typ"), "out": out}),
    );
    assert_eq!(result["diagnostics"], json!([]));
    assert!(std::fs::read(&out).unwrap().starts_with(b"%PDF"));
}

#[test]
fn snippets_number_typst_placeholders() {
    assert_eq!(
        snippet("text(${fill})[${body}]"),
        "text(${1:fill})[${2:body}]"
    );
    assert_eq!(snippet("$x$"), "\\$x\\$");
}

#[test]
fn renders_pages_and_jumps_from_a_click_to_the_source() {
    let (mut engine, dir) = engine_with(&[(
        "a.typ",
        "#set page(width: 200pt, height: 100pt, margin: 10pt)\nHello world\n",
    )]);
    let path = dir.0.join("a.typ");
    let rendered = req(&mut engine, json!({"op": "render", "path": path}));
    let pages = rendered["pages"].as_array().unwrap();
    assert_eq!(pages.len(), 1);
    assert!(pages[0]["svg"].as_str().unwrap().starts_with("<svg"));
    assert_eq!(pages[0]["width"], 200.0);

    // The first glyph of "Hello" sits just inside the 10pt margin.
    let jump = req(
        &mut engine,
        json!({"op": "jump", "path": path, "page": 1, "x": 12.0, "y": 16.0}),
    );
    assert_eq!(jump["line"], 1, "{jump}");
    assert!(jump["path"].as_str().unwrap().ends_with("a.typ"));

    let located = req(
        &mut engine,
        json!({"op": "locate", "path": path, "line": 1, "character": 2}),
    );
    let first = &located["positions"][0];
    assert_eq!(first["page"], 1, "{located}");
    assert!(first["y"].as_f64().unwrap() < 30.0);
}

#[test]
fn packages_come_from_the_vault_offline() {
    // The app's vendoring layout: _system/packages/<name>/<version>, any namespace.
    let (mut engine, dir) = engine_with(&[
        (
            "_system/packages/greeter/0.2.0/typst.toml",
            "[package]\nname = \"greeter\"\nversion = \"0.2.0\"\nentrypoint = \"lib.typ\"\n",
        ),
        (
            "_system/packages/greeter/0.2.0/lib.typ",
            "#let greet(name) = [Hi #name]\n",
        ),
        (
            "a.typ",
            "#import \"@preview/greeter:0.2.0\": greet\n#greet(\"x\")\n",
        ),
        (
            "b.typ",
            "#import \"@local/greeter:0.2.0\": greet\n#greet(\"y\")\n",
        ),
    ]);
    for name in ["a.typ", "b.typ"] {
        let result = req(
            &mut engine,
            json!({"op": "check", "path": dir.0.join(name)}),
        );
        assert_eq!(result["diagnostics"], json!([]), "{name}: {result}");
    }
}

#[test]
fn offline_names_a_missing_package_without_downloading() {
    let (mut engine, dir) = engine_with(&[(
        "a.typ",
        "#import \"@preview/tylog-surely-missing:9.9.9\": nothing\n",
    )]);
    let result = req(
        &mut engine,
        json!({"op": "check", "path": dir.0.join("a.typ")}),
    );
    let diagnostics = result["diagnostics"].as_array().unwrap();
    assert_eq!(diagnostics.len(), 1, "{result}");
    let message = diagnostics[0]["message"].as_str().unwrap();
    assert!(message.contains("--offline"), "{message}");
}

#[test]
fn package_path_folders_are_searched() {
    let packages = tempdir::Dir::new();
    let lib = packages.0.join("local/shapes/1.0.0");
    std::fs::create_dir_all(&lib).unwrap();
    std::fs::write(
        lib.join("typst.toml"),
        "[package]\nname = \"shapes\"\nversion = \"1.0.0\"\nentrypoint = \"lib.typ\"\n",
    )
    .unwrap();
    std::fs::write(lib.join("lib.typ"), "#let square = [#sym.square]\n").unwrap();
    let dir = tempdir::Dir::new();
    std::fs::write(
        dir.0.join("a.typ"),
        "#import \"@local/shapes:1.0.0\": square\n#square\n",
    )
    .unwrap();
    let root = std::fs::canonicalize(&dir.0).unwrap();
    let fonts = FontOptions {
        paths: Vec::new(),
        system: false,
    };
    let options = PackageOptions {
        paths: vec![packages.0.clone()],
        offline: true,
        ..Default::default()
    };
    let mut engine = Engine::new(EngineWorld::new(root, &fonts, &options));
    let result = req(
        &mut engine,
        json!({"op": "check", "path": dir.0.join("a.typ")}),
    );
    assert_eq!(result["diagnostics"], json!([]), "{result}");
}

#[test]
fn thumbnail_renders_page_one_from_the_vault_root() {
    let dir = tempdir::Dir::new();
    std::fs::create_dir_all(dir.0.join(".anthorum")).unwrap();
    std::fs::create_dir_all(dir.0.join("notes")).unwrap();
    std::fs::write(dir.0.join("part.typ"), "From the vault root.").unwrap();
    let note = dir.0.join("notes").join("a.typ");
    std::fs::write(
        &note,
        "#set page(width: 100pt, height: 200pt)\n= Hi\n#include \"/part.typ\"",
    )
    .unwrap();
    assert_eq!(
        thumbnail::vault_root(&std::fs::canonicalize(&note).unwrap()),
        std::fs::canonicalize(&dir.0).unwrap()
    );
    let out = dir.0.join("a.png");
    let fonts = FontOptions {
        paths: Vec::new(),
        system: false,
    };
    thumbnail::thumbnail(&note, &out, 64, None, &fonts).unwrap();
    let png = std::fs::read(&out).unwrap();
    assert_eq!(&png[1..4], b"PNG");
    // 64 px on the long side: 32 x 64.
    assert_eq!(u32::from_be_bytes(png[16..20].try_into().unwrap()), 32);
    assert_eq!(u32::from_be_bytes(png[20..24].try_into().unwrap()), 64);

    std::fs::write(&note, "#bad(").unwrap();
    assert!(thumbnail::thumbnail(&note, &out, 64, None, &fonts).is_err());
}

#[test]
fn export_after_an_error_keeps_the_old_pdf_and_says_not_written() {
    let (mut engine, dir) = engine_with(&[("a.typ", "= Hello\n")]);
    let path = dir.0.join("a.typ");
    let out = dir.0.join("a.pdf");
    req(&mut engine, json!({"op": "check", "path": path}));
    std::fs::write(&out, "the last export").unwrap();
    req(
        &mut engine,
        json!({"op": "open", "path": path, "text": "= Hello\n#nope\n"}),
    );
    let result = req(
        &mut engine,
        json!({"op": "export", "path": path, "out": out}),
    );
    assert_eq!(result["diagnostics"].as_array().unwrap().len(), 1);
    assert!(result["written"].is_null(), "{result}");
    assert_eq!(std::fs::read_to_string(&out).unwrap(), "the last export");
}

#[test]
fn a_failed_export_leaves_the_old_pdf_whole() {
    let (_, dir) = engine_with(&[("a.pdf", "the last export")]);
    let out = dir.0.join("a.pdf");
    let failed = write_whole(&out, |file| {
        file.write_all(b"%PDF-half")?;
        Err(std::io::Error::other("disk full"))
    });
    assert!(failed.is_err());
    assert_eq!(std::fs::read_to_string(&out).unwrap(), "the last export");
    write_whole(&out, |file| file.write_all(b"new")).unwrap();
    assert_eq!(std::fs::read_to_string(&out).unwrap(), "new");
    // No half-written file stays beside it.
    assert_eq!(std::fs::read_dir(&dir.0).unwrap().count(), 1);
}

#[cfg(unix)]
#[test]
fn export_through_a_link_keeps_the_link() {
    let (_, dir) = engine_with(&[("real/a.pdf", "old")]);
    let link = dir.0.join("a.pdf");
    std::os::unix::fs::symlink(dir.0.join("real/a.pdf"), &link).unwrap();
    write_whole(&link, |file| file.write_all(b"new")).unwrap();
    assert!(link.is_symlink());
    assert_eq!(
        std::fs::read_to_string(dir.0.join("real/a.pdf")).unwrap(),
        "new"
    );
}

#[cfg(unix)]
#[test]
fn file_list_does_not_follow_linked_folders() {
    use typst_ide::IdeWorld;
    let (_, outside) = engine_with(&[("far/away.typ", "x")]);
    let (engine, dir) = engine_with(&[("notes/a.typ", "x")]);
    std::os::unix::fs::symlink(&outside.0, dir.0.join("linked")).unwrap();
    std::os::unix::fs::symlink(&dir.0, dir.0.join("notes/loop")).unwrap();
    let mut files: Vec<String> = engine
        .world
        .files()
        .iter()
        .map(|id| id.vpath().get_without_slash().to_string())
        .collect();
    files.sort();
    assert_eq!(files, ["notes/a.typ"]);
}

#[test]
fn a_vault_with_the_old_marker_folder_is_a_vault() {
    let (_, dir) = engine_with(&[(".tylog/x.json", "{}"), ("notes/a.typ", "x")]);
    assert_eq!(thumbnail::vault_root(&dir.0.join("notes/a.typ")), dir.0);
}

#[test]
fn a_home_folder_is_no_vault() {
    for dir in ["/", "/Users", "/Users/sam", "/home", "/home/sam"] {
        assert!(
            thumbnail::is_home_or_above(std::path::Path::new(dir)),
            "{dir}"
        );
    }
    for dir in ["/Users/sam/Notes", "/data", "/home/sam/a/b", "notes", ""] {
        assert!(
            !thumbnail::is_home_or_above(std::path::Path::new(dir)),
            "{dir}"
        );
    }
}

#[cfg(unix)]
#[test]
fn a_thumbnail_reads_only_what_a_note_may() {
    let (_, outside) = engine_with(&[("secret.txt", "secret")]);
    let (_, dir) = engine_with(&[
        ("_system/x", ""),
        (".hidden/key.txt", "key"),
        ("a.txt", "fine"),
    ]);
    let link =
        |to: std::path::PathBuf, name| std::os::unix::fs::symlink(to, dir.0.join(name)).unwrap();
    link(outside.0.join("secret.txt"), "out.txt");
    link(dir.0.join(".hidden/key.txt"), "key.txt");
    link("/dev/zero".into(), "zero.txt");
    link(dir.0.join("a.txt"), "inside.txt");
    let thumbnail = |path: &str| {
        let note = dir.0.join("note.typ");
        std::fs::write(&note, format!("#read(\"{path}\")")).unwrap();
        thumbnail::thumbnail(&note, &dir.0.join("out.png"), 64, None, &Default::default())
    };
    for path in ["a.txt", "inside.txt"] {
        thumbnail(path).unwrap();
    }
    for path in ["out.txt", "key.txt", ".hidden/key.txt", "zero.txt"] {
        assert!(thumbnail(path).is_err(), "{path}");
    }
}
