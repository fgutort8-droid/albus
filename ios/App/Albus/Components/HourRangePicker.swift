import SwiftUI

/// A from–until pair of whole hours, as the study windows are stored.
///
/// Until is always after from: moving from past it moves until along, so the
/// pair can never describe an empty or backwards window. 24 is midnight at the
/// end of the day.
struct HourRangePicker: View {
    @Binding var from: Int
    @Binding var until: Int
    /// Two white fields on the page, or two cream ones inside a white box.
    var isInBox = false

    /// The earliest a window may open, and the latest it may close.
    static let earliest = 5
    static let latest = 24

    var body: some View {
        HStack(spacing: 10) {
            hourMenu("From", selection: $from, hours: Array(Self.earliest...(Self.latest - 1)))
            hourMenu("Until", selection: $until, hours: Array((from + 1)...Self.latest))
        }
        .onChange(of: from) { _, newFrom in
            // Written only when it has to move. A weekend window still
            // following the school days changes `from` without the student
            // touching it, and a write here would save it as their own.
            let adjusted = Self.until(afterMoving: newFrom, until: until)
            if adjusted != until { until = adjusted }
        }
    }

    /// Until, kept at least an hour after a moved from.
    static func until(afterMoving from: Int, until: Int) -> Int {
        max(until, min(from + 1, latest))
    }

    /// "4 PM", or "16:00" on a phone set to 24-hour time. 24 reads as midnight.
    static func label(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour % 24, minute: 0, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func hourMenu(_ title: String, selection: Binding<Int>, hours: [Int]) -> some View {
        let value = Self.label(selection.wrappedValue)
        return MenuButton(options: hours.map { ($0, Self.label($0)) }, selection: selection, isNarrow: true) {
            if isInBox {
                HStack(spacing: 6) {
                    Text(title).style(.line).foregroundStyle(Tokens.Palette.grey)
                    Text(value).style(.bodyBold.digits).foregroundStyle(Tokens.Palette.ink)
                    Spacer(minLength: 0)
                    Icon.caretDown.image(16).foregroundStyle(Tokens.Palette.violetDeep)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)
                .frame(height: 46)
                .background(Tokens.Palette.page,
                            in: RoundedRectangle(cornerRadius: Tokens.Radius.day, style: .continuous))
            } else {
                Field(title) {
                    Text(value)
                        .style(.value.digits)
                        .foregroundStyle(Tokens.Palette.ink)
                } trailing: {
                    Icon.caretDown.image(18).foregroundStyle(Tokens.Palette.violetDeep)
                }
            }
        }
        // Combined, not ignored: the button inside is what a double tap opens.
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(value)")
        .accessibilityAddTraits(.isButton)
        .frame(maxWidth: .infinity)
    }
}
