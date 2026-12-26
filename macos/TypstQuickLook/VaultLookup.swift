import Foundation

enum VaultLookup {
    /// The vault root containing `fileURL`: the nearest folder at or above
    /// it that has `.anthorum`, `.tylog` (its old name) or `_system`, the same
    /// rule as `vault_root` in packages/anthorum_engine/src/thumbnail.rs.
    /// Falls back to the file's own folder (single-file preview: sibling
    /// `#include`/`#image` references outside it won't resolve). The registry `vaults.json` is not read: it moved
    /// into the Anthorum folder's `System`, which an extension can't locate.
    static func resolveRoot(for fileURL: URL) -> URL {
        let start = fileURL.resolvingSymlinksInPath().deletingLastPathComponent()
        var dir = start
        // A home folder is no vault, also when a tool keeps a `.tylog` in it
        // (`is_home_or_above` in thumbnail.rs).
        let homes = ["/Users", "/home"]
        while dir.path != "/" && !dir.path.isEmpty && !homes.contains(dir.path)
            && !homes.contains(dir.deletingLastPathComponent().path)
        {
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

    /// The app's own copies of the note helper and the packages, by the path
    /// they have in a vault: a vault that lacks one still gets a preview.
    static func bundledFiles() -> [(path: String, bytes: Data)] {
        var files: [(path: String, bytes: Data)] = []
        if let assets = Bundle.main.resourceURL?.appendingPathComponent("typst"),
            let helper = try? String(contentsOf: assets.appendingPathComponent("vault/tylog.typ"), encoding: .utf8),
            let version = helper.components(separatedBy: "\n")
                .first(where: { $0.hasPrefix("// tylog-package: ") })?
                .replacingOccurrences(of: "// tylog-package: ", with: "")
        {
            var existing = Set<String>()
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
