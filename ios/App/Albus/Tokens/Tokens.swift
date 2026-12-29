import SwiftUI
import UIKit

/// Every colour, size and curve in the app, defined once.
///
/// The look is "Windowsill, with boxes" (December 2026): a bright window at the
/// top of each page with a ledge under it, and everything a student can use in
/// white boxes below. The rules and the reasons are in the redesign folder's
/// `design-system.md`. A hardcoded hex in a card is how a palette change
/// becomes a nine-file edit, so views must never name a colour.
public enum Tokens {

    // MARK: - Colour

    public enum Palette {
        /// The window, the main button and the chosen day.
        public static let violet = Color(hex: 0x7C3AED)
        /// Violet words and icons on white or cream. One step darker than the
        /// window, so small text keeps its contrast.
        public static let violetDeep = Color(hex: 0x6D28D9)
        /// The ledge under the window.
        public static let violetLedge = Color(hex: 0x5B21B6)
        /// The half-round light behind Albus.
        public static let violetLight = Color(hex: 0x8F55F0)
        /// Second buttons, and the chosen part of a row of choices.
        public static let wash = Color(hex: 0xEFEAFE)
        /// The second line on a wash box.
        public static let onWash = Color(hex: 0x575066)
        /// The second line in the violet window.
        public static let onViolet = Color(hex: 0xEDE9FE)

        public static let ink = Color(hex: 0x1B1726)
        /// The second line, and labels.
        public static let grey = Color(hex: 0x655E50)
        /// Example text in an empty field. 5.5 to 1 on white, 4.7 on amber.
        public static let placeholder = Color(hex: 0x70685A)
        /// Small arrows and empty rings: shapes, never words.
        public static let mark = Color(hex: 0x8E8678)

        public static let page = Color(hex: 0xF7F2EA)
        public static let box = Color.white
        /// Hairlines, slider tracks and loading shapes.
        public static let line = Color(hex: 0xECE5D9)
        /// A button that cannot be pressed yet, still readable at 4.6 to 1.
        public static let off = Color(hex: 0xE9E2D6)
        public static let onOff = Color(hex: 0x6B6356)
        /// The dots under planned days.
        public static let dot = Color(hex: 0xA78BFA)

        /// Something needs the student.
        public static let amber = Color(hex: 0xFAD58C)
        public static let amberLedge = Color(hex: 0xDE9F35)
        public static let amberBox = Color(hex: 0xFDEBC6)
        public static let onAmber = Color(hex: 0x5B4C2C)

        /// Deleting, and nothing else.
        public static let red = Color(hex: 0xB83232)
        public static let redBox = Color(hex: 0xFBE3E1)
        public static let redFill = Color(hex: 0xC93B3B)

        /// Done.
        public static let green = Color(hex: 0x2B7A47)
        /// Good news in a box.
        public static let greenBox = Color(hex: 0xDDF1E6)
        public static let leaf = Color(hex: 0x3FA864)
        /// A leaf whose step is still to do.
        public static let leafFaint = Color(hex: 0xE3DACB)

        /// A pot whose task has no subject, and its rim.
        public static let pot = Color(hex: 0xCFC6B6)
        public static let potRim = Color(hex: 0xBDB3A1)
        /// Behind Albus in a notification's picture.
        public static let picture = Color(hex: 0xE8DFFD)

        /// Focus Mode, the plans page and the moment a plan is switched on.
        public static let night = Color(hex: 0x2A1657)
        /// One word picked out of a title on night.
        public static let nightAccent = Color(hex: 0xC4B5FD)
        public static let nightLight = Color(hex: 0x3B2273)
        public static let nightButton = Color(hex: 0x44297F)
        public static let nightTrack = Color(hex: 0x4A3185)
        public static let nightFill = Color(hex: 0xB79CF8)
        public static let onNight = Color(hex: 0xD9CFF2)

        /// Behind a sheet, a question or a menu.
        public static let dim = Color(hex: 0x1B1726).opacity(0.42)
        public static let dimLight = Color(hex: 0x1B1726).opacity(0.16)
        /// The second line on the dark message bar.
        public static let onInk = Color(hex: 0xD9D3E6)
    }

