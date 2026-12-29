import SwiftUI

/// One thing to fill in: a white box with a small grey label and the value
/// under it.
///
/// When what was typed could not be used, the box itself turns amber and says
/// why, so the reason is where the student is looking.
struct Field<Content: View, Trailing: View>: View {
    var label: String?
    var hint: String?
    var problem: String?
    /// Amber without a sentence of its own: whoever holds it says why.
    var isAmber = false
    @ViewBuilder var content: Content
    @ViewBuilder var trailing: Trailing

    init(_ label: String? = nil, hint: String? = nil, problem: String? = nil, isAmber: Bool = false,
         @ViewBuilder content: () -> Content,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.label = label
        self.hint = hint
        self.problem = problem
        self.isAmber = isAmber || problem != nil
        self.content = content()
        self.trailing = trailing()
    }

    private var second: Color { isAmber ? Tokens.Palette.onAmber : Tokens.Palette.grey }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if let label {
                    Text(label)
                        .style(.label)
                        .foregroundStyle(second)
                        .accessibilityHidden(true)
                }
                content
                    .frame(maxWidth: .infinity, minHeight: 23, alignment: .leading)
                if let hint {
                    Balanced {
                        Text(hint)
                            .style(.label)
                            .foregroundStyle(second)
                    }
                    .padding(.top, 2)
                }
                if let problem {
                    Balanced {
                        Text(problem)
                            .style(.label)
                            .foregroundStyle(Tokens.Palette.onAmber)
                    }
                    .padding(.top, 2)
                    .onAppear { AccessibilityNotification.Announcement(problem).post() }
                }
            }
            trailing
        }
        .padding(.leading, 18)
        .padding(.trailing, 16)
        .padding(.top, 12)
        .padding(.bottom, 13)
        .background(isAmber ? Tokens.Palette.amberBox : Tokens.Palette.box,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.field, style: .continuous))
    }
}

/// Typing into a `Field`.
struct FieldInput: View {
    let label: String
    let prompt: String
    @Binding var text: String
    /// Grows with what is typed, up to this many lines.
    var lines: ClosedRange<Int> = 1...1

    var body: some View {
        TextField(text: $text, prompt: Text(prompt).foregroundStyle(Tokens.Palette.placeholder),
                  axis: lines.upperBound > 1 ? .vertical : .horizontal) {
            Text(label)
        }
        .lineLimit(lines)
        .font(Tokens.TextStyle.value.font)
        .foregroundStyle(Tokens.Palette.ink)
        .tint(Tokens.Palette.violet)
    }
}

/// Typing more than a line: notes, a description, the student's own work.
struct FieldEditor: View {
    let prompt: String
    @Binding var text: String
    var minHeight: CGFloat = 70
    /// Grows with its words up to this height, and scrolls beyond it.
    var mostHeight: CGFloat = 0

    var body: some View {
        // The words themselves, unseen, say how tall the box should be. The
        // first part of a long text is enough to reach any height used here.
        Text(text.prefix(1200) + " ")
            .style(.body)
            .padding(.bottom, 10)
            .hidden()
            .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: max(minHeight, mostHeight),
                   alignment: .topLeading)
            .overlay {
                TextEditor(text: $text)
                    .font(Tokens.TextStyle.body.font)
                    .lineSpacing(3)
                    .foregroundStyle(Tokens.Palette.ink)
                    .tint(Tokens.Palette.violet)
                    .scrollContentBackground(.hidden)
                    .accessibilityHint(text.isEmpty ? prompt : "")
                    // The text view keeps margins of its own; without these the
                    // words start further in than the label above them.
                    .padding(.horizontal, -5)
            }
            .padding(.vertical, -6)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(prompt)
                        .style(.body)
                        .foregroundStyle(Tokens.Palette.placeholder)
                        .fixedSize(horizontal: false, vertical: true)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

/// A field that opens a menu. The whole box opens it, except for a link of its
/// own at the right, such as "New subject…".
struct MenuField<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var hint: String?
    var problem: String?
    var linkTitle: String?
    var link: () -> Void = {}

    private var chosen: String { options.first { $0.value == selection }?.title ?? "" }

    var body: some View {
        if let problem {
            VStack(alignment: .leading, spacing: 0) {
                menu
                Balanced {
                    Text(problem)
                        .style(.bodyStrong)
                        .foregroundStyle(Tokens.Palette.ink)
                }
                    .padding(.horizontal, 18)
                    .padding(.top, -3)
                    .padding(.bottom, 16)
                    .onAppear { AccessibilityNotification.Announcement(problem).post() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tokens.Palette.amberBox,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.field, style: .continuous))
        } else {
            menu
        }
    }

