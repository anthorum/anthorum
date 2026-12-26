import AppKit
import PDFKit
import QuickLookThumbnailing

/// Finder icons for `.typ` notes: page 1 of the compiled note
/// (docs/app-folders.md → File previews). Reads only the files the note
/// uses, so a big vault doesn't slow Finder down; a note that doesn't compile
/// keeps the plain icon.
final class ThumbnailProvider: QLThumbnailProvider {

    override func provideThumbnail(
        for request: QLFileThumbnailRequest,
        _ handler: @escaping (QLThumbnailReply?, Error?) -> Void
    ) {
        let source = request.fileURL
        let root = VaultLookup.resolveRoot(for: source)
        guard let markup = try? String(contentsOf: source, encoding: .utf8) else {
            handler(nil, nil)
            return
        }
        guard let pdf = try? TypstCompile.pdf(markup: markup, root: root),
            let document = PDFDocument(data: pdf),
            let page = document.page(at: 0)
        else {
            handler(nil, nil)
            return
        }
        let bounds = page.bounds(for: .mediaBox)
        let scale = min(
            request.maximumSize.width / bounds.width,
            request.maximumSize.height / bounds.height)
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        handler(
            QLThumbnailReply(contextSize: size) { context in
                context.setFillColor(NSColor.white.cgColor)
                context.fill(CGRect(origin: .zero, size: size))
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -bounds.minX, y: -bounds.minY)
                page.draw(with: .mediaBox, to: context)
                return true
            }, nil)
    }
}
