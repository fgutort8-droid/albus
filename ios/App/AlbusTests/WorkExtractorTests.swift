import Foundation
import PDFKit
import Testing
import UIKit
@testable import Albus

/// All of a small rich-text file.
private let richText = #"{\rtf1\ansi\deff0{\fonttbl{\f0 Helvetica;}}\f0\fs24 The tide \b turns\b0  at dawn.\par Second line.}"#

@Suite("Reading a file to mark")
struct WorkExtractorTests {

    private func read(_ contents: String, as name: String) async throws -> String {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("albus-extract-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(name)
        try Data(contents.utf8).write(to: file)
        return try await WorkExtractor.text(from: .file(file))
    }

    @Test("a text is read exactly as written, without what a program put around it", arguments: [
        // The flag of Scotland at the end looks like one character. It is made of
        // seven, and all but the first are invisible.
        "The {tide} turns \\ at dawn.\n\nCafé, 日本語, \u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}",
        #"Notes on rich text: {\rtf1\ansi Hello} is a small file. My essay is about them."#,
    ], ["essay.txt", "essay.md", "essay.rtf"])
    func asWritten(text: String, name: String) async throws {
        #expect(try await read(text + "\n", as: name) == text)
        #expect(try await read("\u{FEFF}" + text + "\r\n\u{1A}\0", as: name) == text)
    }

    @Test("a rich-text file isn't read, whatever it is called: its codes would be marked too", arguments: [
        richText, "\u{FEFF}\r\n" + richText + "\r\n\0",
    ], ["essay.rtf", "essay.txt"])
    func isRichText(contents: String, name: String) async {
        await #expect(throws: WorkExtractor.Failure.unreadable) {
            _ = try await read(contents, as: name)
        }
    }

    @Test("a file with no words says so instead of being marked", arguments: ["", "\u{FEFF}\r\n\0\0"])
    func empty(contents: String) async {
        await #expect(throws: WorkExtractor.Failure.empty) {
            _ = try await read(contents, as: "empty.txt")
        }
    }
}

/// A scan is a PDF of pictures. All its pages were drawn before the first was
/// read, at nine times the pixels meant: 830 MB for ten in colour. Found in
/// December 2026.
@Suite("Reading a scanned PDF")
struct ScannedPDFTests {

    private static let a4 = CGSize(width: 595, height: 842)

    /// Notes when each page is asked for.
    private final class Watched: PDFDocument {
        var events: [String] = []
        var damaged: Int?
        /// The page being fetched and drawn when the student changes their mind.
        var givenUpAt: Int?

        override func page(at index: Int) -> PDFPage? {
            events.append("page \(index)")
            if index == givenUpAt { withUnsafeCurrentTask { $0?.cancel() } }
            return index == damaged ? nil : super.page(at: index)
        }
    }

    /// One page for each grey, that grey all over.
    private func scan(_ greys: [CGFloat], size: CGSize = a4) throws -> Watched {
        let box = CGRect(origin: .zero, size: size)
        let data = UIGraphicsPDFRenderer(bounds: box).pdfData { context in
            for grey in greys {
                context.beginPage()
                UIColor(white: grey, alpha: 1).setFill()
                context.fill(box)
            }
        }
        return try #require(Watched(data: data))
    }

