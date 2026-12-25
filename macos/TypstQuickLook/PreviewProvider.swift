import Foundation
import PDFKit
import QuickLookUI
import UniformTypeIdentifiers

final class PreviewProvider: QLPreviewProvider, QLPreviewingController {

    func providePreview(for request: QLFilePreviewRequest) async throws -> QLPreviewReply {
        let sourceURL = request.fileURL
        let root = VaultLookup.resolveRoot(for: sourceURL)

        guard let markup = try? String(contentsOf: sourceURL, encoding: .utf8) else {
            return errorReply(title: "Could not read file", message: sourceURL.path)
        }

        do {
            let pdf = try TypstCompile.pdf(markup: markup, root: root)
            // Handed over in memory: a copy of the note never stays on disk.
            let page = PDFDocument(data: pdf)?.page(at: 0)?.bounds(for: .mediaBox).size
            return QLPreviewReply(
                dataOfContentType: .pdf,
                contentSize: page ?? CGSize(width: 595, height: 842)
            ) { _ in pdf }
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
