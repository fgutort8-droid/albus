import Foundation
import Observation
import UIKit

/// The work a student gives the Grader: the text in the box, and the file or
/// photo it is read from.
///
/// A marking is worth money, so the text that goes on to be marked has to be the
/// one the student means. The last thing they did says which one that is:
/// choosing a file or photo, or writing in the box. While a file or photo is
/// being read, and after one couldn't be, the box still holds an older text, so
/// `canContinue` waits.
@MainActor
@Observable
final class WorkInput {

    /// What is in the box. Writing or pasting there is a choice for that text.
    var text = "" {
        didSet { if text != oldValue { useTheBox() } }
    }

    /// Where the text is from: a file's name, a photo, or the task it is for.
    var label: String?

    /// Why the file or photo chosen last couldn't be read, until the student has
    /// settled what to use instead.
    private(set) var failure: WorkExtractor.Failure?

    /// Whether that was a photo or a file, so the card reopens the picker it came
    /// from: a blank text file and a scanned PDF fail the same way a blurred photo
    /// does.
    private(set) var failedPhoto = false

    private var reading: Task<Void, Never>?

    /// True from the moment a file or photo is chosen: a photo may have to come
    /// from iCloud before it can be read.
    var isReading: Bool { reading != nil }

    var wordCount: Int { text.split(whereSeparator: \.isWhitespace).count }

    var canContinue: Bool { wordCount > 30 && !isReading && failure == nil }

    /// Reads what the file picker handed over, or shows that it couldn't.
    @discardableResult
    func readFile(_ chosen: Result<[URL], any Error>) -> Task<Void, Never> {
        read(isPhoto: false) {
            guard let url = try chosen.get().first else { throw WorkExtractor.Failure.unreadable }
            return (url.lastPathComponent, .file(url))
        }
    }

    /// Reads the photo that `load` brings, or shows that it couldn't.
    @discardableResult
    func readPhoto(_ load: @escaping @MainActor () async throws -> Data?,
                   then done: @escaping @MainActor () -> Void = {}) -> Task<Void, Never> {
        read(isPhoto: true, {
            guard let data = try await load(), let image = UIImage(data: data) else {
                throw WorkExtractor.Failure.unreadable
            }
            return ("Photo of your work", .image(image))
        }, then: done)
    }

    /// Puts the words of a file or photo in the box, unless the student has done
    /// something else since: that counts then, and this changes nothing any more.
    @discardableResult
    func read(isPhoto: Bool,
              _ chosen: @escaping @MainActor () async throws -> (label: String, source: WorkExtractor.Source),
              then done: @escaping @MainActor () -> Void = {})
        -> Task<Void, Never> {
        useTheBox()
        let task = Task {
            do {
                let (name, source) = try await chosen()
                let words = try await WorkExtractor.text(from: source)
                guard !Task.isCancelled else { return }
                reading = nil
                text = words
                label = name
            } catch {
                guard !Task.isCancelled else { return }
                reading = nil
                failure = (error as? WorkExtractor.Failure) ?? .unreadable
                failedPhoto = isPhoto
            }
            // In the same step as the check above, so nothing can come between.
            done()
        }
        reading = task
        return task
    }

    /// Reads a photo that is not the work: a rubric's. `use` gets its words, or
    /// why it couldn't be read. It is never called once another photo was chosen
    /// or `clear` was called: this one no longer counts, however far it had got.
    ///
    /// The choice is taken before this returns, so whatever happens next is
    /// after it, also before the photo has started to load.
    @discardableResult
    func words(ofPhoto load: @escaping @MainActor () async throws -> Data?,
               use: @escaping @MainActor (Result<String, WorkExtractor.Failure>) -> Void)
        -> Task<Void, Never> {
        clear()
        return readPhoto(load) { [self] in
            use(failure.map { .failure($0) } ?? .success(text))
        }
    }

    /// The student stays with what is in the box, whatever file or photo came
    /// before.
    func useTheBox() {
        reading?.cancel()
        reading = nil
        failure = nil
    }

    /// Empties everything for the next piece of work.
    func clear() {
        useTheBox()
        text = ""
        label = nil
    }
}
