import SwiftUI
import UIKit

// Things that open on top of a page: a question, a menu, a small panel.
//
// Each is a clear full-screen cover with its own dim, so it sits above the tab
// bar and above any sheet, and nothing under it can be tapped. The cover itself
// never moves; the box inside does.

/// Closes the cover, then does what was chosen.
///
/// The choice runs only once the cover is gone. It often opens something else,
/// or closes the page underneath, and iOS drops a presentation asked for while
/// another is still leaving.
@MainActor
struct OverlayCloser {
    fileprivate let close: (_ then: (@MainActor () -> Void)?) -> Void

    func callAsFunction(then action: (@MainActor () -> Void)? = nil) { close(action) }
}

private struct OverlayCover<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    let dim: Color
    @ViewBuilder let panel: (_ isShown: Bool, _ close: OverlayCloser) -> Panel

    @State private var isCovering = false
    @State private var chosen: (@MainActor () -> Void)?

    func body(content: Content) -> some View {
        content
            .onChange(of: isPresented, initial: true) { _, wanted in
                guard wanted != isCovering else { return }
                if wanted { Device.hideKeyboard() }
                cover(wanted)
            }
            .fullScreenCover(isPresented: $isCovering, onDismiss: {
                isPresented = false
                let action = chosen
                chosen = nil
                action?()
            }) {
                OverlayStage(dim: dim, panel: panel) { action in
                    chosen = action
                    cover(false)
                }
                .presentationBackground(.clear)
            }
    }

    private func cover(_ on: Bool) {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { isCovering = on }
    }
}

private struct OverlayStage<Panel: View>: View {
    let dim: Color
    @ViewBuilder let panel: (_ isShown: Bool, _ close: OverlayCloser) -> Panel
    let onClosed: (_ then: (@MainActor () -> Void)?) -> Void

    @State private var isShown = false
    @State private var isLeaving = false

    private func close(_ action: (@MainActor () -> Void)?) {
        guard !isLeaving else { return }
        isLeaving = true
        withAnimation(Tokens.Motion.quick) {
            isShown = false
        } completion: {
            onClosed(action)
        }
    }

    var body: some View {
        ZStack {
            dim
                .opacity(isShown ? 1 : 0)
                .contentShape(Rectangle())
                .onTapGesture { close(nil) }
                // The way out of a list or a wheel, read after what it closes.
                .accessibilityElement()
                .accessibilityLabel("Dismiss")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { close(nil) }
                .accessibilitySortPriority(-1)
            panel(isShown, OverlayCloser(close: close))
        }
        .ignoresSafeArea()
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close(nil) }
        .onAppear { withAnimation(Tokens.Motion.sheet) { isShown = true } }
    }
}

// MARK: - A question

/// One answer to a question.
struct DialogChoice: Identifiable {
    let title: String
    var kind: AlbusButton.Kind = .main
    var identifier: String?
    var action: @MainActor () -> Void = {}

    var id: String { title }

    /// The way out. Always last, in plain words.
    static func cancel(_ title: String = "Cancel") -> DialogChoice {
        DialogChoice(title: title, kind: .word)
    }
}

extension View {
    /// A question with full-width answers, at the bottom of the screen where a
    /// thumb is. Red only when it deletes. Tapping outside is the same as the
    /// last answer.
    func question(_ title: String, message: String, isPresented: Binding<Bool>,
                  choices: [DialogChoice]) -> some View {
        modifier(OverlayCover(isPresented: isPresented, dim: Tokens.Palette.dim) { isShown, close in
            QuestionBox(title: title, message: message, choices: choices, close: close)
                .offset(y: isShown ? 0 : 40)
                .opacity(isShown ? 1 : 0)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.horizontal, Tokens.Space.edge)
                .padding(.top, 70)
                .padding(.bottom, 24)
        })
    }
}

private struct QuestionBox: View {
    let title: String
    let message: String
    let choices: [DialogChoice]
    let close: OverlayCloser

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // A question can quote a name of any length; its answers must stay
            // on the screen, so then the words scroll.
            ViewThatFits(in: .vertical) {
                words
                ScrollView { words }
            }
            .padding(.bottom, 20)

            VStack(spacing: 10) {
                ForEach(choices) { choice in
                    AlbusButton(title: choice.title, kind: choice.kind) { close(then: choice.action) }
                        .accessibilityIdentifier(choice.identifier ?? "")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 24)
        .padding(.bottom, 18)
        .background(Tokens.Palette.box,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.dialog, style: .continuous))
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            Balanced { Text(title).style(.section) }
                .foregroundStyle(Tokens.Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Balanced { Text(message).style(.body) }
                .foregroundStyle(Tokens.Palette.grey)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
    }
}

// MARK: - Something that opens beside what was tapped

/// A button that opens a small panel next to itself.
struct AnchoredButton<Label: View, Panel: View>: View {
    /// The panel's own size, which decides whether it opens below or above.
    /// A narrow phone makes it narrower.
    let panelSize: CGSize
    @ViewBuilder let label: Label
    @ViewBuilder let panel: (OverlayCloser) -> Panel

    @State private var isOpen = false
    @State private var anchor = Anchor()