    /// Subject colour is a property of the course, never of the card that shows
    /// it. HIST is red on every screen; a view maps the enum and never picks.
    ///
    /// Each colour comes as a set: the pot its plants stand in, and the window
    /// of its own tasks. Blue and pink extend the set for students with more
    /// than four courses.
    public enum SubjectColor: String, CaseIterable, Sendable, Codable {
        case violet, red, amber, green, blue, pink

        /// The pot.
        public var color: Color {
            switch self {
            case .violet: Color(hex: 0x7C3AED)
            case .red:    Color(hex: 0xE45757)
            case .amber:  Color(hex: 0xF4B340)
            case .green:  Color(hex: 0x4FBF9F)
            case .blue:   Color(hex: 0x5B8DEF)
            case .pink:   Color(hex: 0xD98CB3)
            }
        }

        /// The pot's rim, one step darker.
        public var rim: Color {
            switch self {
            case .violet: Color(hex: 0x6D28D9)
            case .red:    Color(hex: 0xD04B4B)
            case .amber:  Color(hex: 0xE0A032)
            case .green:  Color(hex: 0x3FAA8B)
            case .blue:   Color(hex: 0x4A7BE0)
            case .pink:   Color(hex: 0xC7749F)
            }
        }

        public var window: Color {
            switch self {
            case .violet: Color(hex: 0xDDD0FC)
            case .red:    Color(hex: 0xF9D2CF)
            case .amber:  Color(hex: 0xFCE7BC)
            case .green:  Color(hex: 0xC9EBDF)
            case .blue:   Color(hex: 0xD5E3FD)
            case .pink:   Color(hex: 0xF7DCE9)
            }
        }

        public var ledge: Color {
            switch self {
            case .violet: Color(hex: 0x6D28D9)
            case .red:    Color(hex: 0xC94545)
            case .amber:  Color(hex: 0xDB9A28)
            case .green:  Color(hex: 0x3AA486)
            case .blue:   Color(hex: 0x4A7BE0)
            case .pink:   Color(hex: 0xC0699A)
            }
        }

        public var light: Color {
            switch self {
            case .violet: Color(hex: 0xEDE6FE)
            case .red:    Color(hex: 0xFBE3E1)
            case .amber:  Color(hex: 0xFEF3DC)
            case .green:  Color(hex: 0xE2F5EE)
            case .blue:   Color(hex: 0xE6EEFE)
            case .pink:   Color(hex: 0xFBEAF2)
            }
        }
    }

    // MARK: - Type

    /// Two typefaces: Gabarito for titles, Figtree for everything else. Both
    /// are bundled (`Resources/Fonts`), and the sizes are fixed, as the app's
    /// always have been. Sentence case everywhere; no small capitals.
    ///
    /// A style is a size with its line height, because the two were chosen
    /// together: use `Text(…).style(.body)` rather than `.font(…)`, which would
    /// leave the lines as tight as the font file has them.
    public struct TextStyle: Sendable {
        let face: String
        let size: CGFloat
        /// As a multiple of the size. Both faces set 1.2 on their own.
        let lineHeight: CGFloat
        var tracking: CGFloat = 0
        var tabularDigits = false

        var font: Font {
            let font = Font.custom(face, fixedSize: size)
            return tabularDigits ? font.monospacedDigit() : font
        }
        /// For measuring a line before it is drawn.
        var uiFont: UIFont { UIFont(name: face, size: size) ?? .systemFont(ofSize: size) }
        /// Added between lines, and shared out above and below, so one line is
        /// exactly as tall as a line of a paragraph.
        var extraLeading: CGFloat { max(0, size * (lineHeight - 1.2)) }

        /// The width of `text` on one line.
        func width(of text: String) -> CGFloat {
            (text as NSString).size(withAttributes: [.font: uiFont, .kern: tracking]).width.rounded(.up)
        }

        private static func title(_ size: CGFloat) -> TextStyle {
            TextStyle(face: "Gabarito-SemiBold", size: size, lineHeight: 1.2, tracking: size * -0.008)
        }
        private static func text(_ size: CGFloat, _ weight: Weight, _ lineHeight: CGFloat = 1.4) -> TextStyle {
            TextStyle(face: weight.rawValue, size: size, lineHeight: lineHeight)
        }
        private enum Weight: String {
            case medium = "Figtree-Medium", semibold = "Figtree-SemiBold", bold = "Figtree-Bold"
        }

