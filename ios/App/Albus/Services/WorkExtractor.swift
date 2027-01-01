import Foundation
import PDFKit
import UIKit
import Vision

/// Turns a file or a photograph into text Albus can mark.
///
/// **Entirely on device, and that is the point.** The alternative — sending the
/// PDF or the photo to the model and letting it read the page — bills image
/// tokens on every upload, and a phone photograph of an essay is expensive:
/// a single page can cost more than the text it contains. PDFKit and Vision
/// cost nothing per call, work offline, and mean a student's coursework never
/// leaves their phone until it is text.
///
/// It also removes a whole failure mode. A scanned PDF is "a picture of your
/// pages" with no text layer; rather than refusing it, Albus rasterises the
/// pages and reads them the same way it reads a photo.
enum WorkExtractor {

    enum Source {
        case file(URL)
        case image(UIImage)
    }

    enum Failure: LocalizedError, Equatable {
        case unreadable
        case empty
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .unreadable:
                "Paste the text instead, or try a PDF or plain-text file."
            case .empty:
                "It may be blurred or too dark. Try a photo in good light with the page flat, or paste the text."
            case .tooLarge:
                "Try a shorter file, or paste the part you want marked."
            }
        }
    }

    /// Beyond this a PDF is a book, and rasterising it would take longer than a
    /// student will wait. The grading cap cuts in well before this anyway.
    private static let maxPages = 60
    /// 40 MB. Larger than any essay and small enough to hold in memory safely.
    private static let maxBytes = 40 * 1024 * 1024

    static func text(from source: Source) async throws -> String {
        switch source {
        case .file(let url): return try await text(fromFile: url)
        case .image(let image): return try joined([image.cgImage.map(words(in:)) ?? ""])
        }
    }

    // MARK: - Files

    private static func text(fromFile url: URL) async throws -> String {
        // Files chosen through the picker live outside the sandbox until asked
        // for. Without this the read silently returns nothing.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxBytes else { throw Failure.tooLarge }

        if url.pathExtension.lowercased() == "pdf" {
            return try await text(fromPDF: url)
        }

        // Plain text, markdown and anything else that is really just characters.
        // Word and Pages files are zip containers and are not handled — the
        // student is told to export or paste rather than being given a page of
        // XML to look at.
        guard let data = try? Data(contentsOf: url),
              let string = String(data: data, encoding: .utf8)
                        ?? String(data: data, encoding: .isoLatin1)
        else { throw Failure.unreadable }

        // Some programs put a byte-order mark before a text, or a zero or another
        // control code after it. None of them is a word of the student's.
        let padding = CharacterSet(charactersIn: "\0"..."\u{1F}").union(["\u{FEFF}"])
        let cleaned = string.trimmingCharacters(in: .whitespacesAndNewlines.union(padding))
        guard !cleaned.isEmpty else { throw Failure.empty }

        // Rich text is the words wrapped in formatting codes and picture data,
        // and all of it would be marked as if the student wrote it. The system's
        // reader takes the codes away, but footnotes too, without saying so. So
        // the student is asked for the text, a PDF or a plain-text file. Every
        // rich-text file starts with this code, whatever it is called.
        guard !cleaned.hasPrefix(#"{\rtf"#) else { throw Failure.unreadable }
        return cleaned
    }

    private static func text(fromPDF url: URL) async throws -> String {
        guard let document = PDFDocument(url: url) else { throw Failure.unreadable }
        guard document.pageCount <= maxPages else { throw Failure.tooLarge }

        // The cheap path: a PDF exported from a word processor already carries
        // its text, and reading it costs nothing.
        if let embedded = document.string?.trimmingCharacters(in: .whitespacesAndNewlines),
           !embedded.isEmpty {
            return embedded
        }

        // No text layer — a scan or an export-as-image. Rasterise and read.
        return try joined(try pages(of: document, read: words(in:)))
    }

    /// The words of each page that has any, in page order.
    ///
    /// One page is drawn, read and let go of before the next: a page's picture
    /// is tens of megabytes, and holding all of them took 830 MB for ten pages
    /// in colour. The system closes an app that asks for too much.
    static func pages(of document: PDFDocument, read: (CGImage) -> String) throws -> [String] {
        var pages: [String] = []
        for index in 0..<document.pageCount {
            // The student may have chosen something else since. A page takes
            // seconds, and nobody is waiting for it: asked before it is drawn
            // and again before it is read.
            try Task.checkCancellation()
            try autoreleasepool {
                guard let page = document.page(at: index), let drawn = picture(of: page) else { return }
                try Task.checkCancellation()
                let words = read(drawn)
                if !words.isEmpty { pages.append(words) }
            }
        }
        return pages
    }

    /// A page as a picture to read, on white.
    static func picture(of page: PDFPage) -> CGImage? {
        // The box is the page as stored. A scanner app often stores it on its
        // side with a flag to turn it, and drawing follows the flag, so the
        // picture has to be turned too or part of the page falls outside it.
        var size = page.bounds(for: .mediaBox).size
        if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = pixelsPerPoint(for: size)
        let pixels = pixels(for: size)

        // Left alone, the renderer multiplies by the screen's own scale (nine
        // times the pixels on most phones) and stores wide colour.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: pixels, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: pixels))
            context.cgContext.translateBy(x: 0, y: pixels.height)
            context.cgContext.scaleBy(x: scale, y: -scale)
            page.draw(with: .mediaBox, to: context.cgContext)
        }.cgImage
    }

    /// How finely a page is drawn. Four pixels to a point reads 7-point print,
    /// grainy scans and handwriting as well as six did, with less than half the
    /// pixels. December 2026: two lost words on small print.
    ///
    /// Some programs give a scan a page far from its real size, so a small page
    /// is drawn larger, and no page gets more pixels than A3 does.
    static func pixelsPerPoint(for size: CGSize) -> CGFloat {
        let fineEnough = max(4, 2_500 / max(size.width, size.height))
        let mostAllowed = (16_000_000 / (size.width * size.height)).squareRoot()
        // A page thinner than a pixel is drawn one pixel wide, so its length counts.
        return min(fineEnough, mostAllowed, 16_000_000 / max(size.width, size.height))
    }

    /// The size of the picture a page is drawn into. Rounded down, so that the
    /// limit on pixels is one.
    static func pixels(for size: CGSize) -> CGSize {
        let scale = pixelsPerPoint(for: size)
        return CGSize(width: max(1, (size.width * scale).rounded(.down)),
                      height: max(1, (size.height * scale).rounded(.down)))
    }

    // MARK: - Vision

    /// Reads printed and handwritten text off a picture.
    ///
    /// `.accurate` rather than `.fast`: this runs once per upload and the cost
    /// of a misread word is a mark against a sentence the student never wrote.
    private static func words(in picture: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true

        let handler = VNImageRequestHandler(cgImage: picture, options: [:])
        try? handler.perform([request])

        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }

    private static func joined(_ pages: [String]) throws -> String {
        let text = pages.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure.empty }
        return text
    }
}
