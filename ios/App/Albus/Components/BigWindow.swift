import SwiftUI

/// A tall window with few words and a big Albus: signing in, the first plan,
/// and nothing else to look at.
///
/// It takes the height it is given. On a small phone Albus gets smaller, and
/// the words never do.
struct BigWindow: View {
    var title: String?
    var titleSize: CGFloat = 40
    var line: String?
    /// How wide Albus is when there is room; without one, only the light shows.
    var figure: CGFloat?
    var light: CGFloat = 360
    var isWorried = false
    var bloom: Double = 0
    /// Between the clock, or the top of the sheet, and the title.
    var topSpace: CGFloat = 20
    /// A sheet's cross, beside the title.
    var close: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                if let title {
                    Balanced {
                        Text(title)
                            .style(.big(titleSize))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityAddTraits(.isHeader)
                }
                if let line {
                    Balanced(most: 290) {
                        Text(line)
                            .style(.bigLine)
                            .foregroundStyle(Tokens.Palette.onViolet)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, topSpace)
            .padding(.leading, 32)
            .padding(.trailing, close == nil ? 32 : 70)

            if let figure {
                BigAlbus(width: figure) { AlbusCactus(size: $0, mood: .busy, isWorried: isWorried, bloom: bloom) }
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .overlay(alignment: .topTrailing) {
            if let close {
                IconTap(icon: .cross, label: "Close", action: close)
                    .foregroundStyle(.white)
                    .padding(.top, 16)
                    .padding(.trailing, 18)
            }
        }
        .background { BigWindowPaper(light: light) }
    }
}

/// Albus on the ledge of a tall window, as wide as asked when there is room
/// for him under the words, and smaller when there is not.
struct BigAlbus<Figure: View>: View {
    let width: CGFloat
    @ViewBuilder let albus: (CGFloat) -> Figure

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach([1, 0.85, 0.7, 0.55, 0.4, 0.3], id: \.self) { share in
                albus(width * share).padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        // The pot stands on the ledge, whose artwork ends a little early.
        .padding(.bottom, 8.5 - width / 30)
        .accessibilityHidden(true)
    }
}

/// Behind a tall window: violet, the half-round light, and the ledge.
struct BigWindowPaper: View {
    let light: CGFloat

    var body: some View {
        ZStack(alignment: .bottom) {
            Tokens.Palette.violet
            Circle()
                .fill(Tokens.Palette.violetLight)
                .frame(width: light, height: light)
                .offset(y: light / 2 - WindowLayout.ledge)
            Tokens.Palette.violetLedge.frame(height: WindowLayout.ledge)
        }
        // On a small phone the light is taller than its window; without the
        // zeros it would push the ledge down.
        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .bottom)
        .clipped()
        // Up behind the clock, and further, for when the page is pulled down.
        .background(alignment: .bottom) { Tokens.Palette.violet.padding(.top, -900) }
        .accessibilityHidden(true)
    }
}

/// A whole violet page: the window, and one thing under its ledge.
struct VioletPage<Low: View>: View {
    let window: BigWindow
    @ViewBuilder let low: Low

    var body: some View {
        GeometryReader { page in
            let whole = page.size.height + page.safeAreaInsets.top + page.safeAreaInsets.bottom
            VStack(spacing: 0) {
                // The ledge sits three quarters of the way down.
                window.frame(height: whole * 0.744 - page.safeAreaInsets.top)
                Spacer(minLength: 0)
                low
                    .padding(.horizontal, 32)
                    .padding(.bottom, page.safeAreaInsets.bottom == 0 ? 24 : 18)
            }
        }
        .background(Tokens.Palette.violet.ignoresSafeArea())
        .statusBar(isLight: true)
    }
}

/// What shows for the moment between the launch screen and the app: the same
/// violet, with the empty windowsill.
struct LaunchPlaceholder: View {
    var body: some View {
        GeometryReader { page in
            let whole = page.size.height + page.safeAreaInsets.top + page.safeAreaInsets.bottom
            BigWindow(light: 372).frame(height: whole * 0.849 - page.safeAreaInsets.top)
        }
        .background(Tokens.Palette.violet.ignoresSafeArea())
        .statusBar(isLight: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}

/// Wraps one text so its lines come out about as long as each other, rather
/// than leaving one word alone on the last.
struct Balanced: Layout {
    /// The widest a line may be, however much room there is.
    var most: CGFloat = .infinity

    static func width(of view: LayoutSubview, within width: CGFloat) -> CGFloat {
        let one = view.sizeThatFits(.unspecified)
        guard one.width > width, width > 60 else { return width }
        let height = view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        var low = width / 2, high = width
        while high - low > 4 {
            let middle = (low + high) / 2
            if view.sizeThatFits(ProposedViewSize(width: middle, height: nil)).height > height + 1 {
                low = middle
            } else {
                high = middle
            }
        }
        return high
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let offered = min(proposal.width ?? .infinity, most)
        guard offered.isFinite else { return view.sizeThatFits(.unspecified) }
        return view.sizeThatFits(ProposedViewSize(width: Self.width(of: view, within: offered), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // Exactly the size it asked for, so it wraps where it was measured.
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}
