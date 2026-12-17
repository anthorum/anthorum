import Foundation
import QuickLookUI
import UniformTypeIdentifiers

final class PreviewProvider: QLPreviewProvider, QLPreviewingController {

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let sourceURL = request.fileURL
        let root = VaultLookup.resolveRoot(for: sourceURL)

        guard let markup = try? String(contentsOf: sourceURL, encoding: .utf8) else {
            return errorReply(title: "Could not read file", message: sourceURL.path)
        }

        let files = VaultLookup.readAllFiles(root: root)

        do {
            let pdf = try TypstCompile.pdf(markup: markup, files: files)
            let pdfURL = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString)
                .appendingPathExtension("pdf")
            try pdf.write(to: pdfURL)
            return QLPreviewReply(fileURL: pdfURL)
        } catch let error as TypstCompile.Failure {
            return errorReply(title: "Typst compilation failed", message: error.message)
        }
    }

    // MARK: - Error rendering

    private func errorReply(title: String, message: String) -> QLPreviewReply {
        let escapedTitle = escapeHTML(title)
        let escapedMessage = escapeHTML(message)
        let html = """
            <html><head><meta charset="utf-8"><style>
            body { font: -apple-system-body; margin: 2em; color: #222; }
            h1 { font-size: 1.1em; color: #b00020; }
            pre { white-space: pre-wrap; font: -apple-system-caption1; }
            </style></head><body>
            <h1>\(escapedTitle)</h1>
            <pre>\(escapedMessage)</pre>
            </body></html>
            """
        let data = Data(html.utf8)
        return QLPreviewReply(dataOfContentType: .html, contentSize: CGSize(width: 640, height: 360)) { _ in
            data
        }
    }

    private func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
