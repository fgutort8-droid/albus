import Foundation
import Testing
import UIKit
@testable import Albus

/// The Grader marks what is in the text box. While a newly chosen file was being
/// read, and after it couldn't be, that was still the older text, and "Continue"
/// let that one go on to use up a marking. Found in review, December 2026.
@MainActor
@Suite("The work given to the Grader")
struct WorkInputTests {

    private let older = Array(repeating: "older", count: 40).joined(separator: " ")
    private let newer = Array(repeating: "newer", count: 50).joined(separator: " ")

    /// Holds a file back, as a slow download would.
    @MainActor
    private final class Gate {
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private var isOpen = false

        func wait() async {
            guard !isOpen else { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    private func write(_ contents: String, as name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("albus-work-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(name)
        try Data(contents.utf8).write(to: file)
        return file
    }

    private func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    @Test("it takes more than thirty words to go on")
    func enoughWords() {
        let work = WorkInput()
        work.text = Array(repeating: "word", count: 30).joined(separator: " ")
        #expect(!work.canContinue)
        work.text += " more"
        #expect(work.canContinue)
    }

    @Test("a chosen file takes the place of an older text, which can't go on meanwhile")
    func fileIsRead() async throws {
        let file = try write(newer, as: "essay.txt")
        defer { remove(file) }
        let work = WorkInput()
        work.text = older

        let reading = work.readFile(.success([file]))
        #expect(work.isReading)
        #expect(!work.canContinue)

        await reading.value
        #expect(work.text == newer)
        #expect(work.label == "essay.txt")
        #expect(work.canContinue)

        // The same file once more: nothing changes in the box, and it ends too.
        await work.readFile(.success([file])).value
        #expect(work.text == newer)
        #expect(work.canContinue)
    }

    @Test("after a file that can't be read, an older text waits until the student chooses it", arguments: [
        ("essay.rtf", #"{\rtf1\ansi The tide turns at dawn.}"#, WorkExtractor.Failure.unreadable),
        ("empty.txt", "\r\n\0", WorkExtractor.Failure.empty),
    ])
    func fileCannotBeRead(name: String, contents: String, failure: WorkExtractor.Failure) async throws {
        let file = try write(contents, as: name)
        defer { remove(file) }
        let work = WorkInput()
        work.text = older

        await work.readFile(.success([file])).value
        #expect(work.failure == failure)
        #expect(!work.failedPhoto)
        #expect(!work.isReading)
        #expect(work.text == older, "nothing the student wrote is lost")
        #expect(!work.canContinue)

        work.useTheBox()
        #expect(work.failure == nil)
        #expect(work.canContinue)
    }

    @Test("a file the picker can't hand over says so too")
    func fileIsNotHandedOver() async {
        let work = WorkInput()
        work.text = older
        await work.readFile(.failure(CocoaError(.fileReadUnknown))).value
        #expect(work.failure == .unreadable && !work.failedPhoto)
        #expect(!work.canContinue)
    }

    @Test("a photo that can't be loaded says so, and writing in the box settles it",
          arguments: [Data?.none, Data("not a picture".utf8)])
    func photoCannotBeLoaded(data: Data?) async {
        let work = WorkInput()
        work.text = older

        await work.readPhoto { data }.value
        #expect(work.failure == .unreadable && work.failedPhoto)
        #expect(!work.canContinue)

        work.text += " and more"
        #expect(work.failure == nil)
        #expect(work.canContinue)
    }

    @Test("choosing another file takes the last one's failure away at once")
    func anotherFile() async throws {
        let file = try write(newer, as: "essay.txt")
        defer { remove(file) }
        let work = WorkInput()
        work.text = older
        await work.readPhoto { throw URLError(.notConnectedToInternet) }.value
        #expect(work.failure == .unreadable && work.failedPhoto)

        let reading = work.readFile(.success([file]))
        #expect(work.failure == nil)
        #expect(!work.canContinue)
        await reading.value
        #expect(work.canContinue)
    }

    @Test("what is written while a file is being read stays")
    func writingCountsToo() async throws {
        let file = try write(newer, as: "essay.txt")
        defer { remove(file) }
        let work = WorkInput()
        let arrives = Gate()
        let reading = work.read(isPhoto: false) { await arrives.wait(); return ("essay.txt", .file(file)) }

        work.text = older
        #expect(!work.isReading)
        #expect(work.canContinue)
        arrives.open()
        await reading.value
        #expect(work.text == older && work.label == nil)
    }

    @Test("a text that is there already doesn't have to wait for a slow photo")
    func keepingTheText() async throws {
        let file = try write(newer, as: "essay.txt")
        defer { remove(file) }
        let work = WorkInput()
        work.text = older
        let arrives = Gate()
        let reading = work.read(isPhoto: true) { await arrives.wait(); return ("Photo of your work", .file(file)) }
        #expect(!work.canContinue)

        work.useTheBox()
        #expect(work.canContinue)
        arrives.open()
        await reading.value
        #expect(work.text == older && work.label == nil)
    }

    @Test("of two files, the last one chosen counts, whichever is read first", arguments: [true, false])
    func lastChoiceCounts(firstCanBeRead: Bool) async throws {
        let first = try write(firstCanBeRead ? "The first file." : "", as: "first.txt")
        let second = try write(newer, as: "second.txt")
        defer { remove(first); remove(second) }
        let work = WorkInput()
        work.text = older
        let firstArrives = Gate(), secondArrives = Gate()

        // The first one is read while the second is still on its way.
        var one = work.readFile(.success([first]))
        let two = work.read(isPhoto: false) { await secondArrives.wait(); return ("second.txt", .file(second)) }
        await one.value
        #expect(work.text == older && work.failure == nil)
        #expect(!work.canContinue)
        secondArrives.open()
        await two.value
        #expect(work.text == newer && work.label == "second.txt")
        #expect(work.canContinue)

        // And the other way round: the first one is read after the second.
        one = work.read(isPhoto: false) { await firstArrives.wait(); return ("first.txt", .file(first)) }
        await work.readFile(.success([second])).value
        firstArrives.open()
        await one.value
        #expect(work.text == newer && work.label == "second.txt" && work.failure == nil)
        #expect(work.canContinue)
    }

    @Test("the next piece of work starts empty, whatever was still being read", arguments: [true, false])
    func cleared(boxIsEmpty: Bool) async throws {
        let file = try write(newer, as: "essay.txt")
        defer { remove(file) }
        let work = WorkInput()
        work.text = boxIsEmpty ? "" : older
        work.label = "older.txt"
        let arrives = Gate()
        let reading = work.read(isPhoto: false) { await arrives.wait(); return ("essay.txt", .file(file)) }

        work.clear()
        #expect(!work.isReading)
        arrives.open()
        await reading.value
        #expect(work.text.isEmpty && work.label == nil && work.failure == nil)
    }

    /// The buttons and pickers are SwiftUI, so the last two tests read the
    /// screen's own source, like `GraderPhotoRowTests`.
    private static func screen() throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Albus/Screens/GraderScreen.swift"), encoding: .utf8)
    }

    @Test("only a Continue button that follows this rule leads from the work to its rubric")
    func theButtonFollowsTheRule() throws {
        let screen = try Self.screen()
        #expect(screen.contains(#"PrimaryButton(title: "Continue", isEnabled: work.canContinue) { stage = .rubric }"#))
        #expect(screen.components(separatedBy: "stage = .rubric").count - 1 == 1)
        #expect(screen.components(separatedBy: "{ work.useTheBox() }").count - 1 == 2,
                "the text can be kept while a file is being read and after it couldn't be")
    }

    /// A real picture with words on it, which the phone's own reader can read.
    private func picture(of words: String) -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 900, height: 200)).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 900, height: 200))
            words.draw(at: CGPoint(x: 40, y: 60), withAttributes: [
                .font: UIFont.systemFont(ofSize: 64), .foregroundColor: UIColor.black,
            ])
        }
    }

    @Test("of rubric photos, only the one chosen last counts, however late another arrives", arguments: [true, false])
    func lateRubricPhoto(olderCanBeRead: Bool) async {
        let scan = WorkInput()
        let slow = picture(of: "Older rubric"), quick = picture(of: "Newer rubric")
        let arrives = Gate(), asked = Gate()

        let older = scan.words {
            asked.open()
            await arrives.wait()
            return olderCanBeRead ? slow : nil
        }
        await asked.wait()
        let newer = await scan.words { quick }.value
        arrives.open()

        #expect(await older.value == nil)
        #expect(newer == .success("Newer rubric"))
    }

    @Test("a rubric photo says when it can't be read")
    func rubricPhotoFails() async {
        #expect(await WorkInput().words { nil }.value == .failure(.unreadable))
    }

    @Test("a rubric photo is dropped by what happens right after choosing it, before it has loaded")
    func droppedBeforeItStarts() async {
        let scan = WorkInput()
        let photo = picture(of: "Some rubric")
        var loads = 0

        let overtaken = scan.words { loads += 1; return photo }
        let chosenNext = scan.words { loads += 1; return photo }
        #expect(loads == 0, "neither has started to load yet")
        #expect(await overtaken.value == nil)
        #expect(await chosenNext.value == .success("Some rubric"))

        let dropped = scan.words { photo }
        scan.clear() // what opening the editor does
        #expect(await dropped.value == nil)
    }

    @Test("opening the rubric editor drops a photo still being read")
    func theEditorDropsALatePhoto() throws {
        #expect(try Self.screen().contains("if opened != nil { rubricScan.clear() }"))
        #expect(try Self.screen().contains("let scanned = rubricScan.words {"),
                "the choice is taken before anything else can happen")
    }
}
