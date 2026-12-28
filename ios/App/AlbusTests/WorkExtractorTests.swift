import Foundation
import Testing
@testable import Albus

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

    @Test("a rich-text file is read as its words, without the formatting codes")
    func richText() async throws {
        let rtf = #"{\rtf1\ansi\deff0{\fonttbl{\f0 Helvetica;}}\f0\fs24 The tide \b turns\b0  at dawn.\par Second line.}"#
        #expect(try await read(rtf, as: "essay.rtf") == "The tide turns at dawn.\nSecond line.")
        // By what is in it, not by its name.
        #expect(try await read(rtf, as: "essay.txt") == "The tide turns at dawn.\nSecond line.")
        #expect(try await read(rtf + "\r\n\0", as: "essay.txt") == "The tide turns at dawn.\nSecond line.")
        // A brace the student wrote is not the end of the file's own group.
        #expect(try await read(#"{\rtf1\ansi Close it with \} and go on.}"#, as: "essay.txt") == "Close it with } and go on.")
    }

    @Test("a plain-text file is read exactly as written")
    func plainText() async throws {
        let text = "The {tide} turns \\ at dawn.\n\nSecond paragraph, with café and 日本語."
        #expect(try await read(text + "\n", as: "essay.md") == text)
    }

    @Test("text that only starts like a rich-text file is read as written", arguments: [
        #"{\rtfm} is what they told me. Here is my essay."#,
        #"{\rtf is how such a file starts. My essay is about them."#,
        #"{\rtf} and {\rtf1 are both seen. My essay is about the difference."#,
        #"{\rtf1} is the smallest of these files. My essay is about them."#,
        #"{\rtf1\ansi Hello} is one with a single word. My essay is about them."#,
    ])
    func startsLikeRichText(text: String) async throws {
        #expect(try await read(text, as: "essay.md") == text)
    }

    @Test("a rich-text file with no words says so instead of being marked, whatever its name",
          arguments: ["empty.rtf", "empty.txt"])
    func emptyRichText(name: String) async {
        await #expect(throws: WorkExtractor.Failure.empty) {
            _ = try await read(#"{\rtf1\ansi\deff0 }"#, as: name)
        }
    }

    @Test("a rich-text file cut short can't be read, and its codes aren't marked, whatever its name",
          arguments: [#"{\rtf1\ansi\deff0 The tide tu"#, #"{\rtf1"#], ["essay.rtf", "essay.txt"])
    func brokenRichText(contents: String, name: String) async {
        await #expect(throws: WorkExtractor.Failure.unreadable) {
            _ = try await read(contents, as: name)
        }
    }
}
