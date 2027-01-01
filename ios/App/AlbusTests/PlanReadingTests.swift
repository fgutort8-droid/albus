import AlbusCore
import Foundation
import SwiftData
import Testing
@testable import Albus

/// A re-plan reads only the work that can still change it. These pin that it
/// leaves finished work alone, and that leaving it out never changes the plan.
@MainActor
@Suite("Reading only what the plan needs")
struct PlanReadingTests {

    /// Ten in the morning, so there is a "earlier today" and a "later today".
    private let now = Scheduler.defaultCalendar.startOfDay(for: Date(timeIntervalSince1970: 1_770_000_000))
        .addingTimeInterval(10 * 3_600)
    private let day: TimeInterval = 86_400

    private func store() throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: AlbusSchema.schema,
            configurations: ModelConfiguration(schema: AlbusSchema.schema, isStoredInMemoryOnly: true)))
    }

    private func task(_ context: ModelContext, _ title: String = "Essay",
                      status: AssignmentStatus = .active, dueIn days: Double = 7) -> Assignment {
        let assignment = Assignment(title: title, taskType: "essay",
                                    deadline: now.addingTimeInterval(days * day),
                                    estimatedMinutes: 120, status: status)
        context.insert(assignment)
        return assignment
    }

    private func step(_ context: ModelContext, _ title: String, of assignment: Assignment?,
                      ordinal: Int = 0, minutes: Int = 60, finished: Bool = false) -> Subtask {
        let step = Subtask(title: title, ordinal: ordinal, estimatedMinutes: minutes, assignment: assignment)
        if finished { step.completedAt = now.addingTimeInterval(-3_600) }
        context.insert(step)
        return step
    }

    @discardableResult
    private func block(_ context: ModelContext, _ step: Subtask?, startingIn hours: Double,
                       minutes: Double = 60, state: SessionState = .scheduled,
                       fixed: Bool = false) -> PlanSessionRecord {
        let start = now.addingTimeInterval(hours * 3_600)
        let record = PlanSessionRecord(startsAt: start, endsAt: start.addingTimeInterval(minutes * 60),
                                       state: state, isFixed: fixed, subtask: step)
        context.insert(record)
        return record
    }

    private func read(_ context: ModelContext) throws -> Set<UUID> {
        Set(try PlanBridge.blocksInPlay(in: context, now: now).map(\.id))
    }

    // MARK: - What is read

    @Test("old blocks of finished steps are not read, and everything else is")
    func onlyBlocksInPlay() throws {
        let context = try store()
        let essay = task(context)
        let done = step(context, "Done", of: essay, finished: true)
        let open = step(context, "Open", of: essay, ordinal: 1)
        let finishedTask = task(context, "Old essay", status: .completed)
        let old = step(context, "Old", of: finishedTask, finished: true)
        let loose = step(context, "Loose", of: nil, finished: true)

        let leftOut = [
            block(context, done, startingIn: -50, state: .completed),
            block(context, done, startingIn: -72),
            block(context, old, startingIn: -240, state: .completed),
            block(context, old, startingIn: -240, state: .skipped),
            block(context, old, startingIn: -240, minutes: 30, fixed: true),
        ]
        let wanted = [
            block(context, open, startingIn: -48, state: .completed),
            block(context, open, startingIn: -48),
            block(context, open, startingIn: 24),
            block(context, done, startingIn: -2, state: .completed),
            // Yesterday here, and today to a scheduler made further east.
            block(context, done, startingIn: -13, state: .completed),
            block(context, done, startingIn: 24),
            block(context, old, startingIn: -240, state: .missed),
            block(context, old, startingIn: -240, minutes: 0),
            block(context, nil, startingIn: -240),
            block(context, loose, startingIn: -240),
            block(context, nil, startingIn: 24, fixed: true),
        ]
        try context.save()

        let found = try read(context)
        #expect(found.isDisjoint(with: leftOut.map(\.id)), "finished work was read again")
        #expect(found == Set(wanted.map(\.id)))
    }

    @Test("finished and archived assignments are not read; an empty one is")
    func onlyUnfinishedAssignments() throws {
        let context = try store()
        let open = task(context, "Open")
        let openStep = step(context, "Open step", of: open)
        _ = step(context, "Done step", of: open, ordinal: 1, finished: true)
        _ = step(context, "Done", of: task(context, "Done", status: .completed), finished: true)
        _ = step(context, "Kept", of: task(context, "Archived", status: .archived))
        _ = task(context, "Empty")
        try context.save()

        #expect(Set(try PlanBridge.unfinishedAssignments(in: context).map(\.title)) == ["Open", "Empty"])
        let steps = try #require(PlanBridge.openSteps(in: context))
        #expect(steps[open.persistentModelID]?.map(\.id) == [openStep.id])
    }

    @Test("changes that are not stored yet are still seen")
    func unsavedChangesAreSeen() throws {
        let context = try store()
        let essay = task(context, status: .completed)
        let done = step(context, "Done", of: essay, finished: true)
        let old = block(context, done, startingIn: -72)
        try context.save()
        #expect(try read(context).isEmpty)

        // Un-ticked, and not stored: the file still says the step is finished.
        done.completedAt = nil
        essay.statusValue = .active
        #expect(try read(context) == [old.id])
        #expect(try PlanBridge.unfinishedAssignments(in: context).map(\.id) == [essay.id])
        #expect(PlanBridge.openSteps(in: context) == nil, "each assignment's own list has the change")
        #expect(try PlanBridge.blocksPossiblyMissed(in: context, now: now).map(\.id) == [old.id])
    }

    // MARK: - What the plan does with it

    @Test("a re-plan leaves the old blocks of finished steps exactly as they were")
    func historyIsNeverTouched() throws {
        let context = try store()
        let essay = task(context)
        let done = step(context, "Done", of: essay, finished: true)
        _ = step(context, "Open", of: essay, ordinal: 1)
        let ran = block(context, done, startingIn: -96, state: .completed)
        let unmarked = block(context, done, startingIn: -72)
        try context.save()

        PlanCoordinator().reschedule(context: context, now: now)

        let all = try context.fetch(FetchDescriptor<PlanSessionRecord>())
        #expect(all.count == 3, "both old blocks, and one for the open step")
        #expect(ran.sessionState == .completed && ran.startsAt == now.addingTimeInterval(-96 * 3_600))
        #expect(unmarked.sessionState == .scheduled && unmarked.startsAt == now.addingTimeInterval(-72 * 3_600))
    }

    @Test("time a finished step already used today still counts against today")
    func todayStaysUsed() throws {
        let context = try store()
        let essay = task(context)
        let done = step(context, "Done", of: essay, finished: true)
        let open = step(context, "Open", of: essay, ordinal: 1)
        block(context, done, startingIn: -2, state: .completed)
        try context.save()

        let hours = Availability(windowStartHour: 6, windowEndHour: 23, dailyCapacityMinutes: 90)
        PlanCoordinator().reschedule(context: context, availability: hours, now: now)

        let placed = try #require(open.sessions.first)
        #expect(!Scheduler.defaultCalendar.isDate(placed.startsAt, inSameDayAs: now),
                "an hour of today's ninety minutes was used, so an hour more does not fit")
    }

    @Test("un-ticking a step plans the same week whether or not the save worked",
          arguments: [true, false])
    func untickedWithOrWithoutASave(saves: Bool) throws {
        struct Failure: Error {}
        let context = try store()
        let essay = task(context, status: .completed)
        let first = step(context, "First", of: essay, finished: true)
        // Nobody marked this block, so the step is not placed a second time.
        let old = block(context, first, startingIn: -72)
        try context.save()

        let coordinator = PlanCoordinator(persist: { if saves { try $0.save() } else { throw Failure() } })
        coordinator.setCompleted(first, false, context: context, now: now)

        #expect(coordinator.lastRunSucceeded)
        #expect(essay.statusValue == .active)
        #expect(coordinator.unsaved == (saves ? nil : .failed))
        #expect(try context.fetch(FetchDescriptor<PlanSessionRecord>()).map(\.id) == [old.id])
    }

    @Test("reopening a finished assignment puts its new step in the week")
    func reopened() throws {
        let context = try store()
        let essay = task(context, status: .completed)
        _ = step(context, "Done", of: essay, finished: true)
        try context.save()

        PlanCoordinator().addStep(to: essay, title: "One more", minutes: 45, context: context, now: now)

        let added = try #require(essay.subtasks.first { $0.title == "One more" })
        #expect(essay.statusValue == .active)
        #expect(added.sessions.count == 1)
    }

    @Test("the plan and the reminders are the same as from the whole history")
    func sameAsReadingEverything() throws {
        var random = Seeded(state: 11)
        for _ in 0..<40 {
            let context = try store()
            fill(context, &random)
            try context.save()

            let everyTask = try context.fetch(FetchDescriptor<Assignment>())
            let everyBlock = try context.fetch(FetchDescriptor<PlanSessionRecord>())
            let tasks = try PlanBridge.unfinishedAssignments(in: context)
            let steps = PlanBridge.openSteps(in: context)
            let blocks = try PlanBridge.blocksInPlay(in: context, now: now)

            func plan(_ items: [ScheduleItem], _ records: [PlanSessionRecord]) -> ScheduleResult {
                Scheduler().schedule(items: items, existing: PlanBridge.plannedSessions(from: records),
                                     commitments: PlanBridge.commitments(from: records), now: now)
            }
            let whole = plan(PlanBridge.scheduleItems(from: everyTask), everyBlock)
            let narrow = plan(PlanBridge.scheduleItems(from: tasks, openSteps: steps), blocks)

            // Old blocks of finished steps are in the whole answer, unchanged.
            // New blocks get a new id each time, so they are matched by step.
            let read = Set(blocks.map(\.id)), stored = Set(everyBlock.map(\.id))
            func ahead(_ result: ScheduleResult) -> Set<String> {
                Set(result.sessions.filter { read.contains($0.id) || !stored.contains($0.id) }
                    .map { "\($0.itemID) \($0.start) \($0.end) \($0.state)" })
            }
            #expect(ahead(whole) == ahead(narrow))
            #expect(whole.unplaceable == narrow.unplaceable)
            #expect(whole.workload == narrow.workload)
            #expect(whole.movedCount == narrow.movedCount)

            let unplaced = Set(whole.unplaceable.map(\.id))
            let said = PlanBridge.notificationAssignments(from: everyTask, unplacedStepIDs: unplaced)
                .filter { !$0.isComplete }
            let saidNow = PlanBridge.notificationAssignments(from: tasks, openSteps: steps, unplacedStepIDs: unplaced)
            // In the same order too: of two due together, the first is named.
            #expect(said == saidNow)
        }
    }

    /// Due within the day, the reminders are about the deadline. Due in ten
    /// days, one says it is time to start, and names whose session is first.
    @Test("of two tasks at one moment the same is named, however the database orders them",
          arguments: [(1.0, NotificationKind.handInToday), (10.0, .windowNudge)])
    func tiesDoNotSwap(dueIn days: Double, kind: NotificationKind) throws {
        let context = try store()
        for title in ["History", "Biology", "Art", "Music"] {
            let made = step(context, "Step of \(title)", of: task(context, title, dueIn: days))
            // Hours after the morning's brief, which may be about the same task.
            block(context, made, startingIn: 30)
        }
        try context.save()
        let tasks = try context.fetch(FetchDescriptor<Assignment>())
        let blocks = try context.fetch(FetchDescriptor<PlanSessionRecord>())

        func reminders(_ tasks: [Assignment], _ blocks: [PlanSessionRecord]) -> [PlannedNotification] {
            NotificationPlanner().plan(NotificationContext(
                assignments: PlanBridge.notificationAssignments(from: tasks, unplacedStepIDs: []),
                blocks: PlanBridge.notificationBlocks(from: blocks),
                now: now))
        }
        let first = reminders(tasks, blocks)
        #expect(first.contains { $0.kind == kind })
        for shift in 1..<4 {
            let turned = Array(tasks[shift...] + tasks[..<shift])
            let turnedBlocks = Array(blocks[shift...] + blocks[..<shift])
            #expect(reminders(turned, turnedBlocks) == first)
        }
        #expect(reminders(tasks.reversed(), blocks.reversed()) == first)
    }

    // MARK: - Made-up accounts

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    private func fill(_ context: ModelContext, _ random: inout Seeded) {
        let states: [AssignmentStatus] = [.active, .active, .completed, .archived]
        for i in 0..<Int.random(in: 1...8, using: &random) {
            let status = states.randomElement(using: &random) ?? .active
            let assignment = task(context, "Task \(i)", status: status,
                                  dueIn: Double(Int.random(in: -3...12, using: &random)) + Double(i) / 100)
            for ordinal in 0..<Int.random(in: 0...5, using: &random) {
                let finished = Int.random(in: 0..<10, using: &random) < (status == .completed ? 9 : 4)
                let made = step(context, "Step \(ordinal)", of: assignment, ordinal: ordinal,
                                minutes: [25, 40, 400].randomElement(using: &random) ?? 25, finished: finished)
                for _ in 0..<Int.random(in: 0...2, using: &random) { randomBlock(context, made, &random) }
            }
        }
        for _ in 0..<2 { randomBlock(context, nil, &random) }
    }

    private func randomBlock(_ context: ModelContext, _ step: Subtask?, _ random: inout Seeded) {
        block(context, step, startingIn: Double(Int.random(in: -240...240, using: &random)),
              minutes: [0, 25, 40, 300].randomElement(using: &random) ?? 25,
              state: SessionState.allCases.randomElement(using: &random) ?? .scheduled,
              fixed: Int.random(in: 0..<8, using: &random) == 0)
    }
}
