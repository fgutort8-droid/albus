import SwiftUI
import SwiftData
import AlbusCore

/// The month at a glance, pushed from Today.
///
/// Not a fifth tab: the design's own export shows the four-tab bar with Today
/// active behind it, so this is a pushed screen reached from "Month view ›".
struct MonthCalendarScreen: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \PlanSessionRecord.startsAt) private var stored: [PlanSessionRecord]
    /// The plan's blocks: an archived assignment's are not planned work.
    private var sessions: [PlanSessionRecord] { PlanBridge.inPlan(stored) }

    @State private var month: Date = .now
    @State private var selectedDay: Date?

    private let calendar = Calendar.current

    /// Sessions bucketed by day once per render rather than filtered per cell —
    /// a 42-cell grid filtering the whole array each time is 42 full scans.
    private var byDay: [Date: [PlanSessionRecord]] {
        Dictionary(grouping: sessions) { calendar.startOfDay(for: $0.startsAt) }
    }

    var body: some View {
        let isEmpty = inMonth.isEmpty
        WindowPage(WindowLook(
            // The month beside it says where this is; the arrow alone goes back.
            top: .back(nil, label: "Back to home") { dismiss() },
            title: month.formatted(.dateTime.month(.wide).year()),
            titleArrows: (("Previous month", { shift(by: -1) }), ("Next month", { shift(by: 1) })),
            line: summary,
            figure: isEmpty ? .albus(mood: .calm) : nil)) {
            MonthGrid(month: month, marked: calendar.startOfDay(for: .now),
                      plans: { byDay[calendar.startOfDay(for: $0)]?.count ?? 0 },
                      onTap: { selectedDay = $0 })
                .box()
        }
        .sheet(item: Binding(
            get: { selectedDay.map(DayKey.init) },
            set: { selectedDay = $0?.date }
        )) { key in
            DaySheet(day: key.date, sessions: byDay[calendar.startOfDay(for: key.date)] ?? [])
        }
    }

    /// `sheet(item:)` needs Identifiable; a bare Date is not.
    private struct DayKey: Identifiable {
        let date: Date
        var id: TimeInterval { date.timeIntervalSince1970 }
    }

    private func shift(by months: Int) {
        withAnimation(Tokens.Motion.quick) {
            month = calendar.date(byAdding: .month, value: months, to: month) ?? month
        }
    }

    private var inMonth: [PlanSessionRecord] {
        sessions.filter { calendar.isDate($0.startsAt, equalTo: month, toGranularity: .month) }
    }

    private var summary: String {
        let inMonth = inMonth
        guard !inMonth.isEmpty else {
            return "Nothing scheduled this month yet. Add an assignment to start planning."
        }
        let busiest = Dictionary(grouping: inMonth) { calendar.startOfDay(for: $0.startsAt) }
            .max { $0.value.count < $1.value.count }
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
