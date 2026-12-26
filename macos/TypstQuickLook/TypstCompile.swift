import Foundation

/// The Rust bridge shared by the Quick Look preview and thumbnail
/// extensions: compiles a note to PDF in process (libtypst_flutter.a).
enum TypstCompile {
    struct Failure: Error {
        let message: String
    }

    /// Compiles `markup` as a note of the vault at `root`. The Rust side reads
    /// the vault files the note asks for; `VaultLookup.bundledFiles` fills in
    /// packages the vault lacks.
    static func pdf(markup: String, root: URL) throws -> Data {
        let files = VaultLookup.bundledFiles()
        var cPaths: [UnsafeMutablePointer<CChar>] = []
        var cBuffers: [UnsafeMutablePointer<UInt8>] = []
        defer {
            cPaths.forEach { free($0) }
            cBuffers.forEach { $0.deallocate() }
        }

        var entries: [TypstQlFile] = []
        entries.reserveCapacity(files.count)
        for file in files {
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: max(file.bytes.count, 1))
            file.bytes.copyBytes(to: buffer, count: file.bytes.count)
            cBuffers.append(buffer)

            let path = strdup(file.path)!
            cPaths.append(path)
            entries.append(TypstQlFile(path: path, bytes: buffer, bytes_len: file.bytes.count))
        }

        var outPdf: UnsafeMutablePointer<UInt8>?
        var outPdfLen: Int = 0
        var outError: UnsafeMutablePointer<CChar>?

        let status = markup.withCString { markupPtr in
            root.path.withCString { rootPtr in
                entries.withUnsafeBufferPointer { entriesPtr in
                    typst_ql_compile_note(
                        markupPtr,
                        rootPtr,
                        entriesPtr.baseAddress,
                        entriesPtr.count,
                        &outPdf,
                        &outPdfLen,
                        &outError
                    )
                }
            }
        }

        if status == 0, let outPdf {
            let data = Data(bytes: outPdf, count: outPdfLen)
            typst_ql_free_bytes(outPdf, outPdfLen)
            return data
        }

        let message = outError.map { String(cString: $0) } ?? "Unknown Typst compilation error."
        if let outError {
            typst_ql_free_string(outError)
        }
        throw Failure(message: message)
    }
}