    private var menu: some View {
        MenuButton(options: options, selection: $selection) {
            Field(label, hint: hint, isAmber: problem != nil) {
                Text(chosen)
                    .style(.value)
                    .lineLimit(1)
                    .foregroundStyle(Tokens.Palette.ink)
            } trailing: {
                HStack(spacing: 14) {
                    if let linkTitle {
                        // Holds the room; the real link lies on top, outside
                        // the menu's button.
                        Text(linkTitle).style(.lineStrong).hidden()
                    }
                    Icon.caretDown.image(18).foregroundStyle(Tokens.Palette.violetDeep)
                }
            }
            .multilineTextAlignment(.leading)
        }
        // Combined, not ignored: the button inside is what a double tap opens.
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityValue([chosen, hint].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Opens a list")
        .accessibilityAddTraits(.isButton)
        .overlay(alignment: .trailing) {
            if let linkTitle {
                TextLink(linkTitle, action: link)
                    .padding(.trailing, 16 + 18 + 14)
            }
        }
    }
}

/// How long a task takes, in half hours.
struct HoursField: View {
    @Binding var hours: Double
    let range: ClosedRange<Double>
    /// "About 2.0 hours" rather than "2.0 hours".
    var isAbout = false

    private var words: String {
        "\(isAbout ? "About " : "")\(hours.formatted(.number.precision(.fractionLength(1)))) hours"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("About how long")
                .style(.label)
                .foregroundStyle(Tokens.Palette.grey)
            Text(words)
                .style(.value.digits)
                .foregroundStyle(Tokens.Palette.ink)
                .padding(.top, 2)
            AlbusSlider(label: "About how long", spoken: words, value: $hours, range: range, step: 0.5)
                .padding(.top, 2)
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 6)
        .background(Tokens.Palette.box,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.field, style: .continuous))
    }
}

// MARK: - A date and a time

/// Two pale violet pills: the day opens a month, the time opens a wheel.
struct DateTimePills: View {
    @Binding var date: Date
    /// Nothing before this can be chosen.
    let earliest: Date
    var height: CGFloat = 40

    var body: some View {
        HStack(spacing: 8) {
            // Tall enough for a month of six weeks, so the arrows stay under
            // the finger from month to month.
            AnchoredButton(panelSize: CGSize(width: 374, height: 408)) {
                pill(date.formatted(.dateTime.day().month(.abbreviated).year()))
            } panel: { close in
                DayPanel(chosen: date, earliest: earliest) { day in
                    close { date = Self.moving(date, to: day, notBefore: earliest) }
                }
            }
            .accessibilityLabel("Day")
            .accessibilityValue(date.formatted(date: .complete, time: .omitted))

            AnchoredButton(panelSize: CGSize(width: 220, height: 190)) {
                pill(date.formatted(date: .omitted, time: .shortened))
            } panel: { _ in
                DatePicker("Time", selection: $date, in: earliest..., displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(width: 200, height: 180)
                    .clipped()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .accessibilityLabel("Time")
            .accessibilityValue(date.formatted(date: .omitted, time: .shortened))
        }
    }

    /// The same time on another day, never before `earliest`.
    static func moving(_ date: Date, to day: Date, notBefore earliest: Date,
                       calendar: Calendar = .current) -> Date {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        let moved = calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: 0, of: day) ?? day
        return max(moved, earliest)
    }

    private func pill(_ words: String) -> some View {
        Text(words)
            .style(.bodyStrong.digits)
            .foregroundStyle(Tokens.Palette.violetDeep)
            .padding(.horizontal, 14)
            .frame(height: height)
            .background(Tokens.Palette.wash, in: RoundedRectangle(cornerRadius: Tokens.Radius.inner, style: .continuous))
    }
}

private struct DayPanel: View {
    let chosen: Date
    let earliest: Date
    let onChoose: (Date) -> Void

    @State private var month: Date

    init(chosen: Date, earliest: Date, onChoose: @escaping (Date) -> Void) {
        self.chosen = chosen
        self.earliest = earliest
        self.onChoose = onChoose
        _month = State(initialValue: chosen)
    }

