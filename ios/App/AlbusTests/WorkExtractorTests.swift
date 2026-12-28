import Foundation
import Testing
@testable import Albus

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
        let rtf = #"{\rtf1\ansi\deff0{\fonttbl{\f0 Helvetica;}}\f0\fs24 The tide \b turns\b0  at dawn.\par Second line.}"#
        #expect(try await read(rtf, as: "essay.rtf") == "The tide turns at dawn.\nSecond line.")
        // By what is in it, not by its name.
        #expect(try await read(rtf, as: "essay.txt") == "The tide turns at dawn.\nSecond line.")
        #expect(try await read(rtf + "\r\n\0", as: "essay.txt") == "The tide turns at dawn.\nSecond line.")
        // A brace the student wrote is not the end of the file's own group.
        #expect(try await read(#"{\rtf1\ansi Close it with \} and go on.}"#, as: "essay.txt") == "Close it with } and go on.")
    }

    @Test("the words after a picture kept byte for byte are read too", arguments: ["essay.rtf", "essay.txt"])
    func rawPicture(name: String) async throws {
        // Bytes that look like the file's own braces, one of them escaped. They
        // come in two pieces, and only the second has a zero.
        let pieces = Data(#"\bin4 }{\}\bin3 "#.utf8) + Data([0xFF, 0x00, 0x7D])
        // The start of a JPEG whose first zero comes after a comment of 300 bytes.
        let comment = Data(String(repeating: "a comment } ", count: 25).utf8)
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xFE, 0x01, 0x2E]) + comment + Data([0xFF, 0xC0, 0x00, 0x0B])
        for picture in [pieces, Data(#"\bin\#(jpeg.count) "#.utf8) + jpeg] {
            // Before it come the code for a printer's paper bin and the words
            // `\bin40`, which hold no picture.
            let start = Data(#"{\rtf1\ansi\binsxn1 Before \\bin40 it.{\pict\jpegblip"#.utf8)
            #expect(try await read(start + picture + Data("} After it.}".utf8), as: name) == #"Before \bin40 it. After it."#)
        }
    }

    @Test("in a file named .rtf, a picture can hold any bytes, also ones that look like text")
    func pictureWithoutZeros() async throws {
        #expect(try await read(#"{\rtf1\ansi Before it.{\pict\jpegblip\bin4 }{\}} After it.}"#, as: "essay.rtf") == "Before it. After it.")
    }

    @Test("a plain-text file is read exactly as written")
    func plainText() async throws {
        let text = "The {tide} turns \\ at dawn.\n\nSecond paragraph, with café and 日本語."
        #expect(try await read(text + "\n", as: "essay.md") == text)
        // Some programs end a file with a zero.
        #expect(try await read(text + "\r\n\0", as: "essay.txt") == text)
    }

    @Test("text that only starts like a rich-text file is read as written", arguments: [
        #"{\rtfm} is what they told me. Here is my essay."#,
        #"{\rtf is how such a file starts. My essay is about them."#,
        #"{\rtf} and {\rtf1 are both seen. My essay is about the difference."#,
        #"{\rtf1} is the smallest of these files. My essay is about them."#,
        #"{\rtf1\ansi Hello} is one with a single word. My essay is about them."#,
        #"{\rtf1\ansi A picture starts with \\bin9} and then its bytes. My essay is about them."#,
        #"{\rtf1\ansi Hi{\pict\bin1 x}} holds a picture of one byte. My essay is about such files."#,
        // More bytes than the example has: to the middle of the essay, or past it.
        #"{\rtf1\ansi Hi{\pict\bin20 }} is where the bytes would be. My essay is about such files."#,
        #"{\rtf1\ansi Hi{\pict\bin5000 }} is where the bytes would be. My essay is about such files."#,
        // A zero that isn't one of those bytes.
        #"{\rtf1\ansi Hi{\pict\bin20 }} is where the bytes would be.\#0 My essay is about such files."#,
    ])
    func startsLikeRichText(text: String) async throws {
        #expect(try await read(text, as: "essay.md") == text)
        #expect(try await read(text + "\0", as: "essay.md") == text)
    }

    @Test("a rich-text file with no words says so instead of being marked, whatever its name",
          arguments: ["empty.rtf", "empty.txt"])
    func emptyRichText(name: String) async {
        await #expect(throws: WorkExtractor.Failure.empty) {
            _ = try await read(#"{\rtf1\ansi\deff0 }"#, as: name)
        }
    }

    @Test("a rich-text file cut short can't be read, and its codes aren't marked, whatever its name",
          arguments: [#"{\rtf1\ansi\deff0 The tide tu"#, #"{\rtf1"#,
                      // Inside a picture that needs more bytes than there are.
                      #"{\rtf1\ansi The tide{\pict\bin9 \#0}}"#, #"{\rtf1\ansi The tide{\pict\bin99999999999999999999 \#0}}"#],
          ["essay.rtf", "essay.txt"])
    func brokenRichText(contents: String, name: String) async {
        await #expect(throws: WorkExtractor.Failure.unreadable) {
            _ = try await read(contents, as: name)
        }
    }
}
