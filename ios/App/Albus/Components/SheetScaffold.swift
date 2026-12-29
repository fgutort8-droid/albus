import SwiftUI

/// The chrome every Albus sheet shares: cream paper with 36-point corners, the
/// title at the left, a cross or "Done" at the right, white boxes below, and
/// one main button in a white bar at the bottom.
///
/// A new sheet should build on this rather than reach for `Form` or a
/// navigation bar.
struct AlbusSheet<Content: View, Foot: View>: View {
    let title: String
    var close: SheetClose = .none
    /// Set here and never by a caller on top of this view: two declarations
    /// reaching one sheet leave it undefined which one wins, and once left a
    /// sheet that would not take touches.
    var detents: Set<PresentationDetent> = [.large]
    /// What the button below did not manage to do.
    var problem: ProblemBox<EmptyView>?
    @ViewBuilder var content: Content
    @ViewBuilder var foot: Foot

    init(_ title: String, close: SheetClose = .none, detents: Set<PresentationDetent> = [.large],
         problem: ProblemBox<EmptyView>? = nil,
         @ViewBuilder content: () -> Content,
         @ViewBuilder foot: () -> Foot = { EmptyView() }) {
        self.title = title
        self.close = close
        self.detents = detents
        self.problem = problem
        self.content = content()
        self.foot = foot()
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetTop(title: title, close: close)
            ScrollView {
                VStack(alignment: .leading, spacing: Tokens.Space.betweenBoxes) {
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Tokens.Space.edge)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
        }
        .aboveFoot(problem)
        .footBar { foot }
        .sheetPaper(detents: detents)
    }
}

extension View {
    /// The paper itself, for a sheet that lays out its own insides.
    func sheetPaper(_ color: Color = Tokens.Palette.page,
                    detents: Set<PresentationDetent> = [.large]) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(color.ignoresSafeArea())
            .presentationBackground(color)
            .presentationDragIndicator(.hidden)
            .presentationCornerRadius(Tokens.Radius.sheet)
            .presentationDetents(detents)
            .statusBar(isLight: true)
    }
}

/// A sheet's way out.
enum SheetClose {
    case cross(() -> Void)
    case done(() -> Void)
    /// The sheet's own swipe is enough, or it must be answered.
    case none
}

/// A sheet's title with its way out.
struct SheetTop: View {
    let title: String
    let close: SheetClose

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .style(.sheetTitle)
                .foregroundStyle(Tokens.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            switch close {
            case .cross(let action):
                IconTap(icon: .cross, label: "Close", action: action)
                    .foregroundStyle(Tokens.Palette.ink)
            case .done(let action):
                TextLink("Done", style: .bodyBold, action: action)
                    .padding(.trailing, 13)
            case .none:
                EmptyView()
            }
        }
        .frame(minHeight: Tokens.Space.touch)
        .padding(.top, 16)
        .padding(.leading, 32)
        .padding(.trailing, 18)
    }
}

extension View {
    /// Keeps a problem right above the button it is about, where the student is
    /// already looking. Goes before `footBar`.
    func aboveFoot(_ problem: ProblemBox<EmptyView>?) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if let problem {
                problem
                    .padding(.horizontal, Tokens.Space.edge)
                    .padding(.bottom, 14)
                    .background(Tokens.Palette.page)
            }
        }
    }

    /// The white bar at the bottom of a sheet or a page with one thing to do.
    ///
    /// It rises with the keyboard, so the main button is never behind it.
    func footBar<Foot: View>(@ViewBuilder _ foot: () -> Foot) -> some View {
        modifier(FootBar(foot: foot()))
    }
}

private struct FootBar<Foot: View>: ViewModifier {
    let foot: Foot
    @State private var isTyping = false
    /// Measured by SwiftUI, never read from the window: on iOS 26 a `body` that
    /// reads a `UIWindow`'s insets stops being updated, and the button in this
    /// bar would keep the state it was first drawn in.
    @State private var hasHomeIndicator = true

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if Foot.self != EmptyView.self {
                    VStack(spacing: 0) { foot }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 24)
                        .padding(.top, 16)
                        // The home indicator's own space is enough under it,
                        // until the keyboard takes that away.
                        .padding(.bottom, isTyping || !hasHomeIndicator ? 14 : 0)
                        .background {
                            Tokens.Palette.box
                                .overlay(alignment: .top) { Tokens.Palette.line.frame(height: 1) }
                                .ignoresSafeArea(edges: .bottom)
                        }
                        .onGeometryChange(for: Bool.self) { $0.safeAreaInsets.bottom > 0 } action: {
                            hasHomeIndicator = $0
                        }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isTyping = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isTyping = false
            }
    }
}

/// A small centred sentence under the button in a foot bar.
struct FootNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .style(.label)
            .foregroundStyle(Tokens.Palette.grey)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.top, 10)
    }
}
