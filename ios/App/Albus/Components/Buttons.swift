import SwiftUI

/// Every button with a shape.
///
/// One filled violet button per screen (white when it sits in the violet
/// window); every other one is pale violet, or plain violet words. Red is for
/// deleting and nothing else.
struct AlbusButton: View {
    enum Kind {
        case main, white, soft, red
        /// Plain words: the way out beside a filled button.
        case word, wordRed
        /// The same two on the night window.
        case dusk, wordNight
    }

    let title: String
    var kind: Kind = .main
    var icon: Icon?
    var isSmall = false
    /// Half of a pair, side by side in one box.
    var isHalf = false
    /// As wide as its words, instead of the width it is offered.
    var hugs = false
    var isEnabled = true
    /// What it was asked to do is still going on: a ring turns beside the
    /// words, and a second tap does nothing.
    var isBusy = false
    let action: () -> Void

    private var height: CGFloat { isSmall ? 46 : isHalf ? 48 : 52 }
    private var isWord: Bool { kind == .word || kind == .wordRed || kind == .wordNight }

    private var fill: Color {
        if isBusy { return kind == .red ? Tokens.Palette.redBox : Tokens.Palette.wash }
        guard isEnabled || isWord else { return Tokens.Palette.off }
        switch kind {
        case .main: return Tokens.Palette.violet
        case .white: return Tokens.Palette.box
        case .soft: return Tokens.Palette.wash
        case .red: return Tokens.Palette.redBox
        case .dusk: return Tokens.Palette.nightButton
        case .word, .wordRed, .wordNight: return .clear
        }
    }

    private var ink: Color {
        if isBusy { return kind == .red ? Tokens.Palette.red : Tokens.Palette.violetDeep }
        guard isEnabled else { return isWord ? Tokens.Palette.placeholder : Tokens.Palette.onOff }
        switch kind {
        case .main, .dusk: return .white
        case .white, .soft, .word: return Tokens.Palette.violetDeep
        case .red, .wordRed: return Tokens.Palette.red
        case .wordNight: return Tokens.Palette.onNight
        }
    }

    /// Where a narrow phone has less room than the button would like, it gives
    /// up some of the space at its ends before its words get any smaller.
    nonisolated static let mostGiven: CGFloat = 12
    private var canGive: Bool { hugs && !isSmall && !isHalf }
    @ViewBuilder private var give: some View {
        if canGive {
            Color.clear.frame(minWidth: 0, idealWidth: Self.mostGiven, maxWidth: Self.mostGiven, maxHeight: 1)
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                give
                HStack(spacing: 8) {
                    if isBusy {
                        Spinner()
                    } else if let icon {
                        icon.image(isSmall ? 15 : 17)
                    }
                    Text(title)
                        .style(isSmall || isHalf ? .buttonSmall : .button)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .layoutPriority(1)
                give
            }
            .foregroundStyle(ink)
            .padding(.horizontal, isHalf ? 8 : isSmall ? 18 : canGive ? 28 - Self.mostGiven : 28)
            .frame(maxWidth: hugs ? nil : .infinity)
            .frame(height: height)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .disabled(!isEnabled || isBusy)
    }
}

/// Dips a little under the finger, so a tap is felt before it does anything.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(Tokens.Motion.quick, value: configuration.isPressed)
    }
}

/// Violet words that do something, inside a line or at the end of a row.
struct TextLink: View {
    let title: String
    var color: Color = Tokens.Palette.violetDeep
    var style: Tokens.TextStyle = .lineStrong
    var isEnabled = true
    let action: () -> Void

    init(_ title: String, color: Color = Tokens.Palette.violetDeep,
         style: Tokens.TextStyle = .lineStrong, isEnabled: Bool = true,
         action: @escaping () -> Void) {
        self.title = title
        self.color = color
        self.style = style
        self.isEnabled = isEnabled
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .style(style)
                .foregroundStyle(isEnabled ? color : Tokens.Palette.grey)
                .frame(minHeight: Tokens.Space.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(!isEnabled)
    }
}

/// An icon that does something. The drawing is small, the tap area is not.
struct IconTap: View {
    let icon: Icon
    var size: CGFloat = 23
    /// What VoiceOver says, since the drawing says nothing.
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            icon.image(size)
                .frame(width: Tokens.Space.touch, height: Tokens.Space.touch)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

/// A small ring that turns while something is under way.
///
/// Driven by the clock rather than an `onAppear` animation, so it keeps going
/// when a lazy container recreates it. With Reduce Motion on it holds still;
/// the words beside it still say what is happening.
struct Spinner: View {
    var size: CGFloat = 22
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { timeline in
            let turn = timeline.date.timeIntervalSinceReferenceDate
                .truncatingRemainder(dividingBy: 0.9) / 0.9
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(.foreground, style: StrokeStyle(lineWidth: size * 0.136, lineCap: .round))
                .padding(size * 0.068)
                .rotationEffect(.degrees(reduceMotion ? 0 : turn * 360))
        }
        .frame(width: size, height: size)
        .opacity(0.9)
        .accessibilityHidden(true)
    }
}
