import Foundation
import SwiftData
import UIKit

/// Marking that outlives the screen that asked for it.
///
/// A marking takes half a minute or more. It used to run inside the grader
/// screen, so a student either watched a spinner or lost track of it: the
/// result was saved when it arrived, but nothing said so. The job lives here
/// instead. The student can leave, and when it is done they hear about it: a
/// banner in the app, or a notification when Albus is in the background. One
/// tap opens the result.
///
/// It also covers the answer that never comes back. The server saves every
/// grading it produces, so when the connection drops or times out after the
/// work was sent, this looks for the saved grading rather than reporting a
/// failure for work that was marked. The work is sent a second time only
/// once the server cannot still be marking the first: sooner, it could start
/// a second, paid marking beside it.
@Observable
@MainActor
final class MarkingCoordinator {

    struct Job: Equatable {
        let title: String?
        let wordCount: Int
        let isBlind: Bool
        let startedAt: Date
    }

    enum Outcome: Equatable {
        /// Stored, as the local `Grading.id`.
        case marked(UUID)
        case failed(GradingService.Failure)
        /// The account was deleted while the work was being marked. Nothing
        /// is stored or announced.
        case discarded
    }

    /// The marking under way, if any.
    private(set) var current: Job?
    /// How the last marking ended.
    private(set) var lastOutcome: Outcome?
    /// A finished marking the student has not opened yet. Drives the banner.
    private(set) var ready: UUID?
    /// A grader screen has the marking on screen, so its result needs no
    /// banner: the screen shows it.
    var isWatched = false

    private let service: GradingService
    private let announcer: any MarkingAnnouncer
    /// How long after sending the work to keep looking for a grading whose
    /// answer was lost. Longer than the server can spend marking (its
    /// functions stop after 150 s), so a grading still being written is found.
    private let recoveryWindow: TimeInterval
    private let pollInterval: Duration
    /// Writes a result to the phone. A seam for the test of a failed write.
    private let save: @MainActor (ModelContext) throws -> Void
    /// The device clock and the server's need not agree; a saved grading is
    /// looked for from a little before the work was sent.
    private let clockSkew: TimeInterval = 120

    init(service: GradingService = GradingService(),
         announcer: any MarkingAnnouncer = SystemMarkingAnnouncer(),
         recoveryWindow: TimeInterval = 160,
         pollInterval: Duration = .seconds(5),
         save: @escaping @MainActor (ModelContext) throws -> Void = { try $0.save() }) {
        self.service = service
        self.announcer = announcer
        self.recoveryWindow = recoveryWindow
        self.pollInterval = pollInterval
        self.save = save
    }

