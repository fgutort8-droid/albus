import SwiftUI
import AlbusCore

// Problems and empties, as one system with three weights.
//
// - `PageLine`: Albus worked around it and nothing is lost. A quiet sentence
//   beside the thing it is about.
// - `ProblemBox`: something about one part did not go through. An amber box
//   right where the problem is: what happened, what to do, one button.
// - A whole page, built by the screen itself: its window turns amber and Albus
//   looks worried (`WindowTone.amber`).
//
// Red is never used for any of them. It means deleting, and nothing else.

/// Something the student did or asked for did not go through, and they can
/// fix it. The title says what did not happen; the line says what is safe.
struct ProblemBox<Actions: View>: View {
    var title: String?
    var message: String?
    @ViewBuilder var actions: Actions

    init(title: String? = nil, message: String? = nil,
         @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.title = title
        self.message = message
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                if let title {
                    Balanced { Text(title).style(.boxTitle) }
                        .foregroundStyle(Tokens.Palette.ink)
                }
                if title != nil, let message {
                    Text(message).style(.line)
                        .foregroundStyle(Tokens.Palette.onAmber)
                } else if let message {
                    Balanced { Text(message).style(.body) }
                        .foregroundStyle(Tokens.Palette.ink)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)

            if Actions.self != EmptyView.self {
                HStack(spacing: 10) { actions }
            }
        }
        .box(.amber)
        .accessibilityElement(children: .contain)
        // In the flow of the page rather than a banner over it, so a student
        // using VoiceOver would otherwise never learn it appeared.
        .onAppear {
            let words = [title, message].compactMap { $0 }.joined(separator: ". ")
            AccessibilityNotification.Announcement(words).post()
        }
    }
}

extension ProblemBox where Actions == EmptyView {
    /// A message whose first sentence says what happened and whose rest says
    /// what to do: "You're offline. Connect to Wi-Fi, then try again."
    init(sentence: String) {
        guard let end = sentence.range(of: ". ") else {
            self.init(message: sentence)
            return
        }
        self.init(title: String(sentence[..<end.lowerBound]), message: String(sentence[end.upperBound...]))
    }
}

/// Nothing here, in one box: a title, at most a line, and one thing to do.
struct EmptyBox<Trailing: View>: View {
    let title: String
    var line: String?
    @ViewBuilder var trailing: Trailing

    init(_ title: String, line: String? = nil,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.line = line
        self.trailing = trailing()
    }

    var body: some View {
        RowBox(title, line: line, trailing: { trailing })
            .accessibilityElement(children: .contain)
    }
}

/// Albus is doing something that takes a moment, such as reading a photo.
struct WorkingLine: View {
    let text: String

    var body: some View {
        HStack(spacing: 9) {
            Spinner(size: 17)
            Text(text).style(.lineStrong)
        }
        .foregroundStyle(Tokens.Palette.grey)
        .frame(minHeight: Tokens.Space.touch)
        .accessibilityElement(children: .combine)
    }
}

/// Albus in a box, with what he has to say.
struct AlbusBox: View {
    let title: String
    var line: String?
    var mood: AlbusCactus.Mood = .busy
    var bloom: Double = 0
    var size: CGFloat = 48
    /// Smaller, for a sentence rather than a title.
    var titleStyle: Tokens.TextStyle = .boxTitle

    var body: some View {
        HStack(spacing: 16) {
            AlbusCactus(size: size, mood: mood, bloom: bloom)
                .accessibilityHidden(true)
            BoxWords(title: title, line: line, titleStyle: titleStyle)
        }
        .box()
        .accessibilityElement(children: .combine)
    }
}

/// A list or filter with nothing in it: one line on the page itself, not a
/// whole empty screen.
struct NothingHere: View {
    let title: String
    var line: String?
    /// A tick for good news, such as nothing overdue.
    var isGoodNews = false
    var linkTitle: String?
    var link: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if isGoodNews { DoneTick().padding(.top, 1) }
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .style(.boxTitle)
                    .foregroundStyle(Tokens.Palette.ink)
                if let line {
                    Text(line)
                        .style(.line)
                        .foregroundStyle(Tokens.Palette.grey)
                        .padding(.top, 3)
                }
                if let linkTitle {
                    TextLink(linkTitle, action: link)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.Space.inside)
        .padding(.top, 16)
        .accessibilityElement(children: .contain)
    }
}

/// A failure that belongs to the button just above it, inside the same white
/// box: a tap that did not reach the server.
struct InnerProblem: View {
    let message: String

    var body: some View {
        HStack(spacing: 10) {
            Icon.warning.image(20)
            Text(message)
                .style(.lineStrong)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(Tokens.Palette.ink)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Tokens.Palette.amberBox,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.day, style: .continuous))
        .accessibilityElement(children: .combine)
        .onAppear { AccessibilityNotification.Announcement(message).post() }
    }
}
