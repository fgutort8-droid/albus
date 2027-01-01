import Foundation
import SwiftData
import AlbusCore

/// Converts between what is stored and what the scheduler understands.
///
/// This layer exists so `Scheduler` never imports SwiftData. Keeping the
/// scheduler on plain value types is what makes 37 tests possible without
/// standing up a model container, and it means a persistence change cannot
/// quietly alter scheduling behaviour.
enum PlanBridge {

    /// Steps still needing time. Completed work is excluded — it is history.
    ///
    /// **Where the estimator is applied.** The adjusted duration is used for
    /// *placing* the step, and the step's own `estimatedMinutes` is left alone.
    /// That split is deliberate and load-bearing: `CompletionRecord` logs the
    /// ratio of measured time against the **stored** estimate, so if the stored
    /// value were itself adjusted, every completion would feed a ratio computed
    /// against a previously-adjusted number and the correction would compound —
    /// a student 1.5x slower would drift to 2.25x, then 3.4x, until the clamp
    /// caught it. Adjusting only at the boundary keeps the learning signal
    /// measured against a fixed origin.
    ///
    /// Passing no estimator gives exactly the previous behaviour, which is what
    /// keeps the scheduler's own tests meaningful.
    ///
    /// - Parameter openSteps: the unfinished steps, when they have been read
    ///   already (`openSteps(in:)`). Without them each assignment is asked for
    ///   all of its steps, which is a trip to the store per assignment.
    static func scheduleItems(from assignments: [Assignment],
                              openSteps: StepsByAssignment? = nil,
                              estimator: Estimator? = nil,
                              logs: [CompletionLog] = [],
                              now: Date = .now) -> [ScheduleItem] {
        // Every step of one assignment shares a subject and task type, so the
        // estimator's three filter passes over the whole log set would otherwise
        // be repeated once per step. Memoised on the only two inputs that can
        // change the answer.
        var cache: [Cell: Double] = [:]

        func learnedRatio(for assignment: Assignment) -> Double? {
            guard let estimator, !logs.isEmpty else { return nil }

            // Must match what `PlanCoordinator.completionRecord` writes, or
            // the estimate is looked up under a key nothing was logged to.
            let cell = Cell(subjectCode: assignment.course?.displayName,
                            taskType: assignment.taskType)
            if let hit = cache[cell] { return hit }

            let ratio = estimator.ratio(subjectCode: cell.subjectCode, taskType: cell.taskType,
                                        logs: logs, now: now)
            cache[cell] = ratio
            return ratio
        }

        func minutes(_ base: Int, at ratio: Double?) -> Int {
            guard let estimator, let ratio else { return base }
            // Same bounds the plan editor enforces. The estimator can triple a
            // duration, and a step that grows past what any day can hold becomes
            // permanently unplaceable — which is a true statement about the work,
            // but 600 is where the rest of the app stops believing a single step.
            return max(5, min(600, estimator.minutes(base, at: ratio)))
        }

        return assignments
            .filter { $0.statusValue == .active }
            .flatMap { assignment -> [ScheduleItem] in
                let open = steps(of: assignment, in: openSteps)
                guard !open.isEmpty else { return [] }
                // Read once for all the steps: a stored property costs more to
                // read than an ordinary one.
                let id = assignment.id
                let deadline = assignment.deadline
                let priority = assignment.priorityValue.weight
                let ratio = learnedRatio(for: assignment)
                return open.map { subtask in
                    ScheduleItem(
                        id: subtask.id,
                        assignmentID: id,
                        ordinal: subtask.ordinal,
                        minutes: minutes(subtask.estimatedMinutes, at: ratio),
                        deadline: deadline,
                        priority: priority
                    )
                }
            }
    }

