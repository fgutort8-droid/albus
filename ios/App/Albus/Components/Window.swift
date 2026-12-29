import SwiftUI

// The window at the top of every page.
//
// It says what the page is, or the one thing that matters now: strong flat
// colour, a darker ledge below, and at most one half-round light behind Albus.
// Nothing is ever drawn behind words, which `WindowLayout` makes sure of.

enum WindowTone: Equatable {
    case violet
    /// Something about the whole page needs the student.
    case amber
    /// Focus Mode, plans, and the moment a plan is switched on.
    case night
    /// A task's own page wears its course's colour.
    case subject(Tokens.SubjectColor)

    var fill: Color {
        switch self {
        case .violet: Tokens.Palette.violet
        case .amber: Tokens.Palette.amber
        case .night: Tokens.Palette.night
        case .subject(let subject): subject.window
        }
    }
    var ledge: Color {
        switch self {
        case .violet: Tokens.Palette.violetLedge
        case .amber: Tokens.Palette.amberLedge
        case .night: Tokens.Palette.violetLight
        case .subject(let subject): subject.ledge
        }
    }
    var light: Color {
        switch self {
        case .violet: Tokens.Palette.violetLight
        case .amber: Tokens.Palette.amberBox
        case .night: Tokens.Palette.nightLight
        case .subject(let subject): subject.light
        }
    }
    /// White words on it, and a white clock above.
    var isDark: Bool { self == .violet || self == .night }
    var ink: Color { isDark ? .white : Tokens.Palette.ink }
    var softInk: Color { isDark ? Tokens.Palette.onViolet : Tokens.Palette.ink }
}

/// Who or what stands on the ledge.
enum WindowFigure {
    case albus(mood: AlbusCactus.Mood = .busy, isWorried: Bool = false, isResting: Bool = false,
               bloom: Double = 0, size: CGFloat = 104)
    case plant(Tokens.SubjectColor, steps: Int, done: Int)

    /// From the right edge and from the bottom of the ledge.
    var inset: CGSize {
        switch self {
        case .albus: CGSize(width: 36, height: 5)
        case .plant: CGSize(width: 34, height: 10)
        }
    }
}

struct WindowLook {
    /// A greeting, or the name of the page behind the back arrow.
    enum TopRow {
        case greeting(String)
        /// The words beside the arrow may be left out; VoiceOver's may not.
        case back(String?, label: String, action: () -> Void)
        /// A tab's own name, large, with nothing under it.
        case title(String)
        /// Nothing at the left: only what the page puts at the right.
        case plain
    }

    var tone: WindowTone = .violet
    var top: TopRow?
    var progress: (done: Int, of: Int)?
    var title: String?
    /// Two arrows at the end of the title's own line, on the page that shows
    /// one of many: a month.
    var titleArrows: (previous: (label: String, action: () -> Void), next: (label: String, action: () -> Void))?
    /// What the folded window says when it is not the title.
    var foldedTitle: String?
    var line: String?
    var boldLine: String?
    var figure: WindowFigure?
    /// Under the words, when the usual amount does not suit the page.
    var bottomSpace: CGFloat?
    var button: AlbusButton?
    /// What tapping Albus does, on the one page where he is a button too.
    var figureAction: (label: String, action: () -> Void)?
    /// Keeps what is at the right of the top row when the window folds.
    var keepsTrailing = false
    /// At the top of a sheet, where there is no clock above the words.
    var isInSheet = false

    fileprivate var slimTitle: String {
        if let words = foldedTitle ?? title { return words }
        if case .title(let words) = top { return words }
        return ""
    }
}

/// A page: its window, and boxes on cream below. Scrolled down, the window
/// folds into a slim bar with the title, and the back arrow when there is one.
struct WindowPage<Trailing: View, Extra: View, Content: View>: View {
    let look: WindowLook
    let keyboard: ScrollDismissesKeyboardMode
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let extra: Extra
    @ViewBuilder let content: Content

    @State private var windowHeight: CGFloat = 260
    @State private var isFolded = false

    /// The folded window's height under the clock.
    static var foldedHeight: CGFloat { 50 }

