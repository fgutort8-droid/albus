import SwiftUI
import SwiftData
import AlbusCore

/// This week in one box, with a dot under every day that has something
/// planned, and the way into the month.
struct WeekBox: View {
    /// In order of start, and holding at least this week's.
    let sessions: [PlanSessionRecord]
    let now: Date
    let onMonthTap: () -> Void

    private var days: [Date] {
        let cal = Calendar.current
        guard let week = cal.dateInterval(of: .weekOfYear, for: now) else { return [] }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: week.start) }
    }

    /// How many blocks of the plan start on each day of the week `now` is in,
    /// by the start of the day. Only that week's are looked at any closer than
    /// their time: whose block it is takes two more reads from the store.
    static func counts(of sessions: [PlanSessionRecord], now: Date) -> [Date: Int] {
        let cal = Calendar.current
        guard let week = cal.dateInterval(of: .weekOfYear, for: now) else { return [:] }
        let thisWeek = sessions.drop { $0.startsAt < week.start }.prefix { $0.startsAt < week.end }
        return PlanBridge.inPlan(Array(thisWeek))
            .reduce(into: [:]) { $0[cal.startOfDay(for: $1.startsAt), default: 0] += 1 }
    }

    var body: some View {
        let counts = Self.counts(of: sessions, now: now)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(now, format: .dateTime.month(.wide))
                    .style(.boxTitle)
                    .foregroundStyle(Tokens.Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                TextLink("Month view", action: onMonthTap)
            }
            .padding(.top, -10)

            HStack(spacing: 0) {
                ForEach(days, id: \.self) { day in
                    DayCell(day: day, isToday: Calendar.current.isDate(day, inSameDayAs: now),
                            sessions: counts[Calendar.current.startOfDay(for: day)] ?? 0)
                }
            }
            .padding(.horizontal, -10)
            .padding(.bottom, -6)
        }
        .box()
    }

    private struct DayCell: View {
        let day: Date
        let isToday: Bool
        let sessions: Int

        var body: some View {
            VStack(spacing: 0) {
                Text(day, format: .dateTime.weekday(.abbreviated))
                    .style(.small)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(isToday ? Tokens.Palette.onViolet : Tokens.Palette.grey)
                Text(day, format: .dateTime.day())
                    .style(.day)
                    .foregroundStyle(isToday ? .white : Tokens.Palette.ink)
                    .padding(.top, 3)
                Circle()
                    .fill(isToday ? .white : Tokens.Palette.dot)
                    .frame(width: 5, height: 5)
                    .opacity(sessions == 0 ? 0 : 1)
                    .padding(.top, 5)
                Spacer(minLength: 0)
            }
            .padding(.top, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 66)
            .background(isToday ? Tokens.Palette.violet : .clear,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.choice, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month().day()))
            .accessibilityValue(sessions == 0 ? "Nothing scheduled" : "\(sessions) session\(sessions == 1 ? "" : "s")")
            .accessibilityAddTraits(isToday ? [.isSelected] : [])
        }
    }
}

/// What Home's window says about the session happening now, or the next one.
///
/// "What do I do right now" is the single question a planner has to answer
/// without making the student navigate. It names the assignment, not the step,
/// and one tap goes straight into Focus Mode.
struct UpNext {
    let record: PlanSessionRecord
    let now: Date

    var title: String { record.subtask?.assignment?.title ?? "Study session" }

    /// "Happening now · 1h 50m", "Up next · 17:50 · 45m", "Up next · Thu · 16:00 · 30m".
    var line: String {
        let length = DurationText.short(minutes: record.plannedSeconds / 60)
        if record.startsAt <= now && record.endsAt > now { return "Happening now · \(length)" }
        let time = record.startsAt.formatted(date: .omitted, time: .shortened)
        let cal = Calendar.current
        let day: String? = if cal.isDate(record.startsAt, inSameDayAs: now) {
            nil
        } else if let tomorrow = cal.date(byAdding: .day, value: 1, to: now),
                  cal.isDate(record.startsAt, inSameDayAs: tomorrow) {
            "Tomorrow"
        } else {
            record.startsAt.formatted(.dateTime.weekday(.abbreviated))
        }
        return (["Up next"] + [day].compactMap { $0 } + [time, length]).joined(separator: " · ")
    }
}

/// Formats a duration the way every screen in the design does: `45m`, `2h`,
/// `1h 50m`. Lives here because four components render durations and three
/// different roundings would be three different bugs.
enum DurationText {
    static func short(minutes: Int) -> String {
        let m = max(0, minutes)
        guard m >= 60 else { return "\(m)m" }
        let hours = m / 60, mins = m % 60
        return mins == 0 ? "\(hours)h" : "\(hours)h \(mins)m"
    }
}

/// "Fri, 15 Jan": a deadline's day, the same everywhere.
enum DeadlineText {
    static func day(_ deadline: Date) -> String {
        deadline.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}
