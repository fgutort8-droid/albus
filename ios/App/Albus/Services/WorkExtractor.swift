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
        case .image(let image): return try await recognise([image])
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

        // Plain text, markdown and anything else that is really just
        // characters. Word and Pages files are zip containers and are not
        // handled — the student is told to export or paste rather than being
        // given a page of XML to look at.
        guard let file = try? Data(contentsOf: url) else { throw Failure.unreadable }
        // Some programs end a file with a zero. Like white space there, it is
        // not something that anybody wrote.
        let data = file.prefix(file.lastIndex { $0 > UInt8(ascii: " ") }.map { $0 + 1 } ?? 0)
        let plain = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
        var string = plain
        if data.starts(with: Data(#"{\rtf"#.utf8)) {
            // Rich text is the words wrapped in formatting codes. Read as plain
            // text, the codes would be marked as if the student wrote them.
            let isNamedRichText = url.pathExtension.lowercased() == "rtf"
            let codes = withoutRawPictures(data, always: isNamedRichText)
            let words = try? NSAttributedString(
                data: codes,
                options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
            ).string
            // Ordinary text can start with those five characters too, when it
            // is about such files. Unless it is named .rtf, a file is taken for
            // one of them only if nothing follows its first group, and words
            // come out of it. An empty or broken one gives no words, but starts
            // as they all do: a version number, and then at once a code, a
            // brace or the end. It is refused, and the student is asked to
            // paste the text, rather than being marked for its codes.
            let isRichText = isNamedRichText
                || (!goesOnAfterFirstGroup(codes)
                    && (words?.isEmpty == false
                        || plain?.range(of: #"^\{\\rtf[0-9]+\s*([\\{}]|$)"#, options: .regularExpression) != nil))
            string = isRichText ? words : plain
        }
        guard let string else { throw Failure.unreadable }

        let cleaned = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { throw Failure.empty }
        return cleaned
    }

    /// A rich-text file can hold a picture byte for byte: `\binN`, one space at
    /// most, and then N bytes. The system's reader doesn't know that code. It
    /// takes a brace among those bytes for one of the file's own, and the words
    /// after the picture are lost. So it gets the file with those bytes left out.
    ///
    /// In a file that isn't named .rtf, the code may be an example in somebody's
    /// essay. It is one if there is no zero in any of the bytes: pictures have
    /// zeros among theirs, and text has none.
    private static func withoutRawPictures(_ data: Data, always: Bool) -> Data {
        let code = Data(#"\bin"#.utf8)
        guard data.range(of: code) != nil else { return data }
        return data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Data in
            // Where each code starts, and the bytes it speaks of.
            var pictures: [(code: Int, bytes: Range<Int>)] = []
            var position = 0
            while position < bytes.count {
                guard bytes[position] == UInt8(ascii: "\\") else { position += 1; continue }
                let digits = bytes[position...].starts(with: code)
                    ? bytes[(position + code.count)...].prefix { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
                    : bytes[position..<position]
                guard !digits.isEmpty else {
                    // What follows a backslash goes with it, another one too.
                    position += 2
                    continue
                }
                var picture = bytes[digits.endIndex...]
                if picture.first == UInt8(ascii: " ") { picture = picture.dropFirst() }
                // More than the file holds means that it was cut short.
                picture = picture.prefix(Int(String(decoding: digits, as: UTF8.self)) ?? bytes.count)
                pictures.append((position, picture.startIndex..<picture.endIndex))
                position = picture.endIndex
            }
            guard always || pictures.contains(where: { bytes[$0.bytes].contains(0) }) else { return data }

            var kept = Data(capacity: bytes.count)
            var copied = 0
            for picture in pictures {
                kept.append(contentsOf: bytes[copied..<picture.code])
                kept.append(contentsOf: #"\bin0 "#.utf8)
                copied = picture.bytes.upperBound
            }
            kept.append(contentsOf: bytes[copied...])
            return kept
        }
    }

    /// Whether anything follows the group in braces that `data` starts with. A
    /// rich-text file is that one group from start to end, and one cut short
    /// never closes it.
    private static func goesOnAfterFirstGroup(_ data: Data) -> Bool {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Bool in
            var depth = 0
            var position = 0
            while position < bytes.count {
                switch bytes[position] {
                case UInt8(ascii: "\\"):
                    // A brace after a backslash is one of the words' own.
                    position += 1
                case UInt8(ascii: "{"):
                    depth += 1
                case UInt8(ascii: "}"):
                    depth -= 1
                    if depth == 0 { return position + 1 < bytes.count }
                default:
                    break
                }
                position += 1
            }
            return false
        }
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
        var images: [UIImage] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .mediaBox)
            // 2x: enough for Vision to resolve body text, without producing a
            // bitmap so large that a sixty-page document exhausts memory.
            let scale: CGFloat = 2
            let renderer = UIGraphicsImageRenderer(
                size: CGSize(width: bounds.width * scale, height: bounds.height * scale)
            )
            images.append(renderer.image { context in
                UIColor.white.setFill()
                context.fill(CGRect(origin: .zero, size: context.format.bounds.size))
                context.cgContext.translateBy(x: 0, y: bounds.height * scale)
                context.cgContext.scaleBy(x: scale, y: -scale)
                page.draw(with: .mediaBox, to: context.cgContext)
            })
        }
        return try await recognise(images)
    }

    // MARK: - Vision

    /// Reads printed and handwritten text off images, in page order.
    ///
    /// `.accurate` rather than `.fast`: this runs once per upload and the cost
    /// of a misread word is a mark against a sentence the student never wrote.
    private static func recognise(_ images: [UIImage]) async throws -> String {
        var pages: [String] = []

        for image in images {
            guard let cgImage = image.cgImage else { continue }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])

            let lines = (request.results ?? [])
                .compactMap { $0.topCandidates(1).first?.string }
            if !lines.isEmpty { pages.append(lines.joined(separator: "\n")) }
        }

        let text = pages.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw Failure.empty }
        return text
    }
}