    /// How light a picture is at a place given from 0 to 1, from the top left.
    private func light(_ picture: CGImage, x: CGFloat = 0.5, y: CGFloat = 0.5) throws -> Int {
        let size = CGSize(width: picture.width, height: picture.height)
        // The context keeps the pixel itself, for as long as it is being drawn on.
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                             space: CGColorSpaceCreateDeviceGray(),
                                             bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.interpolationQuality = .none
        context.draw(picture, in: CGRect(x: -x * size.width, y: (y - 1) * size.height,
                                         width: size.width, height: size.height))
        return Int(try #require(context.data).load(as: UInt8.self))
    }

    @Test("each page is read before the next is drawn, in order, and a blank one leaves no gap")
    func oneAtATime() throws {
        let document = try scan([0.2, 1, 0.6, 0.4])
        var failed: (any Error)?
        let words = try WorkExtractor.pages(of: document) { picture in
            document.events.append("read")
            do {
                let grey = Int((Double(try light(picture)) / 25.5).rounded())
                return grey == 10 ? "" : "grey \(grey)"
            } catch {
                failed = error
                return ""
            }
        }
        #expect(failed == nil)
        #expect(words == ["grey 2", "grey 6", "grey 4"])
        #expect(document.events == ["page 0", "read", "page 1", "read", "page 2", "read", "page 3", "read"])
    }

    @Test("a damaged page doesn't take the others with it")
    func damagedPage() throws {
        let document = try scan([0.2, 0.4, 0.6])
        document.damaged = 1
        var read = 0
        let words = try WorkExtractor.pages(of: document) { _ in
            read += 1
            return "page"
        }
        #expect(words == ["page", "page"])
        #expect(read == 2)
    }

    @Test("a student who chooses something else doesn't leave the rest of the scan being read")
    func givenUp() async throws {
        let data = try #require(try scan([0.2, 0.4, 0.6]).dataRepresentation())
        let task = Task.detached { () -> [String] in
            guard let document = Watched(data: data) else { return [] }
            do {
                _ = try WorkExtractor.pages(of: document) { _ in
                    document.events.append("read")
                    withUnsafeCurrentTask { $0?.cancel() }
                    return "page"
                }
                return []
            } catch {
                return error is CancellationError ? document.events : []
            }
        }
        #expect(await task.value == ["page 0", "read"], "nor is the next page drawn")
    }

    @Test("the page being drawn when they do is not read either, even the last")
    func givenUpWhileDrawing() async throws {
        let data = try #require(try scan([0.2, 0.4]).dataRepresentation())
        let task = Task.detached { () -> Int in
            guard let document = Watched(data: data) else { return -1 }
            document.givenUpAt = 1
            var read = 0
            do {
                _ = try WorkExtractor.pages(of: document) { _ in
                    read += 1
                    return "page"
                }
                return -1
            } catch {
                return error is CancellationError ? read : -1
            }
        }
        #expect(await task.value == 1)
    }

    @Test("a page has the pixels its size asks for, whatever the screen of the phone", arguments: [
        // A4, the same on its side, and A3.
        (CGSize(width: 595, height: 842), CGSize(width: 2_380, height: 3_368)),
        (CGSize(width: 842, height: 595), CGSize(width: 3_368, height: 2_380)),
        (CGSize(width: 842, height: 1_191), CGSize(width: 3_363, height: 4_757)),
        // A whole page scanned onto a stamp, and a photo at one point a pixel.
        (CGSize(width: 119, height: 168), CGSize(width: 1_771, height: 2_500)),
        (CGSize(width: 3_024, height: 4_032), CGSize(width: 3_464, height: 4_619)),
    ])
    func pixels(size: CGSize, expected: CGSize) throws {
        let page = try #require(try scan([0.5], size: size).page(at: 0))
        let picture = try #require(WorkExtractor.picture(of: page))
        #expect(abs(CGFloat(picture.width) - expected.width) <= 1)
        #expect(abs(CGFloat(picture.height) - expected.height) <= 1)
        #expect(picture.width * picture.height <= 16_000_000)
        // Four bytes a pixel. Wide colour would take eight.
        #expect(picture.bitsPerPixel == 32)
    }

    @Test("however long or thin a page claims to be, its picture stays within the limit", arguments: [
        CGSize(width: 0.1, height: 10_000_000), CGSize(width: 10_000_000, height: 0.1),
        CGSize(width: 0.001, height: 14_400), CGSize(width: 14_400, height: 14_400), CGSize(width: 1, height: 1),
    ])
    func withinTheLimit(size: CGSize) {
        let scale = WorkExtractor.pixelsPerPoint(for: size)
        #expect(max(1, (size.width * scale).rounded(.down)) * max(1, (size.height * scale).rounded(.down)) <= 16_000_000)
    }

    @Test("a page stored on its side is turned and drawn whole", arguments: [0, 90, 180, 270])
    func turned(by degrees: Int) throws {
        let document = try scan([0.2], size: CGSize(width: 400, height: 800))
        let page = try #require(document.page(at: 0))
        page.rotation = degrees
        let picture = try #require(WorkExtractor.picture(of: page))
        #expect((picture.width > picture.height) == (degrees % 180 != 0))
        // The page is dark all over: white in a corner is a part that is missing.
        for (x, y) in [(0.02, 0.02), (0.98, 0.02), (0.02, 0.98), (0.98, 0.98)] {
            #expect(try light(picture, x: x, y: y) < 100, "white at \(x), \(y)")
        }
    }

    @Test("a scan with no words says so")
    func noWords() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("albus-scan-\(UUID()).pdf")
        try #require(try scan([1, 1]).dataRepresentation()).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        await #expect(throws: WorkExtractor.Failure.empty) {
            _ = try await WorkExtractor.text(from: .file(file))
        }
    }
}