    /// Marks the work, stores the result, and says so if nobody is watching.
    ///
    /// - Parameters:
    ///   - rubric: what to mark against. Sent by its `id`, the one it is saved
    ///     under on the server. Its `remoteID` is never set; sending that meant
    ///     the picked rubric never reached the marking.
    ///   - criteria: which of the rubric's criteria to mark, by position;
    ///     nil marks all of them.
    ///   - mayStore: false once the account that asked has gone, so a late
    ///     answer is not written into the store of whoever comes next.
    ///   - ensureRubric: makes sure the server holds the rubric, or says why
    ///     not (`RubricWriter.ensureOnServer`).
    func mark(work: String, rubric: Rubric?, criteria: [Int]? = nil, assignment: Assignment?,
              title: String?, isBlind: Bool,
              context: ModelContext,
              mayStore: @escaping @MainActor () -> Bool,
              mayUseAI: @escaping @MainActor () -> Bool = { true },
              ensureRubric: @MainActor (Rubric) async -> String? = {
                  await RubricWriter.ensureOnServer($0)
              }) async -> Outcome {
        let job = Job(title: title,
                      wordCount: work.split(whereSeparator: \.isWhitespace).count,
                      isBlind: isBlind, startedAt: .now)
        current = job
        lastOutcome = nil
        // Read now, while the assignment certainly exists. The student can
        // leave and delete it while the work is marked; the result is then
        // kept in their history, linked to nothing.
        let assignmentID = assignment?.id
        let assignmentRemoteID = assignment?.remoteID
        // Room to finish if the student switches apps: iOS allows about
        // thirty seconds more. Past that the app is suspended, the answer is
        // lost, and the recovery below finds it once they are back.
        let background = BackgroundTime()
        background.begin()
        defer {
            background.end()
            current = nil
        }

        // Marking reads the rubric from the server by its id, so the server
        // must hold it first. One written a moment ago may still be on its
        // way, and one written offline or past the plan's limit never landed.
        // Saving again is harmless, nothing has been spent yet, and the job is
        // already `current`, so a Grader reopened meanwhile watches this
        // marking instead of starting another.
        let rubricID = rubric?.id
        // Asked at the send itself, and again before any retry below: the
        // student can turn the AI off in Settings while a marking waits.
        guard mayUseAI() else {
            let outcome = Outcome.failed(Self.aiOff)
            lastOutcome = outcome
            return outcome
        }
        if let rubric, let why = await ensureRubric(rubric) {
            let outcome = Outcome.failed(.rejected(why))
            lastOutcome = outcome
            return outcome
        }
        // The server starts marking when the work is sent, not when the job
        // began: a slow rubric save above must not eat into the window
        // `recover` waits before it may ask again, or the second request
        // could start a second paid marking while the first still runs.
        let sentAt = Date.now

        let outcome: Outcome
        do {
            let marked = try await service.grade(work: work, rubricID: rubricID,
                                                 assignmentID: assignmentRemoteID,
                                                 title: title, criteria: criteria)
            outcome = store(marked, inputChars: work.count, fallbackTitle: title,
                            assignmentID: assignmentID, context: context, mayStore: mayStore)
        } catch GradingService.Failure.answerLost {
            outcome = await recover(job, sentAt: sentAt, inputChars: work.count,
                                    workLength: GradingService.serverLength(of: work),
                                    assignmentID: assignmentID, assignmentRemoteID: assignmentRemoteID,
                                    context: context, mayStore: mayStore,
                                    askAgain: { [service] in
                                        guard mayUseAI() else { throw Self.aiOff }
                                        return try await service.grade(work: work, rubricID: rubricID,
                                                                assignmentID: assignmentRemoteID,
                                                                title: title, criteria: criteria)
                                    })
        } catch let failure as GradingService.Failure {
            outcome = .failed(failure)
        } catch {
            outcome = .failed(.unavailable)
        }

        lastOutcome = outcome
        switch outcome {
        case .marked:
            Analytics.shared.record(.markingFinished(succeeded: true, withRubric: rubric != nil))
        case .failed:
            Analytics.shared.record(.markingFinished(succeeded: false, withRubric: rubric != nil))
        case .discarded:
            break
        }
        if case .marked(let id) = outcome {
            announce(id, title: title)
        }
        return outcome
    }

    /// Why a marking was not sent: the student has not allowed the AI.
    static let aiOff = GradingService.Failure.rejected(
        "AI is off, so Albus can't mark this. You can turn it on in Settings.")

    /// The banner has been acted on, or the result opened another way.
    func markSeen() {
        ready = nil
    }

    // MARK: - Private

    private func store(_ marked: GradingService.Result, inputChars: Int, fallbackTitle: String?,
                       assignmentID: UUID?, context: ModelContext,
                       mayStore: @MainActor () -> Bool) -> Outcome {
        guard mayStore() else { return .discarded }
        let assignment = assignmentID.flatMap { existingAssignment($0, in: context) }
        let grading = Grading(
            remoteID: marked.id,
            model: marked.model,
            inputChars: inputChars,
            overallMarks: marked.overallMarks,
            totalMarks: marked.totalMarks,
            gradeLabel: marked.gradeLabel,
            gradeNote: marked.gradeNote,
            // The server's title wins: it resolves the assignment's real name
            // when there is one, and echoing back what we sent would label a
            // grading with a filename the student has forgotten.
            workTitle: marked.title ?? fallbackTitle,
            criteria: marked.criteria.map {
                GradedCriterion(code: $0.code, name: $0.name, marks: $0.marks,
                                outOf: $0.outOf, comment: $0.comment,
                                quote: $0.quote, whereFound: $0.whereFound)
            },
            feedback: marked.feedback,
            improvements: marked.improvements.map {
                GradedImprovement(change: $0.change, why: $0.why)
            },
            basis: marked.basis,
            assignment: assignment
        )
        context.insert(grading)
        do {
            try save(context)
        } catch {
            // Not on the phone, so nothing to announce: a notification would
            // open onto nothing once the app has closed. The server keeps the
            // result, and marking the same work again returns it for free.
            context.delete(grading)
            return .failed(.notSaved)
        }
        return .marked(grading.id)
    }

