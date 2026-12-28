import Foundation
import Testing
@testable import Albus

/// All of a small rich-text file.
private let smallFile = #"{\rtf1\ansi\deff0{\fonttbl{\f0 Helvetica;}}\f0\fs24 The tide \b turns\b0  at dawn.\par Second line.}"#

@Suite("Reading a file to mark")
struct WorkExtractorTests {

    private func read(_ contents: String, as name: String) async throws -> String {
        try await read(Data(contents.utf8), as: name)
    }

    private func read(_ contents: Data, as name: String) async throws -> String {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("albus-extract-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent(name)
        try contents.write(to: file)
        return try await WorkExtractor.text(from: .file(file))
    }

    @Test("a rich-text file is read as its words, without the formatting codes")
    func richText() async throws {
        #expect(try await read(smallFile, as: "essay.rtf") == "The tide turns at dawn.\nSecond line.")
        // Some programs put a byte-order mark and a line break before it, or a
        // zero after it.
        #expect(try await read("\u{FEFF}\n" + smallFile + "\r\n\0", as: "ESSAY.RTF") == "The tide turns at dawn.\nSecond line.")
        // A brace the student wrote is not the end of the file's own group.
        #expect(try await read(#"{\rtf1\ansi Close it with \} and go on.}"#, as: "essay.rtf") == "Close it with } and go on.")
    }

    @Test("the words after a picture kept byte for byte are read too", arguments: [
        // Bytes that look like the file's own braces, one of them escaped: once
        // nothing but those, and once ones that can't be text.
        [0x7D, 0x7B, 0x5C, 0x7D], [0x7D, 0x7B, 0x5C, 0x7B, 0xFF, 0x00, 0x7D],
    ] as [[UInt8]])
    func rawPicture(bytes: [UInt8]) async throws {
        // Before the pictures come the code for a printer's paper bin and the
        // words `\bin40`, which hold none.
        let start = Data(#"{\rtf1\ansi\binsxn1 Before \\bin40 them."#.utf8)
        let picture = Data(#"{\pict\jpegblip\bin\#(bytes.count) "#.utf8) + bytes + Data("}".utf8)
        let file = start + picture + Data(" Between them.".utf8) + picture + Data(" After them.}".utf8)
        #expect(try await read(file, as: "essay.rtf") == #"Before \bin40 them. Between them. After them."#)
    }

    @Test("any other file is read exactly as written, also if it looks like rich text inside", arguments: [
        // The flag of Scotland at the end looks like one character. It is made of
        // seven, and all but the first are invisible.
        "The {tide} turns \\ at dawn.\n\nCafé, 日本語, \u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}",
        #"{\rtf1\ansi Hello} is a rich-text file with a single word. My essay is about them."#,
        #"{\rtf1\ansi Hi{\pict\bin20 }} is where the bytes of a picture would be. My essay is about them."#,
        smallFile,
    ], ["essay.txt", "essay.md"])
    func asWritten(text: String, name: String) async throws {
        #expect(try await read(text + "\n", as: name) == text)
        // What some programs put around a text isn't one of its words.
        #expect(try await read("\u{FEFF}" + text + "\r\n\u{1A}\0", as: name) == text)
    }

    @Test("plain text in a file named .rtf is read as written too", arguments: [
        "The {tide} turns at dawn.",
        #"Notes on rich text: {\rtf1\ansi Hello} is a small file. My essay is about them."#,
    ])
    func plainTextNamedRichText(text: String) async throws {
        #expect(try await read(text + "\n", as: "essay.rtf") == text)
    }

    @Test("a file with no words says so instead of being marked", arguments: [
        ("empty.rtf", #"{\rtf1\ansi\deff0 }"#), ("empty.txt", ""), ("empty.txt", "\u{FEFF}\r\n\0\0"),
    ])
    func empty(name: String, contents: String) async {
        await #expect(throws: WorkExtractor.Failure.empty) {
            _ = try await read(contents, as: name)
        }
    }

    @Test("a broken rich-text file can't be read, and its codes aren't marked", arguments: [
        #"{\rtf1\ansi\deff0 The tide tu"#, #"{\rtf1"#,
        // Inside a picture that needs more bytes than there are.
        #"{\rtf1\ansi The tide{\pict\bin9 \#0}}"#, #"{\rtf1\ansi The tide{\pict\bin99999999999999999999 \#0}}"#,
    ])
    func brokenRichText(contents: String) async {
        await #expect(throws: WorkExtractor.Failure.unreadable) {
            _ = try await read(contents, as: "essay.rtf")
        }
    }
}
