import Foundation
import SwiftData
import Testing
import AlbusCore
@testable import Albus

/// Home asks the store for current work only. These pin that it still shows
/// exactly what sifting through everything ever stored would.
@Suite("What Home reads")
@MainActor
struct HomeWorkTests {
    private let day: TimeInterval = 86_400

    private func store() throws -> ModelContext {
        let container = try ModelContainer(
            for: AlbusSchema.schema,
            configurations: ModelConfiguration(schema: AlbusSchema.schema, isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    @discardableResult
    private func add(_ title: String, to context: ModelContext, due: Date, status: AssignmentStatus = .active,
                     done: Int = 0, left: Int = 0) -> Assignment {
        let assignment = Assignment(title: title, deadline: due, estimatedMinutes: 60, status: status)
        context.insert(assignment)
        for i in 0..<(done + left) {
            let step = Subtask(title: "Step \(i)", ordinal: i, estimatedMinutes: 30, assignment: assignment)
            context.insert(step)
            if i < done { step.completedAt = due }
        }
        return assignment
    }

    private func block(_ step: Subtask?, from start: Date, minutes: Double = 30, in context: ModelContext) {
        context.insert(PlanSessionRecord(startsAt: start, endsAt: start.addingTimeInterval(minutes * 60),
                                         isFixed: step == nil, subtask: step))
    }

    @Test("open and finished are decided by the steps, whatever the stored status says")
    func byTheSteps() throws {
        let context = try store(), now = Date.now
        add("finished, says active", to: context, due: now + 1 * day, done: 2)
        add("open, says completed", to: context, due: now + 2 * day, status: .completed, done: 1, left: 1)
        add("no steps", to: context, due: now + 3 * day)
        add("archived, steps left", to: context, due: now + 4 * day, status: .archived, done: 1, left: 1)
        add("archived, no steps", to: context, due: now + 5 * day, status: .archived)
        add("late", to: context, due: now - 1 * day, left: 1)
        try context.save()

        #expect(try context.fetch(HomeWork.open).map(\.title) == ["late", "open, says completed", "no steps"])
        #expect(try context.fetch(HomeWork.finished).map(\.title)
                == ["finished, says active", "archived, steps left", "archived, no steps"])
        #expect(try context.fetch(HomeWork.nothing).isEmpty)
    }

    @Test("two years of finished work is not read to show this week")
    func finishedWorkStaysInTheStore() throws {
        let context = try store(), now = Date.now
        for i in 0..<60 {
            let old = add("old \(i)", to: context, due: now - Double(i * 12 + 20) * day, status: .completed, done: 3)
            for step in old.subtasks { block(step, from: old.deadline, in: context) }
        }
        let current = add("current", to: context, due: now + 2 * day, left: 1)
        block(current.subtasks[0], from: now + 3_600, in: context)
        try context.save()

        #expect(try context.fetchCount(HomeWork.open) == 1)
        #expect(try context.fetchCount(HomeWork.blocks(for: now)) == 1)
        #expect(try context.fetchCount(HomeWork.finished) == 60)
    }

    @Test("a first run is told apart from having finished everything")
    func firstRun() throws {
        let context = try store()
        #expect(try context.fetch(HomeWork.anything).isEmpty)
        add("done", to: context, due: .now, status: .completed, done: 1)
        try context.save()
        #expect(try context.fetch(HomeWork.open).isEmpty)
        #expect(try !context.fetch(HomeWork.anything).isEmpty)
    }

    @Test("a notification still finds a finished assignment")
    func routeToFinishedWork() throws {
        let context = try store()
        let finished = add("done", to: context, due: .now, status: .completed, done: 1)
        add("other", to: context, due: .now, left: 1)
        try context.save()
        #expect(try context.fetch(HomeWork.assignment(finished.id)).map(\.title) == ["done"])
        #expect(try context.fetch(HomeWork.assignment(UUID())).isEmpty)
    }

    @Test("a block that began before the week is still the one happening now")
    func acrossTheStartOfTheWeek() throws {
        let context = try store()
        let week = try #require(Calendar.current.dateInterval(of: .weekOfYear, for: .now))
        let work = add("long", to: context, due: week.end, left: 1)
        block(work.subtasks[0], from: week.start - 10 * day, minutes: 11 * 24 * 60, in: context)
        try context.save()

        let now = week.start + 600
        let blocks = try context.fetch(HomeWork.blocks(for: now))
        #expect(HomeScreen.upNext(in: blocks, now: now)?.subtask?.assignment?.title == "long")
        #expect(WeekBox.counts(of: blocks, now: now).isEmpty)
    }

    @Test("flying west into last week still shows what was planned in it")
    func backIntoLastWeek() throws {
        let context = try store()
        let week = try #require(Calendar.current.dateInterval(of: .weekOfYear, for: .now))
        let work = add("last week's", to: context, due: week.end, left: 2)
        block(work.subtasks[0], from: week.start - 4 * day, in: context)
        block(work.subtasks[1], from: week.start - 7 * day + 3_600, in: context)
        try context.save()

        // Asked for on Monday morning, shown when the clock says Sunday again.
        let blocks = try context.fetch(HomeWork.blocks(for: week.start + 3_600))
        #expect(WeekBox.counts(of: blocks, now: week.start - 3_600).values.reduce(0, +) == 2)
    }

    /// Made-up accounts, answered both ways: Home's way, and by reading
    /// everything and filtering it, which is what the screen did before.
    @Test func sameAsReadingEverything() throws {
        var random = SplitMix(state: 11)
        let cal = Calendar.current, now = Date.now
        for account in 0..<40 {
            let context = try store()
            for i in 0..<Int.random(in: 0...20, using: &random) {
                let steps = Int.random(in: 0...5, using: &random)
                let done = account % 8 == 3 ? steps : Int.random(in: 0...steps, using: &random)
                let work = add("\(i)", to: context,
                               // Whole days, so several fall due at one moment.
                               due: now + Double(Int.random(in: -8...12, using: &random)) * day + 600,
                               status: ([.active, .completed, .archived] as [AssignmentStatus])[Int.random(in: 0...2, using: &random)],
                               done: done, left: steps - done)
                for step in work.subtasks {
                    block(step, from: now + Double.random(in: -9...9, using: &random) * day,
                          minutes: Double.random(in: 10...600, using: &random), in: context)
                }
            }
            block(nil, from: now + Double.random(in: -1...1, using: &random) * day, in: context)
            try context.save()

            let all = try context.fetch(FetchDescriptor<Assignment>(sortBy: [SortDescriptor(\.deadline)]))
            let sessions = try context.fetch(FetchDescriptor<PlanSessionRecord>(sortBy: [SortDescriptor(\.startsAt)]))
            let isClosed: (Assignment) -> Bool = { $0.isComplete || $0.isArchived }
            #expect(try context.fetch(HomeWork.open).map(\.id) == all.filter { !isClosed($0) }.map(\.id))
            #expect(try context.fetch(HomeWork.finished).map(\.id) == all.filter(isClosed).map(\.id))

            let blocks = try context.fetch(HomeWork.blocks(for: now))
            let live = PlanBridge.inPlan(sessions).filter { $0.subtask?.completedAt == nil }
            for at in [now, now + 0.5 * day, now + 3 * day, now + 8 * day] {
                let next = live.first { $0.startsAt <= at && $0.endsAt > at } ?? live.first { $0.startsAt > at }
                #expect(HomeScreen.upNext(in: blocks, now: at)?.id == next?.id)

                let week = try #require(cal.dateInterval(of: .weekOfYear, for: at))
                let counts = WeekBox.counts(of: blocks, now: at)
                for offset in 0..<7 {
                    let date = try #require(cal.date(byAdding: .day, value: offset, to: week.start))
                    let planned = PlanBridge.inPlan(sessions).count(where: { cal.isDate($0.startsAt, inSameDayAs: date) })
                    #expect(counts[cal.startOfDay(for: date)] ?? 0 == planned)
                }
            }
        }
    }

    /// The same accounts on every run.
    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }
}
