import SwiftUI

/// The app's icons: Phosphor, under the MIT licence (`Resources/Licences.txt`).
///
/// Bundled drawings rather than SF Symbols, so an arrow in a box and the arrow
/// in the window are the same arrow. They take the colour of the words around
/// them, and VoiceOver never reads one: whatever carries an icon carries a
/// label too.
enum Icon: String, CaseIterable, Sendable {
    case caretDown = "CaretDown", caretLeft = "CaretLeft", caretRight = "CaretRight", arrowRight = "ArrowRight"
    case check = "Check", cross = "Cross", plus = "Plus", minus = "Minus"
    case more = "More", search = "Search", warning = "Warning"
    /// Opens something outside the app.
    case outside = "Outside"
    case trash = "Trash", reorder = "Reorder", file = "File", photo = "Photo"
    case crossCircle = "CrossCircle", checkCircle = "CheckCircle", play = "Play"
    case home = "Home", homeOn = "HomeOn", rubrics = "Rubrics", rubricsOn = "RubricsOn"
    case tools = "Tools", toolsOn = "ToolsOn", settings = "Settings", settingsOn = "SettingsOn"

    func image(_ size: CGFloat) -> some View {
        Image(decorative: "Icons/" + rawValue)
            .renderingMode(.template)
            .resizable()
            .frame(width: size, height: size)
    }
}

/// The small arrow at the end of a row that opens something.
struct RowArrow: View {
    var icon: Icon = .caretRight

    var body: some View {
        icon.image(18).foregroundStyle(Tokens.Palette.mark)
    }
}

/// A green tick: done, or good news.
struct DoneTick: View {
    var body: some View {
        Icon.check.image(20).foregroundStyle(Tokens.Palette.green)
    }
}

/// The ring at the side of something that can be chosen.
struct ChoiceMark: View {
    let isOn: Bool

    var body: some View {
        Group {
            if isOn {
                Icon.checkCircle.image(28).foregroundStyle(Tokens.Palette.violet)
            } else {
                Circle()
                    .strokeBorder(Tokens.Palette.mark, lineWidth: 1.5)
                    .frame(width: 24, height: 24)
            }
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
    }
}
