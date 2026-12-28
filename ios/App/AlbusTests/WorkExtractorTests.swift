import Foundation
import Testing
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