    private var isFirstMonth: Bool {
        Calendar.current.compare(month, to: earliest, toGranularity: .month) != .orderedDescending
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                Text(month, format: .dateTime.month(.wide).year())
                    .style(.boxTitle)
                    .foregroundStyle(Tokens.Palette.ink)
                Spacer(minLength: 0)
                IconTap(icon: .caretLeft, size: 20, label: "Previous month") { step(-1) }
                    .foregroundStyle(isFirstMonth ? Tokens.Palette.mark.opacity(0.5) : Tokens.Palette.ink)
                    .disabled(isFirstMonth)
                IconTap(icon: .caretRight, size: 20, label: "Next month") { step(1) }
                    .foregroundStyle(Tokens.Palette.ink)
                    .padding(.trailing, -11)
            }
            .frame(height: 36)
            MonthGrid(month: month, marked: chosen, earliest: earliest, showsNeighbours: false,
                      onTap: onChoose)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private func step(_ months: Int) {
        withAnimation(Tokens.Motion.quick) {
            month = Calendar.current.date(byAdding: .month, value: months, to: month) ?? month
        }
    }
}

/// A month as a grid. It starts on the day this phone's calendar starts weeks
/// on, and the letters above come from the same place, so they always agree.
struct MonthGrid: View {
    let month: Date
    /// Today, or the day already chosen: filled violet.
    let marked: Date?
    /// Days before this are grey and cannot be tapped.
    var earliest: Date?
    /// The ends of the months before and after, in grey, for six whole weeks:
    /// the box keeps its height from month to month.
    var showsNeighbours = true
    /// How many things are planned on a day, when that is what the month shows.
    var plans: ((Date) -> Int)?
    let onTap: (Date) -> Void

    struct Day: Identifiable, Equatable {
        let date: Date
        let isInMonth: Bool
        var id: Date { date }
    }

    static func days(of month: Date, calendar: Calendar = .current, sixWeeks: Bool = false) -> [Day] {
        guard let span = calendar.dateInterval(of: .month, for: month) else { return [] }
        let first = calendar.component(.weekday, from: span.start)
        let lead = (first - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 30
        let cells = sixWeeks ? 42 : ((lead + count + 6) / 7) * 7
        return (0..<cells).compactMap { index in
            calendar.date(byAdding: .day, value: index - lead, to: span.start).map {
                Day(date: $0, isInMonth: index >= lead && index < lead + count)
            }
        }
    }

    /// The letters above, in the order the days are in.
    static func letters(calendar: Calendar = .current) -> [String] {
        let all = calendar.veryShortStandaloneWeekdaySymbols
        let start = calendar.firstWeekday - 1
        return (0..<7).map { all[(start + $0) % 7] }
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                ForEach(Array(Self.letters().enumerated()), id: \.offset) { _, letter in
                    Text(letter)
                        .style(.small)
                        .foregroundStyle(Tokens.Palette.grey)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                }
            }
            .accessibilityHidden(true)
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(Self.days(of: month, sixWeeks: showsNeighbours)) { day in
                    if day.isInMonth || showsNeighbours {
                        cell(day)
                    } else {
                        Color.clear.frame(height: 48).accessibilityHidden(true)
                    }
                }
            }
        }
        .padding(.horizontal, -8)
    }

    private func cell(_ day: Day) -> some View {
        let calendar = Calendar.current
        let isMarked = marked.map { calendar.isDate($0, inSameDayAs: day.date) } ?? false
        let isTooEarly = earliest.map { calendar.compare(day.date, to: $0, toGranularity: .day) == .orderedAscending } ?? false
        let count = plans?(day.date)
        let isQuiet = !day.isInMonth || isTooEarly
        return Button { onTap(day.date) } label: {
            VStack(spacing: 5) {
                Text(day.date, format: .dateTime.day())
                    .style(.monthDay)
                    .foregroundStyle(isMarked ? .white : isQuiet ? Tokens.Palette.placeholder : Tokens.Palette.ink)
                // Room for the dot only in a month that shows what is planned.
                if let count {
                    Circle()
                        .fill(isMarked ? .white : Tokens.Palette.dot)
                        .frame(width: 5, height: 5)
                        .opacity(count > 0 ? 1 : 0)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(isMarked ? Tokens.Palette.violet : .clear,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.day, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(isTooEarly || (count == 0 && !day.isInMonth))
        .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
        .accessibilityValue(count.map {
            $0 == 0 ? "Nothing scheduled" : "\($0) session\($0 == 1 ? "" : "s")"
        } ?? "")
        .accessibilityAddTraits(isMarked ? [.isSelected] : [])
    }
}
