import Foundation

enum VaultLookup {
    /// The vault root containing `fileURL`: the nearest folder at or above
    /// it that has `.anthorum`, `.tylog` or `_system` (the same rule as
    /// `anthorum-engine thumbnail`). Falls back to the file's own folder
    /// (single-file preview: sibling `#include`/`#image` references outside
    /// it won't resolve). The registry `vaults.json` is not read: it moved
    /// into the Anthorum folder's `System`, which an extension can't locate.
    static func resolveRoot(for fileURL: URL) -> URL {
        let start = fileURL.resolvingSymlinksInPath().deletingLastPathComponent()
        var dir = start
        while dir.path != "/" && !dir.path.isEmpty {
            for marker in [".anthorum", ".tylog", "_system"] {
                var isDirectory: ObjCBool = false
                if FileManager.default.fileExists(
                    atPath: dir.appendingPathComponent(marker).path, isDirectory: &isDirectory),
                    isDirectory.boolValue
                {
                    return dir
                }
            }
            dir = dir.deletingLastPathComponent()
        }
        return start
    }

    /// Reads every file under `root` into `[relativePath: bytes]`, mirroring
    /// `lib/report.dart`'s `exportReportPdfStorage`: skip `_index/`,
    /// `.anthorum/` and `.tmp` files, brute-force include everything else
    /// (vendored `@preview/...` packages under `_system/packages/` come along
    /// for free — no separate package resolution needed).
    ///
    /// `include` narrows it by relative path (the thumbnail reads only
    /// `_system/` and the note's own folder, so Finder stays quick).
    static func readAllFiles(
        root: URL, include: (String) -> Bool = { _ in true }
    ) -> [(path: String, bytes: Data)] {
        let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        var files: [(path: String, bytes: Data)] = []
        let rootPath = root.path

        if let enumerator {
            for case let url as URL in enumerator {
                guard
                    let isDirectory = try? url.resourceValues(forKeys: [.isDirectoryKey])
                        .isDirectory,
                    !isDirectory
                else { continue }
    
                var relative = url.path
                if relative.hasPrefix(rootPath + "/") {
                    relative = String(relative.dropFirst(rootPath.count + 1))
                }
                // "_system/index/" is AnthorumVaultPaths.indexDonors: per-device index
                // caches, megabytes each, never a compile input.
                if relative.hasPrefix("_index/") || relative.hasPrefix("_system/index/")
                    || relative.hasPrefix(".anthorum/") || relative.hasPrefix(".tylog/") || relative.hasSuffix(".tmp")
                {
                    continue
                }
                guard include(relative), let bytes = try? Data(contentsOf: url) else { continue }
                files.append((path: relative, bytes: bytes))
            }
        }

        if let assets = Bundle.main.resourceURL?.appendingPathComponent("typst"),
            let helper = try? String(contentsOf: assets.appendingPathComponent("vault/tylog.typ"), encoding: .utf8),
            let version = helper.components(separatedBy: "\n")
                .first(where: { $0.hasPrefix("// tylog-package: ") })?
                .replacingOccurrences(of: "// tylog-package: ", with: "")
        {
            var existing = Set(files.map { $0.path })
            for (directory, prefix) in [
                ("vault", "_system"),
                ("tylog", "_system/packages/tylog/\(version)"),
                ("packages", "_system/packages"),
            ] {
                let base = assets.appendingPathComponent(directory)
                guard let bundled = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
                for case let url as URL in bundled {
                    guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == false else { continue }
                    let path = prefix + "/" + String(url.path.dropFirst(base.path.count + 1))
                    guard !existing.contains(path), let bytes = try? Data(contentsOf: url) else { continue }
                    files.append((path: path, bytes: bytes))
                    existing.insert(path)
                }
            }
        }
        return files
    }
}
