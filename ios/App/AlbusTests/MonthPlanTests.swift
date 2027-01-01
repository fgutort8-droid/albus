import Testing
import SwiftData
import Foundation
@testable import Albus

/// The month screen reads only the weeks it draws. These hold it to the answer
/// that reading everything would give, on a real file: a filter that works in
/// memory can still fail against the database.
@MainActor
@Suite("Month plan")
struct MonthPlanTests {

    /// Emptied by the next run, not by each test: SwiftData can still be
    /// writing to a store when the test that made it ends.
    private static let folder: URL = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("month-plan-tests")
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
    private let url = folder.appendingPathComponent("\(UUID().uuidString).store")

    private func makeContext() throws -> ModelContext {
        ModelContext(try ModelContainer(for: AlbusSchema.schema,
                                        configurations: ModelConfiguration(schema: AlbusSchema.schema, url: url)))
    }

    private func calendar(_ zone: String, firstWeekday: Int = 2) throws -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: zone))
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private func date(_ calendar: Calendar, _ year: Int, _ month: Int, _ day: Int,
                      _ hour: Int = 12, _ minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: year, month: month, day: day,
                                                        hour: hour, minute: minute)))
    }

    @discardableResult
    private func add(_ context: ModelContext, at start: Date, minutes: Double = 40,
                     step: Subtask? = nil) -> PlanSessionRecord {
        let session = PlanSessionRecord(startsAt: start, endsAt: start.addingTimeInterval(minutes * 60), subtask: step)
        context.insert(session)
        return session
    }

    private func step(_ context: ModelContext, status: AssignmentStatus = .active) -> Subtask {
        let assignment = Assignment(title: "Essay", deadline: .now, estimatedMinutes: 60, status: status)
        context.insert(assignment)
        let step = Subtask(title: "Step", ordinal: 0, estimatedMinutes: 60, assignment: assignment)
        context.insert(step)
        return step
    }

    private func read(_ context: ModelContext, _ month: Date, _ calendar: Calendar) throws -> MonthPlan {
        MonthPlan(try context.fetch(MonthPlan.sessions(around: month, calendar: calendar)),
                  hasArchived: try !context.fetch(MonthPlan.anyArchived).isEmpty,
                  month: month, calendar: calendar)
    }

    /// Clocks change at midnight in Beirut and Havana, so some days there
    /// start at one o'clock and some have two midnights.
    @Test("every day of the grid shows what reading the whole store would show",
          arguments: ["Europe/Madrid", "America/New_York", "Asia/Beirut", "America/Havana", "Pacific/Auckland"])
    func sameAsReadingEverything(zone: String) throws {
        let calendar = try self.calendar(zone, firstWeekday: zone == "America/New_York" ? 1 : 2)
        let context = try makeContext()
        let active = step(context), archived = step(context, status: .archived)

        // Something at every edge a day has, for two years.
        var day = try date(calendar, 2026, 1, 1)
        for index in 0..<730 {
            let start = calendar.startOfDay(for: day)
            add(context, at: start, step: index % 3 == 0 ? archived : active)
            add(context, at: start.addingTimeInterval(-1_200))
            if index % 5 == 0 { add(context, at: day, step: active) }
            day = try #require(calendar.date(byAdding: .day, value: 1, to: day))
        }
        try context.save()

        let all = PlanBridge.inPlan(try context.fetch(FetchDescriptor<PlanSessionRecord>()))
        let byDay = Dictionary(grouping: all) { calendar.startOfDay(for: $0.startsAt) }
        for number in 1...24 {
            let month = try date(calendar, 2026, number, 15)
            let plan = try read(context, month, calendar)
            for day in MonthGrid.days(of: month, calendar: calendar, sixWeeks: true) {
                let expected = byDay[calendar.startOfDay(for: day.date)] ?? []
                #expect(Set(plan.sessions(on: day.date).map(\.id)) == Set(expected.map(\.id)),
                        "\(day.date) in \(zone)")
            }
            let inMonth = all.filter { calendar.isDate($0.startsAt, equalTo: month, toGranularity: .month) }
            #expect(Set(plan.inMonth.map(\.id)) == Set(inMonth.map(\.id)))
        }
    }

    @Test("only the weeks on show are read, not the work behind them")
    func readsOnlyTheGrid() throws {
        let calendar = try self.calendar("Europe/Madrid")
        let context = try makeContext()
        for weeksAgo in 7..<150 {
            add(context, at: try date(calendar, 2027, 3, 1).addingTimeInterval(-Double(weeksAgo) * 7 * 86_400))
        }
        // March 2027 starts on a Monday: the grid runs from 1 March to 11 April.
        let first = add(context, at: try date(calendar, 2027, 3, 1, 0))
        let last = add(context, at: try date(calendar, 2027, 4, 11, 23, 50))
        add(context, at: try date(calendar, 2027, 2, 28, 23, 50))
        add(context, at: try date(calendar, 2027, 4, 12, 0))
        try context.save()

        let month = try date(calendar, 2027, 3, 15)
        let found = try context.fetch(MonthPlan.sessions(around: month, calendar: calendar))
        #expect(found.map(\.id) == [first.id, last.id])
        let plan = MonthPlan(found, hasArchived: false, month: month, calendar: calendar)
        #expect(plan.sessions(on: last.startsAt).map(\.id) == [last.id], "a neighbour's day opens too")
        #expect(plan.inMonth.map(\.id) == [first.id], "but it is not this month's work")
    }

    @Test("a grid ending on a day that starts at one o'clock reads nothing of the next")
    func lastDayWithoutMidnight() throws {
        // February 2026 ends on 8 March, when Havana's clocks skip midnight.
        let calendar = try self.calendar("America/Havana")
        let context = try makeContext()
        let last = add(context, at: try date(calendar, 2026, 3, 8, 23, 50))
        add(context, at: try date(calendar, 2026, 3, 9, 0, 30))
        try context.save()

        let month = try date(calendar, 2026, 2, 15)
        #expect(try context.fetch(MonthPlan.sessions(around: month, calendar: calendar)).map(\.id) == [last.id])
    }

    @Test("a session over midnight belongs to the day it starts on")
    func overMidnight() throws {
        let calendar = try self.calendar("Europe/Madrid")
        let context = try makeContext()
        let late = add(context, at: try date(calendar, 2027, 5, 31, 23, 40))
        try context.save()

        let may = try read(context, try date(calendar, 2027, 5, 10), calendar)
        #expect(may.sessions(on: late.startsAt).map(\.id) == [late.id])
        #expect(may.sessions(on: late.endsAt).isEmpty)
        #expect(may.inMonth.count == 1)
        #expect(try read(context, try date(calendar, 2027, 6, 10), calendar).inMonth.isEmpty)
    }

    @Test("an archived assignment's sessions are left out, a session with no step is not")
    func archivedIsNotPlanned() throws {
        let calendar = try self.calendar("Europe/Madrid")
        let context = try makeContext()
        let noon = try date(calendar, 2027, 5, 12)
        let put = step(context, status: .archived)
        add(context, at: noon, step: put)
        let free = add(context, at: noon)
        try context.save()

        #expect(try read(context, noon, calendar).sessions(on: noon).map(\.id) == [free.id])
        #expect(try context.fetch(MonthPlan.anyArchived).count == 1)
        put.assignment?.statusValue = .active
        #expect(try context.fetch(MonthPlan.anyArchived).isEmpty)
        #expect(try read(context, noon, calendar).sessions(on: noon).count == 2)
    }

    @Test("the line under the month says what it always said")
    func summary() throws {
        let calendar = Calendar.current
        let context = try makeContext()
        let month = try date(calendar, 2027, 5, 10)
        #expect(try read(context, month, calendar).summary
                == "Nothing scheduled this month yet. Add an assignment to start planning.")

        for hour in [9, 11] { add(context, at: try date(calendar, 2027, 5, 20, hour), minutes: 60) }
        // In the grid, but June's.
        add(context, at: try date(calendar, 2027, 6, 1), minutes: 600)
        try context.save()
        #expect(try read(context, month, calendar).summary == "2 sessions planned, about 2 hours.")

        add(context, at: try date(calendar, 2027, 5, 20, 15), minutes: 60)
        try context.save()
        let day = try date(calendar, 2027, 5, 20).formatted(.dateTime.month().day())
        #expect(try read(context, month, calendar).summary
                == "3 sessions planned, about 3 hours. \(day) is the heaviest day — start earlier if you can.")

        // As heavy, and earlier: the same day is named every time.
        for hour in [9, 11, 15] { add(context, at: try date(calendar, 2027, 5, 4, hour), minutes: 60) }
        try context.save()
        let earlier = try date(calendar, 2027, 5, 4).formatted(.dateTime.month().day())
        for _ in 0..<20 {
            #expect(try read(context, month, calendar).summary.contains("\(earlier) is the heaviest day"))
        }
    }
}
