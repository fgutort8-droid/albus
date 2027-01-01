import SwiftUI
import SwiftData
import AlbusCore

/// The month at a glance, pushed from Today.
///
/// Not a fifth tab: the design's own export shows the four-tab bar with Today
/// active behind it, so this is a pushed screen reached from "Month view ›".
struct MonthCalendarScreen: View {
    @State private var month: Date = .now

    var body: some View {
        MonthPage(month: month, shift: shift)
    }

    /// Here, where the month is kept: presses faster than the page redraws
    /// must each count from the last one, not from the month still on show.
    private func shift(by months: Int) {
        withAnimation(Tokens.Motion.quick) {
            month = Calendar.current.date(byAdding: .month, value: months, to: month) ?? month
        }
    }
}

/// One month of the plan. Apart from the screen because what it reads from the
/// store depends on the month: only the weeks on show, never the whole history.
struct MonthPage: View {
    @Environment(\.dismiss) private var dismiss

    let month: Date
    let shift: (Int) -> Void

    @Query private var stored: [PlanSessionRecord]
    @Query private var archived: [Assignment]
    @State private var selectedDay: Date?

    private let calendar = Calendar.current

    init(month: Date, shift: @escaping (Int) -> Void) {
        self.month = month
        self.shift = shift
        _stored = Query(MonthPlan.sessions(around: month))
        _archived = Query(MonthPlan.anyArchived)
    }

    var body: some View {
        // Worked out once here: the grid asks about 42 days.
        let plan = MonthPlan(stored, hasArchived: !archived.isEmpty, month: month, calendar: calendar)
        WindowPage(WindowLook(
            // The month beside it says where this is; the arrow alone goes back.
            top: .back(nil, label: "Back to home") { dismiss() },
            title: month.formatted(.dateTime.month(.wide).year()),
            titleArrows: (("Previous month", { shift(-1) }), ("Next month", { shift(1) })),
            line: plan.summary,
            figure: plan.inMonth.isEmpty ? .albus(mood: .calm) : nil)) {
            MonthGrid(month: month, marked: calendar.startOfDay(for: .now),
                      plans: { plan.sessions(on: $0).count },
                      onTap: { selectedDay = $0 })
                .box()
        }
        .sheet(item: Binding(
            get: { selectedDay.map(DayKey.init) },
            set: { selectedDay = $0?.date }
        )) { key in
            DaySheet(day: key.date, sessions: plan.sessions(on: key.date))
        }
    }

    /// `sheet(item:)` needs Identifiable; a bare Date is not.
    private struct DayKey: Identifiable {
        let date: Date
        var id: TimeInterval { date.timeIntervalSince1970 }
    }
}

/// What the month screen shows of the plan, grouped by day in one pass.
@MainActor
struct MonthPlan {
    /// By the day each session starts on, for every day the grid draws.
    private let byDay: [Date: [PlanSessionRecord]]
    /// The month's own, without its neighbours' days.
    let inMonth: [PlanSessionRecord]
    private let calendar: Calendar

    init(_ stored: [PlanSessionRecord], hasArchived: Bool, month: Date, calendar: Calendar = .current) {
        // The plan's blocks: an archived assignment's are not planned work.
        // Asking each session costs two reads from the store, and hardly any
        // student has an archived assignment to find.
        let sessions = hasArchived ? PlanBridge.inPlan(stored) : stored
        byDay = Dictionary(grouping: sessions) { calendar.startOfDay(for: $0.startsAt) }
        inMonth = sessions.filter { calendar.isDate($0.startsAt, equalTo: month, toGranularity: .month) }
        self.calendar = calendar
    }

    /// The sessions on the days the grid draws, the ends of the months before
    /// and after included: those days show their dots and open too.
    static func sessions(around month: Date, calendar: Calendar = .current) -> FetchDescriptor<PlanSessionRecord> {
        let days = MonthGrid.days(of: month, calendar: calendar, sixWeeks: true)
        let from = calendar.startOfDay(for: days.first?.date ?? month)
        let last = calendar.startOfDay(for: days.last?.date ?? month)
        // Its own start: where clocks skip midnight, a day can begin at one.
        let to = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: last) ?? last)
        return FetchDescriptor<PlanSessionRecord>(predicate: #Predicate { $0.startsAt >= from && $0.startsAt < to },
                                                  sortBy: [SortDescriptor(\.startsAt)])
    }

    /// Whether there is an archived assignment at all: one is enough to know.
    static var anyArchived: FetchDescriptor<Assignment> {
        let archived = AssignmentStatus.archived.rawValue
        var descriptor = FetchDescriptor<Assignment>(predicate: #Predicate { $0.status == archived })
        descriptor.fetchLimit = 1
        return descriptor
    }

    func sessions(on day: Date) -> [PlanSessionRecord] {
        byDay[calendar.startOfDay(for: day)] ?? []
    }

    var summary: String {
        guard !inMonth.isEmpty else {
            return "Nothing scheduled this month yet. Add an assignment to start planning."
        }
        // The earliest of equals: a dictionary's own order can differ from one
        // redraw to the next, and the day named here would change with it.
        let busiest = Dictionary(grouping: inMonth) { calendar.startOfDay(for: $0.startsAt) }
            .max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }
        let hours = inMonth.reduce(0) { $0 + $1.endsAt.timeIntervalSince($1.startsAt) } / 3600

        var text = "\(inMonth.count) sessions planned, about \(Int(hours.rounded())) hours."
        if let busiest, busiest.value.count > 2 {
            text += " \(busiest.key.formatted(.dateTime.month().day())) is the heaviest day — start earlier if you can."
        }
        return text
    }
}

/// What is on one day, opened from the month grid.
private struct DaySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PlanCoordinator.self) private var coordinator
    let day: Date
    let sessions: [PlanSessionRecord]

    var body: some View {
        AlbusSheet(day.formatted(.dateTime.weekday(.wide).month().day()),
                   close: .done { dismiss() }, detents: [.medium, .large]) {
            if sessions.isEmpty {
                EmptyBox("This day is clear") { DoneTick() }
            } else {
                ForEach(sessions.sorted { $0.startsAt < $1.startsAt }) { session in
                    row(session)
                }
            }
        }
    }

    private func row(_ session: PlanSessionRecord) -> some View {
        let assignment = session.subtask?.assignment
        let time = "\(session.startsAt.formatted(.dateTime.hour().minute())) – \(session.endsAt.formatted(.dateTime.hour().minute()))"
        return VStack(alignment: .leading, spacing: 3) {
            if coordinator.isRefining(assignment) {
                // The time is placed; the step's name is still being written.
                SkeletonBar(width: 168, height: 18)
                    .frame(height: 23, alignment: .leading)
                    .skeleton(label: "Albus is writing this step")
            } else {
                Text(session.subtask?.title ?? "Study session")
                    .style(.boxTitle)
                    .foregroundStyle(Tokens.Palette.ink)
                    .strikethrough(session.subtask?.completedAt != nil)
            }
            Text([time, assignment?.title].compactMap { $0 }.joined(separator: " · "))
                .style(.line)
                .foregroundStyle(Tokens.Palette.grey)
        }
        .fixedSize(horizontal: false, vertical: true)
        .box()
        .accessibilityElement(children: .combine)
    }
}