    init(_ look: WindowLook, keyboard: ScrollDismissesKeyboardMode = .interactively,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() },
         @ViewBuilder extra: () -> Extra = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.look = look
        self.keyboard = keyboard
        self.trailing = trailing()
        self.extra = extra()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                WindowHeader(look: look, trailing: { trailing }, extra: { extra })
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { windowHeight = $0 }
                VStack(alignment: .leading, spacing: Tokens.Space.betweenBoxes) {
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Tokens.Space.edge)
                .padding(.top, 20)
                .padding(.bottom, 32)
            }
        }
        .scrollDismissesKeyboard(keyboard)
        .onScrollGeometryChange(for: Bool.self) { [windowHeight] scroll in
            scroll.contentOffset.y + scroll.contentInsets.top > windowHeight - Self.foldedHeight
        } action: { _, folded in
            isFolded = folded
        }
        .overlay(alignment: .top) { fold }
        .background(Tokens.Palette.page.ignoresSafeArea())
        .windowBar(isLight: look.isInSheet ? nil : look.tone.isDark)
    }

    /// The part that stays. Unfolded it is only the strip behind the clock, in
    /// the window's own colour, so words scroll behind it and never through it.
    @ViewBuilder private var fold: some View {
        if isFolded {
            FoldedWindow(look: look) { trailing }
        } else {
            Color.clear
                .frame(height: 0.5)
                .background(look.tone.fill, ignoresSafeAreaEdges: .top)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    /// What every page with a window needs from the system: no bar of its own,
    /// a swipe that still goes back, and a clock that can be read.
    func windowBar(isLight: Bool?) -> some View {
        statusBar(isLight: isLight)
            .toolbar(.hidden, for: .navigationBar)
            .navigationBarBackButtonHidden()
            .background(SwipeBack().accessibilityHidden(true))
    }
}

private struct FoldedWindow<Trailing: View>: View {
    let look: WindowLook
    @ViewBuilder let trailing: Trailing

    var body: some View {
        ZStack {
            Text(look.slimTitle)
                .style(.slimTitle)
                .lineLimit(1)
                .foregroundStyle(look.tone.ink)
                .padding(.horizontal, 60)
                .accessibilityAddTraits(.isHeader)
            if case .back(_, let label, let action) = look.top {
                IconTap(icon: .caretLeft, size: 22, label: label, action: action)
                    .foregroundStyle(look.tone.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 14)
            }
            if look.keepsTrailing {
                trailing
                    .foregroundStyle(look.tone.ink)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.trailing, 21)
            }
        }
        // The words sit 18 points under the clock's own strip.
        .frame(height: 36)
        .padding(.top, look.isInSheet ? 14 : 0)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(look.tone.fill, ignoresSafeAreaEdges: .top)
        .overlay(alignment: .bottom) { look.tone.ledge.frame(height: 6).offset(y: 6) }
        .padding(.bottom, 6)
        .transition(.identity)
    }
}

/// The window itself.
struct WindowHeader<Trailing: View, Extra: View>: View {
    let look: WindowLook
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let extra: Extra