    /// Looks for the grading the server saved for a job whose answer was lost,
    /// until the server can no longer be working on it.
    ///
    /// - Parameters:
    ///   - sentAt: when the work went to the server, which the window is
    ///     counted from.
    ///   - askAgain: the same request, sent again. Only once the window has
    ///     passed, and only if nothing new was found in it.
    private func recover(_ job: Job, sentAt: Date, inputChars: Int, workLength: Int,
                         assignmentID: UUID?, assignmentRemoteID: UUID?,
                         context: ModelContext,
                         mayStore: @MainActor () -> Bool,
                         askAgain: () async throws -> GradingService.Result) async -> Outcome {
        let giveUpAt = sentAt.addingTimeInterval(recoveryWindow)
        let since = sentAt.addingTimeInterval(-clockSkew)
        var offline = false
        // Always at least one look: a student back from minutes in another
        // app arrives after the window, and their marking is most likely saved.
        while true {
            do {
                if let saved = try await service.recover(since: since,
                                                         assignmentID: assignmentRemoteID,
                                                         workLength: workLength),
                   storedGrading(remoteID: saved.id, context: context) == nil {
                    return store(saved, inputChars: inputChars, fallbackTitle: job.title,
                                 assignmentID: assignmentID, context: context, mayStore: mayStore)
                }
                offline = false
            } catch let error as URLError where error.code == .notConnectedToInternet {
                offline = true
            } catch {
                offline = false
            }
            if Date.now >= giveUpAt { break }
            try? await Task.sleep(for: pollInterval)
        }
        guard !offline else { return .failed(.offline) }
        // Nothing new was saved in the window. The server keeps one result per
        // piece of work and hands it back, free, for the same request, so a
        // marking it answered from an earlier result left no new row to find.
        // Asked again now, past the longest the server can spend marking, it
        // returns that saved result; had the first marking failed, it was
        // handed back, and this is the retry the student would make.
        do {
            let answer = try await askAgain()
            if let local = storedGrading(remoteID: answer.id, context: context) {
                return mayStore() ? .marked(local) : .discarded
            }
            return store(answer, inputChars: inputChars, fallbackTitle: job.title,
                         assignmentID: assignmentID, context: context, mayStore: mayStore)
        } catch let failure as GradingService.Failure where failure != .answerLost {
            return .failed(failure)
        } catch {
            return .failed(.unavailable)
        }
    }

    /// The assignment, if it is still on the phone.
    private func existingAssignment(_ id: UUID, in context: ModelContext) -> Assignment? {
        var descriptor = FetchDescriptor<Assignment>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    /// The grading the server holds, if it is already on this phone: an
    /// earlier one, or the one a repeated request was answered with.
    private func storedGrading(remoteID: UUID, context: ModelContext) -> UUID? {
        var descriptor = FetchDescriptor<Grading>(predicate: #Predicate { $0.remoteID == remoteID })
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor).first)?.id
    }

    private func announce(_ id: UUID, title: String?) {
        // A student who switched apps hears about it even if the grader was
        // open when they left.
        if !announcer.isAppActive {
            announcer.notifyMarkingReady(gradingID: id, title: title)
        }
        if !isWatched {
            ready = id
        }
    }
}

/// How a finished marking reaches a student who is not looking at it.
@MainActor
protocol MarkingAnnouncer {
    /// True while Albus is on screen.
    var isAppActive: Bool { get }
    /// A notification, for a marking that finished while Albus was in the
    /// background.
    func notifyMarkingReady(gradingID: UUID, title: String?)
}

struct SystemMarkingAnnouncer: MarkingAnnouncer {
    var isAppActive: Bool { UIApplication.shared.applicationState == .active }

    func notifyMarkingReady(gradingID: UUID, title: String?) {
        NotificationScheduler().markingReady(gradingID: gradingID, title: title)
    }
}

/// The extra time iOS allows an app to finish something after the student
/// switches away.
@MainActor
private final class BackgroundTime {
    private var id: UIBackgroundTaskIdentifier = .invalid

    func begin() {
        id = UIApplication.shared.beginBackgroundTask(withName: "Albus marking") { [weak self] in
            // Out of time: iOS suspends the app now. The marking is not lost;
            // the dropped connection sends the coordinator looking for it.
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
