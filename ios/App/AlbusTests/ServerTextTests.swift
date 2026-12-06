import Foundation
import Testing
@testable import Albus

/// The app's text limits must count the way the server does. They counted
/// what the student sees until 6 December 2026, so a family emoji was 1 to the
/// app and 11 to the server, and a title full of emoji passed the app's limit
/// and was refused by the server.
struct ServerTextTests {

    private let family = "👨‍👩‍👧‍👦"

    @Test("an emoji counts as the server counts it")
    func emojiCountsLikeTheServer() {
        #expect(family.count == 1)
        #expect(family.serverLength == 11)
        #expect("Essay".serverLength == 5)
        #expect("Café".serverLength == 4)
        #expect("Cafe\u{301}".serverLength == 5)
    }

    @Test("text within the limit is left alone")
    func shortTextUnchanged() {
        #expect("Problem set 4".cappedForServer(200) == "Problem set 4")
        #expect("".cappedForServer(200) == "")
        let exact = String(repeating: "a", count: 200)
        #expect(exact.cappedForServer(200) == exact)
    }

    @Test("capped text fits the server and never splits a character")
    func cappedFitsAndKeepsCharactersWhole() {
        let emoji = String(repeating: family, count: 200)
        let capped = emoji.cappedForServer(200)
        #expect(capped.serverLength <= 200)
        #expect(capped == String(repeating: family, count: 18))

        let mixed = String(repeating: "a", count: 195) + family + "b"
        #expect(mixed.cappedForServer(200) == String(repeating: "a", count: 195))

        let accents = String(repeating: "e\u{301}", count: 150)
        #expect(accents.cappedForServer(201) == String(repeating: "e\u{301}", count: 100))
    }

    /// The screens that cap typed text use the server's count. Crude, but it
    /// stops the next cap from going back to `count` and `prefix`.
    @Test("no text cap counts characters the way the student sees them")
    func capsUseServerLength() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Albus")
        for file in ["Screens/AddTaskSheet.swift", "Screens/OnboardingFlow.swift",
                     "Screens/RubricEditorSheet.swift", "Screens/GraderScreen.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            for (number, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            where line.contains("max") && line.contains("Characters") {
                #expect(!line.contains(".count") && !line.contains(".prefix("),
                        "\(file):\(number + 1) caps text by what the student sees")
            }
        }
    }
}