    init(look: WindowLook,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() },
         @ViewBuilder extra: () -> Extra = { EmptyView() }) {
        self.look = look
        self.trailing = trailing()
        self.extra = extra()
    }

    private var hasTop: Bool { look.top != nil || Trailing.self != EmptyView.self }

    private var isTitleOnTop: Bool {
        if case .title = look.top { return true }
        return false
    }

    /// Long titles are a size smaller. So is one that would reach the plant,
    /// whose leaves stand as high as the title.
    private func isLong(_ title: String) -> Bool {
        // The steps of one form keep one size, whatever each of them asks.
        if title.count > 23 || look.progress != nil { return true }
        guard case .plant = look.figure else { return false }
        return Tokens.TextStyle.windowTitle.width(of: title) > 255
    }

    var body: some View {
        WindowLayout(hasTop: hasTop || look.progress != nil,
                     isUnderDashes: look.progress != nil && !hasTop,
                     isTitleOnTop: isTitleOnTop,
                     isInSheet: look.isInSheet,
                     isSpacious: look.figure != nil || look.line != nil || look.button != nil,
                     figureInset: look.figure?.inset ?? .zero,
                     bottomSpace: look.bottomSpace) {
            if let progress = look.progress {
                ProgressDashes(done: progress.done, of: progress.of)
                    .layoutValue(key: WindowPart.self, value: .progress)
            }
            if hasTop {
                topRow.layoutValue(key: WindowPart.self, value: .top)
            }
            if let title = look.title {
                let words = Text(title)
                    .style(isLong(title) ? .windowTitleLong : .windowTitle)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let arrows = look.titleArrows {
                    HStack(spacing: 1) {
                        words
                        Spacer(minLength: 0)
                        IconTap(icon: .caretLeft, size: 22, label: arrows.previous.label, action: arrows.previous.action)
                        IconTap(icon: .caretRight, size: 22, label: arrows.next.label, action: arrows.next.action)
                    }
                    .padding(.vertical, -4)
                    .padding(.trailing, -11)
                    .layoutValue(key: WindowPart.self, value: .titleRow)
                } else {
                    words.layoutValue(key: WindowPart.self, value: .title)
                }
            }
            if let line = look.line {
                Text(line)
                    .style(.body)
                    .foregroundStyle(look.tone.softInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutValue(key: WindowPart.self, value: .line)
            }
            if let bold = look.boldLine {
                Text(bold)
                    .style(.bodyBold.digits)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutValue(key: WindowPart.self, value: .boldLine)
            }
            VStack(alignment: .leading, spacing: 0) { extra }
                .layoutValue(key: WindowPart.self, value: .extra)
            if let button = look.button {
                button.layoutValue(key: WindowPart.self, value: .button)
            }
            if let figure = look.figure {
                standing(figure).layoutValue(key: WindowPart.self, value: .figure)
            }
        }
        .foregroundStyle(look.tone.ink)
        .background(alignment: .bottom) {
            ZStack(alignment: .bottom) {
                look.tone.fill
                if case .albus = look.figure {
                    // The one half-round light, cut off by the ledge.
                    Circle()
                        .fill(look.tone.light)
                        .frame(width: 160, height: 160)
                        .offset(y: 70)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.trailing, 8)
                }
                look.tone.ledge.frame(height: WindowLayout.ledge)
            }
            .clipped()
            // Up behind the clock, and further, for when the page is pulled down.
            .background(alignment: .bottom) { look.tone.fill.padding(.top, -900) }
            .accessibilityHidden(true)
        }
        // An amber window is a problem, and it can arrive on a page that is
        // already open, where VoiceOver would otherwise not notice it.
        .onChange(of: problem, initial: true) { _, problem in
            if let problem { AccessibilityNotification.Announcement(problem).post() }
        }
    }

    private var problem: String? {
        guard look.tone == .amber else { return nil }
        return [look.title, look.line].compactMap { $0 }.joined(separator: ". ")
    }

    private var topRow: some View {
        HStack(spacing: 0) {
            switch look.top {
            case .greeting(let words):
                Text(words).style(.greeting).lineLimit(1)
            case .title(let words):
                Text(words).style(.windowTitle).lineLimit(1).accessibilityAddTraits(.isHeader)
            case .back(let words, let label, let action):
                Button(action: action) {
                    HStack(spacing: 0) {
                        Icon.caretLeft.image(22)
                            .frame(width: Tokens.Space.touch, height: Tokens.Space.touch)
                            .padding(.trailing, -4)
                        if let words { Text(words).style(.body) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .padding(.leading, -15)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, action)
            case .plain, nil:
                EmptyView()
            }
            Spacer(minLength: 8)
            trailing.padding(.trailing, -11)
        }
        .frame(height: Tokens.Space.touch)
    }

    @ViewBuilder private func standing(_ figure: WindowFigure) -> some View {
        if let tap = look.figureAction {
            Button(action: tap.action) { figureView(figure).contentShape(Rectangle()) }
                .buttonStyle(PressStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(tap.label)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, tap.action)
        } else {
            figureView(figure).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func figureView(_ figure: WindowFigure) -> some View {
        switch figure {
        case .albus(let mood, let isWorried, let isResting, let bloom, let size):
            AlbusCactus(size: size, mood: mood, isResting: isResting, isWorried: isWorried, bloom: bloom)
        case .plant(let subject, let steps, let done):
            Plant(subject: subject, steps: steps, done: done, width: 76, faint: .white)
        }
    }
}

private struct ProgressDashes: View {
    let done: Int
    let of: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<max(1, of), id: \.self) { index in
                Capsule().fill(.white.opacity(index < done ? 1 : 0.28))
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Step \(done) of \(of)")
    }
}

/// What a part of the window is, for `WindowLayout`.
private enum WindowPart: LayoutValueKey {
    enum Role { case progress, top, title, titleRow, line, boldLine, extra, button, figure }
    static let defaultValue = Role.extra
}

/// Stacks the words and stands the figure on the ledge beside them.
///
/// The figure shares the window with the words when there is room at its left,
/// and the window grows when there is not: a long title, a small phone or a
/// language with longer words must never end up behind Albus.
struct WindowLayout: Layout {
    let hasTop: Bool
    /// Only the thin dashes of a form's steps above the words.
    let isUnderDashes: Bool
    let isTitleOnTop: Bool
    let isInSheet: Bool
    /// A window with something under its title breathes more above it.
    let isSpacious: Bool
    let figureInset: CGSize
    let bottomSpace: CGFloat?

    static let ledge: CGFloat = 10
    private static let side: CGFloat = 32
    /// The widest a sentence runs beside a figure.
    private static let sentence: CGFloat = 270

    struct Plan {
        var frames: [CGRect] = []
        var height: CGFloat = 0
    }

    /// Which words stop short of the figure, so that it can stand beside them.
    private enum Beside: CaseIterable { case none, underTitle, all }

    /// The words may run the whole width with the figure below them, or some
    /// of them stop short and it stands beside those: whichever is least tall.
    private func plan(width: CGFloat, subviews: Subviews) -> Plan {
        guard subviews.contains(where: { $0[WindowPart.self] == .figure }) else {
            return plan(width: width, subviews: subviews, beside: .none)
        }
        var best = plan(width: width, subviews: subviews, beside: .none)
        for beside in Beside.allCases.dropFirst() {
            let other = plan(width: width, subviews: subviews, beside: beside)
            if other.height < best.height - 1 { best = other }
        }
        return best
    }

    private func plan(width: CGFloat, subviews: Subviews, beside: Beside) -> Plan {
        let inner = max(0, width - Self.side * 2)
        let figureWidth = subviews.first { $0[WindowPart.self] == .figure }?.sizeThatFits(.unspecified).width
        let short = width - figureInset.width - (figureWidth ?? 0) - 8 - Self.side
        var plan = Plan(frames: Array(repeating: .zero, count: subviews.count))
        var y: CGFloat = isInSheet ? 12 : isTitleOnTop ? -3 : hasTop ? 2 : 14
        var words: [CGRect] = []
        var button: Int?
        var figure: Int?

        for (index, view) in subviews.enumerated() {
            let role = view[WindowPart.self]
            if role == .figure { figure = index; continue }
            if role == .button { button = index; continue }
            var offered = inner
            let isShort = beside == .all || (beside == .underTitle && role != .title)
            if role == .title || role == .line || role == .boldLine {
                offered = isShort ? short : inner
                if role == .line && figureWidth != nil { offered = min(offered, Self.sentence) }
                offered = Balanced.width(of: view, within: offered)
            } else if role == .extra, isShort {
                offered = short
            }
            let size = view.sizeThatFits(ProposedViewSize(width: offered, height: nil))
            if size.height == 0 { plan.frames[index] = CGRect(x: Self.side, y: y, width: 0, height: 0); continue }
            switch role {
            case .progress: y += 4
            case .top: break
            case .title, .titleRow: y += hasTop ? (isSpacious ? 24 : 10) : 0
            case .line: y += 6
            case .boldLine: y += 18
            case .extra, .button, .figure: break
            }
            let fills = role == .progress || role == .top || role == .titleRow || role == .extra
            let frame = CGRect(x: Self.side, y: y, width: fills ? offered : size.width, height: size.height)
            plan.frames[index] = frame
            if role != .progress && role != .top {
                words.append(CGRect(origin: frame.origin, size: size))
            }
            y = frame.maxY
        }

        let figureSize = figure.map { subviews[$0].sizeThatFits(.unspecified) }
        let left = width - figureInset.width - (figureSize?.width ?? 0)
        /// How far down the lowest words reach that stand in the figure's column.
        let reach = figureSize == nil ? 0 : words.filter { $0.maxX > left - 6 }.map(\.maxY).max() ?? 0

        if let button {
            let ideal = subviews[button].sizeThatFits(.unspecified)
            var room = inner
            if figureSize != nil {
                // Beside Albus, whose drawing starts a little inside its frame.
                room = max(ideal.width - AlbusButton.mostGiven * 2 + 2, left + 4 - Self.side)
            }
            let size = CGSize(width: min(ideal.width, room, inner), height: ideal.height)
            let space = bottomSpace ?? (figure == nil ? 28 : 36)
            var top = y + 22
            if let figureSize, reach > 0 {
                // Room for the whole figure between those words and the ledge.
                let needed = reach + 4 + figureSize.height + figureInset.height - Self.ledge - space - size.height
                top = max(top, needed)
            }
            plan.frames[button] = CGRect(origin: CGPoint(x: Self.side, y: top), size: size)
            y = top + size.height + space
        } else {
            y += bottomSpace ?? (figure == nil ? 24 : 44)
            if let figureSize, reach > 0 {
                y = max(y, reach + 12 + figureSize.height + figureInset.height - Self.ledge)
            }
        }
        if let figureSize {
            // Never taller than the window under the top row.
            y = max(y, figureSize.height + figureInset.height - Self.ledge + (isUnderDashes ? 38 : hasTop ? 46 : 8))
        }
        plan.height = y + Self.ledge
        if let figure, let figureSize {
            plan.frames[figure] = CGRect(x: left, y: plan.height - figureInset.height - figureSize.height,
                                         width: figureSize.width, height: figureSize.height)
        }
        return plan
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 402
        return CGSize(width: width, height: plan(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let plan = plan(width: bounds.width, subviews: subviews)
        for (index, view) in subviews.enumerated() {
            let frame = plan.frames[index].offsetBy(dx: bounds.minX, dy: bounds.minY)
            view.place(at: frame.origin, proposal: ProposedViewSize(frame.size))
        }
    }
}