    var body: some View {
        Button(action: open) { label.contentShape(Rectangle()) }
            .buttonStyle(PressStyle())
            .background(AnchorView(anchor: anchor).accessibilityHidden(true))
            .modifier(OverlayCover(isPresented: $isOpen, dim: Tokens.Palette.dimLight) { isShown, close in
                GeometryReader { screen in
                    let width = min(panelSize.width, screen.size.width - Tokens.Space.edge * 2)
                    let place = place(in: screen.size, width: width)
                    panel(close)
                        .frame(width: width, height: panelSize.height)
                        .background(Tokens.Palette.box,
                                    in: RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
                        .scaleEffect(isShown ? 1 : 0.96, anchor: place.isAbove ? .bottom : .top)
                        .opacity(isShown ? 1 : 0)
                        .offset(x: place.origin.x, y: place.origin.y)
                }
            })
    }

    private func open() {
        // Read at the tap, in the window's own coordinates: the button may be
        // in a sheet or halfway down a scrolled page.
        let isTyping = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .contains { $0.firstResponder != nil }
        Device.hideKeyboard()
        guard isTyping else {
            anchor.remember()
            isOpen = true
            return
        }
        Task {
            // The page slides back down as the keyboard leaves.
            try? await Task.sleep(for: .milliseconds(320))
            anchor.remember()
            isOpen = true
        }
    }

    private func place(in screen: CGSize, width: CGFloat) -> (origin: CGPoint, isAbove: Bool) {
        let edge = Tokens.Space.edge
        let frame = anchor.tapped
        let roomBelow = screen.height - frame.maxY - 6 - 40
        let isAbove = roomBelow < panelSize.height && frame.minY - 6 - 60 > roomBelow
        let y = isAbove ? frame.minY - 6 - panelSize.height : frame.maxY + 6
        let isRight = frame.midX > screen.width / 2
        let x = isRight ? frame.maxX - width : frame.minX
        return (CGPoint(x: min(max(edge, x), max(edge, screen.width - edge - width)),
                        y: min(max(60, y), max(60, screen.height - 40 - panelSize.height))), isAbove)
    }
}

/// Remembers the view under a button, so its place on the screen can be asked
/// for when it is needed.
@MainActor
final class Anchor {
    fileprivate weak var view: UIView?
    /// Where it was when it was tapped. Kept here rather than in the view's
    /// own state: the cover is built from what the view knew before the tap.
    private(set) var tapped = CGRect.zero

    func remember() { tapped = view.map { $0.convert($0.bounds, to: nil) } ?? .zero }
}

private struct AnchorView: UIViewRepresentable {
    let anchor: Anchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) { anchor.view = view }
}

private extension UIView {
    /// The view being typed in, when there is one.
    var firstResponder: UIView? {
        if isFirstResponder { return self }
        for view in subviews { if let found = view.firstResponder { return found } }
        return nil
    }
}

// MARK: - A menu

struct MenuRow: Identifiable {
    let id: Int
    let title: String
    var icon: Icon?
    var isDestructive = false
    var isChosen = false
    let action: @MainActor () -> Void
}

/// A button that opens a white menu: 44-point rows, the chosen one pale violet
/// with a tick. A long list scrolls inside it, opened at what is chosen.
struct MenuButton<Label: View>: View {
    let rows: [MenuRow]
    /// A list of times needs less room than a list of names.
    var isNarrow = false
    @ViewBuilder let label: Label

    private static var rowHeight: CGFloat { 44 }
    private static var mostHeight: CGFloat { 364 }

    private var size: CGSize {
        let widths: [CGFloat] = rows.map { row in
            let icon: CGFloat = row.icon == nil ? 0 : 29
            let check: CGFloat = row.isChosen ? 28 : 0
            return Tokens.TextStyle.bodyBold.width(of: row.title) + icon + check
        }
        let least: CGFloat = isNarrow ? 182 : 232
        let wanted: CGFloat = (widths.max() ?? 0) + 64
        let height: CGFloat = CGFloat(rows.count) * Self.rowHeight + 12
        return CGSize(width: min(max(least, wanted), 330), height: min(height, Self.mostHeight))
    }

    var body: some View {
        AnchoredButton(panelSize: size) {
            label
        } panel: { close in
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            MenuRowView(row: row) { close(then: row.action) }
                                .frame(height: Self.rowHeight)
                        }
                    }
                    .padding(6)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onAppear {
                    guard let chosen = rows.first(where: \.isChosen) else { return }
                    reader.scrollTo(chosen.id, anchor: .center)
                }
            }
        }
    }
}

private struct MenuRowView: View {
    let row: MenuRow
    let action: () -> Void

    private var ink: Color {
        row.isDestructive ? Tokens.Palette.red : row.isChosen ? Tokens.Palette.violetDeep : Tokens.Palette.ink
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let icon = row.icon { icon.image(19) }
                Text(row.title)
                    .style(row.isChosen ? .bodyBold : row.isDestructive ? .bodyStrong : .body)
                    .lineLimit(1)
                    // Rubrics are often named alike and differ at the end.
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                if row.isChosen { Icon.check.image(18) }
            }
            .foregroundStyle(ink)
            .padding(.horizontal, 14)
            .frame(maxHeight: .infinity)
            .background(row.isChosen ? Tokens.Palette.wash : .clear,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(row.isChosen ? [.isSelected] : [])
    }
}

extension MenuButton {
    /// Picks one of `options`.
    init<Value: Hashable>(options: [(value: Value, title: String)], selection: Binding<Value>,
                          isNarrow: Bool = false, @ViewBuilder label: () -> Label) {
        self.init(rows: options.enumerated().map { index, option in
            MenuRow(id: index, title: option.title, isChosen: option.value == selection.wrappedValue) {
                selection.wrappedValue = option.value
            }
        }, isNarrow: isNarrow, label: label)
    }
}