        // Titles
        /// The few words on a page that is mostly Albus: signing in, a plan
        /// that is ready, a plan switched on.
        static func big(_ size: CGFloat) -> TextStyle {
            TextStyle(face: "Gabarito-SemiBold", size: size, lineHeight: 1.2, tracking: size * -0.012)
        }
        static let bigLine = text(17, .medium)
        /// The page's title in its window.
        static let windowTitle = title(30)
        /// The same for a title longer than about 23 letters.
        static let windowTitleLong = title(26)
        static let sheetTitle = title(25)
        static let section = title(21)
        static let boxTitle = title(19)
        static let slimTitle = title(18)
        /// The greeting in the window's top row.
        static let greeting = TextStyle(face: "Gabarito-Medium", size: 18, lineHeight: 1.2)
        /// A day in the week or month.
        static let day = title(19)
        static let monthDay = title(18)
        /// A step's number.
        static let number = title(17)
        /// The one big number on a page: a mark, the timer.
        static func figure(_ size: CGFloat) -> TextStyle {
            TextStyle(face: "Gabarito-SemiBold", size: size, lineHeight: 1.2, tracking: size * -0.02,
                      tabularDigits: true)
        }

        // Words
        static let button = text(17, .bold, 1.2)
        static let buttonSmall = text(16, .bold, 1.2)
        /// What a field holds.
        static let value = text(17, .semibold, 1.35)
        static let body = text(16, .medium)
        static let bodyStrong = text(16, .semibold)
        static let bodyBold = text(16, .bold)
        /// Feedback that runs to paragraphs.
        static let reading = text(16, .medium, 1.5)
        /// The grey second line.
        static let line = text(15, .medium)
        static let lineStrong = text(15, .semibold)
        static let lineBold = text(15, .bold)
        static let label = text(14, .medium, 1.3)
        /// The names under the tab bar's icons, and the days of the week.
        static let small = text(13, .medium, 1.2)
        static let tab = text(12, .medium, 1.2)
        static let tabOn = text(12, .bold, 1.2)

        /// The same style with digits that do not jitter as they change.
        var digits: TextStyle {
            var copy = self
            copy.tabularDigits = true
            return copy
        }
    }

    // MARK: - Layout

    /// Empty space does the grouping: words start 32 points from the edge,
    /// boxes 14 from it with 18 inside, 14 between boxes and 30 between groups.
    public enum Space {
        /// From the edge of the screen to a box.
        public static let edge: CGFloat = 14
        /// From the edge of a box to its words.
        public static let inside: CGFloat = 18
        /// From the edge of the screen to words outside a box.
        public static let words: CGFloat = 32
        public static let betweenBoxes: CGFloat = 14
        public static let betweenGroups: CGFloat = 30
        /// The tab bar above the home indicator. Content scrolls under it, so
        /// this is applied once in the shell and never by a screen.
        public static let tabBar: CGFloat = 52
        /// Anything that can be tapped is at least this tall.
        public static let touch: CGFloat = 44
    }

    public enum Radius {
        public static let box: CGFloat = 24
        public static let field: CGFloat = 22
        /// The chosen part of a row of choices.
        public static let choice: CGFloat = 20
        /// A row in a menu, a part of a grid of choices.
        public static let row: CGFloat = 18
        public static let day: CGFloat = 16
        /// A small cream box inside a white one.
        public static let inner: CGFloat = 14
        public static let sheet: CGFloat = 36
        public static let dialog: CGFloat = 32
    }

    public enum Motion {
        public static let sheet = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.28)
        public static let quick = Animation.easeOut(duration: 0.18)
    }
}

extension View {
    /// The one way text gets its face, size and line height.
    func style(_ style: Tokens.TextStyle) -> some View {
        font(style.font)
            .tracking(style.tracking)
            .lineSpacing(style.extraLeading)
            .padding(.vertical, style.extraLeading / 2)
    }
}

extension Color {
    /// Hex literals keep the token file legible against the design exports.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}