    // MARK: - Reading only what can still matter
    //
    // A plan is made of unfinished work, but the store keeps every assignment,
    // step and block there ever was. These read the rows that can still change
    // an answer, so a second year with Albus is as quick as the first week.
    //
    // They only ever narrow: whoever calls them still makes every check it
    // made on the full list, so an extra row costs time and nothing else.
    //
    // **All of them read everything while the context holds changes that are
    // not stored**, which after a failed save it does. A condition on a block's
    // *step* is answered by the file, and the file does not know yet that the
    // step was un-ticked a moment ago: its blocks would be missed, and the plan
    // built as if they were not there.

    typealias StepsByAssignment = [PersistentIdentifier: [Subtask]]

    /// The rows that match, or every row when asking for some of them could
    /// miss one or is refused: a slow plan is better than a wrong one or none.
    @MainActor
    private static func rows<Row: PersistentModel>(in context: ModelContext,
                                                   where wanted: Predicate<Row>) throws -> [Row] {
        if !context.hasChanges, let some = try? context.fetch(FetchDescriptor(predicate: wanted)) {
            return some
        }
        return try context.fetch(FetchDescriptor<Row>())
    }

    /// Every assignment that is neither archived nor finished, by its steps
    /// rather than its status: one with nothing in it yet counts as unfinished.
    @MainActor
    static func unfinishedAssignments(in context: ModelContext) throws -> [Assignment] {
        let archived = AssignmentStatus.archived.rawValue
        return try rows(in: context, where: #Predicate<Assignment> { assignment in
            assignment.status != archived
                && (assignment.subtasks.isEmpty
                    || assignment.subtasks.contains { $0.completedAt == nil })
        })
    }

    /// The unfinished steps, grouped by the assignment they belong to, in one
    /// read. Nil when the context holds unsaved changes: each assignment's own
    /// list is the one that has them.
    @MainActor
    static func openSteps(in context: ModelContext) -> StepsByAssignment? {
        guard !context.hasChanges,
              let steps = try? context.fetch(FetchDescriptor<Subtask>(
                  predicate: #Predicate { $0.completedAt == nil }))
        else { return nil }
        var byAssignment: StepsByAssignment = [:]
        for step in steps {
            guard let assignment = step.assignment else { continue }
            byAssignment[assignment.persistentModelID, default: []].append(step)
        }
        return byAssignment
    }

    private static func steps(of assignment: Assignment,
                              in openSteps: StepsByAssignment?) -> [Subtask] {
        if let openSteps { return openSteps[assignment.persistentModelID] ?? [] }
        return assignment.subtasks.filter { $0.completedAt == nil }
    }

    /// The blocks a new schedule has to know about, or that `apply` clears away:
    ///
    ///   - every block of an unfinished step, however old: one that was worked
    ///     through, or that nobody marked, is why the step is not placed again
    ///   - everything from two days ago on, finished or not: time already used
    ///     today, fixed commitments, and what lies ahead. Two days because the
    ///     scheduler keeps the time zone the app was opened in, and its today
    ///     can have begun up to a day before the one on the phone's clock.
    ///   - missed blocks, and rows with no length, no step or no assignment
    ///
    /// What is left out is older than that and belongs to a finished step.
    /// The schedule keeps those as they are, so not reading one also means
    /// never touching it.
    @MainActor
    static func blocksInPlay(in context: ModelContext, now: Date) throws -> [PlanSessionRecord] {
        let recent = now.addingTimeInterval(-2 * 86_400)
        let missed = SessionState.missed.rawValue
        // In two halves because the compiler needs over a second for the whole,
        // and an older one may give up on it.
        let byItself = #Predicate<PlanSessionRecord> {
            $0.endsAt > recent || $0.state == missed || $0.endsAt <= $0.startsAt
        }
        let byItsStep = #Predicate<PlanSessionRecord> {
            $0.subtask?.completedAt == nil || $0.subtask?.assignment == nil
        }
        return try rows(in: context, where: #Predicate<PlanSessionRecord> {
            byItself.evaluate($0) || byItsStep.evaluate($0)
        })
    }

    /// Blocks that are over and may have been missed.
    @MainActor
    static func blocksPossiblyMissed(in context: ModelContext, now: Date) throws -> [PlanSessionRecord] {
        let missed = SessionState.missed.rawValue
        let completed = SessionState.completed.rawValue
        return try rows(in: context, where: #Predicate<PlanSessionRecord> {
            $0.endsAt <= now && $0.state != missed && $0.state != completed
                && $0.subtask?.completedAt == nil
        })
    }

    /// Blocks starting in a stretch of time.
    @MainActor
    static func blocks(in context: ModelContext, from: Date, until: Date) throws -> [PlanSessionRecord] {
        try rows(in: context, where: #Predicate<PlanSessionRecord> {
            $0.startsAt >= from && $0.startsAt < until
        })
    }

    /// What fits on a lock screen without eating the sentence around it.
    ///
    /// Whitespace is collapsed too: a title pasted out of a document can carry
    /// newlines, and a notification body containing one renders as a blank gap.
    static func short(_ text: String, limit: Int = 42) -> String {
        let flat = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard flat.count > limit else { return flat }
        return flat.prefix(limit - 1).trimmingCharacters(in: .whitespaces) + "\u{2026}"
    }

    /// The two inputs that decide how far a duration is adjusted.
    private struct Cell: Hashable {
        let subjectCode: String?
        let taskType: String
    }

    static func plannedSessions(from records: [PlanSessionRecord]) -> [PlannedSession] {
        records.compactMap { record in
            guard let subtask = record.subtask,
                  let assignment = subtask.assignment,
                  !assignment.isArchived,
                  record.endsAt > record.startsAt,
                  !record.isFixed
            else { return nil }
            return PlannedSession(
                id: record.id,
                itemID: subtask.id,
                assignmentID: assignment.id,
                start: record.startsAt,
                end: record.endsAt,
                state: record.sessionState
            )
        }
    }

    /// Classes and anything else the student did not choose.
    static func commitments(from records: [PlanSessionRecord]) -> [FixedCommitment] {
        records
            .filter { $0.isFixed && $0.endsAt > $0.startsAt }
            .map { FixedCommitment(start: $0.startsAt, end: $0.endsAt) }
    }

    static func completionLogs(from records: [CompletionRecord]) -> [CompletionLog] {
        records.map {
            CompletionLog(
                subjectCode: $0.subjectCode,
                taskType: $0.taskType,
                estimatedMinutes: $0.estimatedMinutes,
                actualMinutes: $0.actualMinutes,
                scheduledHour: $0.hourBucket,
                completed: $0.completed,
                highConfidence: $0.highConfidence,
                at: $0.createdAt
            )
        }
    }

    /// What the notification planner is allowed to know, as value types.
    ///
    /// The SwiftData → value boundary, and the reason the planner can be pure.
    /// It must be crossed on the main actor: `Assignment.subtasks` is a
    /// relationship, and reading one off the main actor is undefined behaviour
    /// in a store this app never gave a background context.
    @MainActor
    static func notificationAssignments(
        from assignments: [Assignment],
        openSteps: StepsByAssignment? = nil,
        unplacedStepIDs: Set<UUID>
    ) -> [NotificationAssignment] {
        assignments
            .filter { $0.statusValue != .archived }
            .map { assignment in
                let open = steps(of: assignment, in: openSteps)
                    .sorted { $0.ordinal < $1.ordinal }
                return NotificationAssignment(
                    id: assignment.id,
                    // Titles are not length-capped anywhere on the way in, and
                    // a lock screen has room for a few words. Truncating here
                    // rather than trusting the display to cope keeps the body
                    // inside the length the corpus was written against.
                    title: Self.short(assignment.title),
                    deadline: assignment.deadline,
                    // An open step settles it without reading the finished ones.
                    isComplete: open.isEmpty && assignment.isComplete,
                    remainingSteps: open.count,
                    remainingMinutes: open.reduce(0) { $0 + $1.estimatedMinutes },
                    nextStepTitle: open.first.map { Self.short($0.title) },
                    hasUnplaceable: open.contains { unplacedStepIDs.contains($0.id) }
                )
            }
            // Of two due at one moment the first is named, and the database
            // returns rows in no order of its own: without one, a reminder
            // could change from one task to the other for no reason.
            .sorted { $0.id.uuidString < $1.id.uuidString }
    }

    /// Scheduled blocks the student has not done yet.
    ///
    /// Completed, missed and skipped states are excluded: a nudge for a block
    /// that has already come and gone is the app not paying attention.
    @MainActor
    static func notificationBlocks(from records: [PlanSessionRecord]) -> [NotificationBlock] {
        records.compactMap { record in
            guard record.sessionState == .scheduled,
                  let subtask = record.subtask,
                  subtask.completedAt == nil,
                  let assignment = subtask.assignment,
                  !assignment.isArchived
            else { return nil }
            return NotificationBlock(
                assignmentID: assignment.id,
                assignmentTitle: Self.short(assignment.title),
                stepTitle: Self.short(subtask.title),
                start: record.startsAt,
                minutes: record.plannedSeconds / 60
            )
        }
        // As for the assignments: of two starting together the first is named.
        .sorted {
            ($0.start, $0.assignmentID.uuidString, $0.stepTitle, $0.minutes)
                < ($1.start, $1.assignmentID.uuidString, $1.stepTitle, $1.minutes)
        }
    }

    /// The blocks that make up the plan, for the screens that show it. An
    /// archived assignment's blocks are a record of work done rather than
    /// planned work: its own screen shows them, and focus totals count them.
    @MainActor
    static func inPlan(_ records: [PlanSessionRecord]) -> [PlanSessionRecord] {
        records.filter { $0.subtask?.assignment?.isArchived != true }
    }

    /// Measured focus over a window, for the momentum line.
    ///
    /// Reads `focusedSeconds` — real time on a real timer — rather than planned
    /// length, so it can never claim credit for work that did not happen.
    @MainActor
    static func focusedMinutes(from records: [PlanSessionRecord],
                               since: Date, until: Date) -> Int {
        records
            .filter { $0.startsAt >= since && $0.startsAt < until }
            .reduce(0) { $0 + ($1.focusedSeconds ?? 0) } / 60
    }

    /// Writes a schedule back to the store.
    ///
    /// Reconciles by session id rather than deleting and re-inserting: the
    /// scheduler preserves identity for work it merely moved, and throwing that
    /// away would turn every re-plan into a full teardown — losing the ability
    /// to animate a move, and touching rows that did not change.
    @MainActor
    static func apply(_ result: ScheduleResult,
                      to context: ModelContext,
                      subtasksByID: [UUID: Subtask],
                      existing: [PlanSessionRecord]) {
        let existingByID = Dictionary(existing.map { ($0.id, $0) },
                                      uniquingKeysWith: { a, _ in a })
        var keptIDs = Set<UUID>()

        for session in result.sessions {
            keptIDs.insert(session.id)

            if let record = existingByID[session.id] {
                // Only write when something actually changed — a no-op write
                // still dirties the object and triggers observers.
                if record.startsAt != session.start { record.startsAt = session.start }
                if record.endsAt != session.end { record.endsAt = session.end }
                if record.sessionState != session.state { record.sessionState = session.state }
            } else if let subtask = subtasksByID[session.itemID] {
                context.insert(PlanSessionRecord(
                    id: session.id,
                    startsAt: session.start,
                    endsAt: session.end,
                    state: session.state,
                    subtask: subtask
                ))
            }
        }

        // Anything scheduled that no longer appears was re-planned away.
        // Fixed commitments and history are never touched, and an archived
        // assignment's blocks are all history.
        for record in existing where !keptIDs.contains(record.id) {
            guard !record.isFixed, !record.sessionState.isImmutable,
                  record.subtask?.assignment?.isArchived != true else { continue }
            context.delete(record)
        }
    }
}
