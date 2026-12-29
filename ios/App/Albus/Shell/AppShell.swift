import SwiftUI
import AlbusCore
import SwiftData

/// Owns the two things every screen sits inside: the cream page and the tab
/// bar.
///
/// Both live here rather than in each screen so the safe-area maths is solved
/// once. Content scrolls *under* the bar, which means the bottom inset is set
/// in exactly one place and no screen adds padding of its own.
struct AppShell: View {
    @State private var tab: Tab
    @Environment(\.modelContext) private var context
    @Environment(MarkingCoordinator.self) private var marking
    @Environment(NotificationRouter.self) private var router
    /// A finished marking opened from its banner or its notification.
    @State private var openedGrading: Grading?

    init() {
#if DEBUG
        let initial: Tab = ProcessInfo.processInfo.arguments
            .contains("-albus.debug.openSettings") ? .settings : .home
#else
        let initial: Tab = .home
#endif
        _tab = State(initialValue: initial)
    }

    /// Four destinations.
    ///
    /// Home and Tasks used to be two tabs showing the same thing from different
    /// angles — Home listed session blocks, Tasks listed the assignments those
    /// blocks belonged to. Home is now the assignment list, which is what a
    /// student actually keeps track of, and the freed slot went to Rubrics,
    /// which needed somewhere to live.
    ///
    /// Ask Albus held the third slot and no longer does. A conversation about
    /// an assignment belongs *beside that assignment*, where it already knows
    /// the rubric and the deadline without being told — so it lives in Task
    /// detail now, and the tab went to Settings, which had never had a home at
    /// all. Every preference in the app was previously reachable only through
    /// one small button on Home.
    enum Tab: String, CaseIterable, Identifiable {
        case home, rubrics, tools, settings
        var id: String { rawValue }

        var title: String {
            switch self {
            case .home: "Home"
            case .rubrics: "Rubrics"
            case .tools: "Tools"
            case .settings: "Settings"
            }
        }

        func icon(isOn: Bool) -> Icon {
            switch self {
            case .home: isOn ? .homeOn : .home
            case .rubrics: isOn ? .rubricsOn : .rubrics
            case .tools: isOn ? .toolsOn : .tools
            case .settings: isOn ? .settingsOn : .settings
            }
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // A stack per tab so pushing a plan from Home does not reset
            // scroll position elsewhere.
            Group {
                switch tab {
                case .home: NavigationStack { Screen { HomeScreen() } }
                case .rubrics: NavigationStack { Screen { RubricsScreen() } }
                case .tools: NavigationStack { Screen { ToolsScreen() } }
                case .settings: NavigationStack { Screen { SettingsScreen() } }
                }
            }

            VStack(spacing: Tokens.Space.betweenBoxes) {
                // A marking finished while the student was elsewhere in the
                // app. The grader screen, when it is open, shows the result
                // itself. Just above the tab bar, where it covers no back
                // button, title or header, and what it sits over scrolls clear.
                if let id = marking.ready, !marking.isWatched, let grading = grading(id) {
                    MarkingReadyBanner(title: grading.workTitle) {
                        marking.markSeen()
                        openedGrading = grading
                    } onDismiss: {
                        marking.markSeen()
                    }
                    .padding(.horizontal, Tokens.Space.edge)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                AppTabBar(selection: $tab)
            }
        }
        .ignoresSafeArea(.keyboard)
        .animation(Tokens.Motion.sheet, value: marking.ready)
        .onChange(of: marking.ready) { _, id in
            if id != nil {
                AccessibilityNotification.Announcement("Your feedback is ready").post()
            }
        }
        .sheet(item: $openedGrading) { GradeResultView(grading: $0) }
        // A "feedback is ready" notification, tapped. `initial` covers a tap
        // that launched the app, which sets the route before this appears.
        .onChange(of: router.requestedGrading, initial: true) { _, id in
            guard let id else { return }
            router.clearGradingRoute()
            marking.markSeen()
            if let grading = grading(id) { openedGrading = grading }
        }
    }

    private func grading(_ id: UUID) -> Grading? {
        var descriptor = FetchDescriptor<Grading>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }
}

/// "Your feedback is ready", wherever the student is when a marking finishes.
private struct MarkingReadyBanner: View {
    let title: String?
    let onOpen: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            AlbusCactus(size: 30, mood: .calm)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Your feedback is ready")
                    .style(.bodyBold)
                    .foregroundStyle(.white)
                if let title {
                    Text(title)
                        .style(.label)
                        .foregroundStyle(Tokens.Palette.onInk)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                AlbusButton(title: "View", kind: .soft, isSmall: true, hugs: true, action: onOpen)
                IconTap(icon: .cross, size: 19, label: "Dismiss", action: onDismiss)
                    .foregroundStyle(Tokens.Palette.onInk)
            }
            .padding(.trailing, -6)
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(Tokens.Palette.ink,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
    }
}

/// Wraps a screen's content with the cream page and the inset the tab bar
/// needs.
///
/// The page has to live *inside* the NavigationStack: a stack paints its own
/// surface, so a colour placed behind one is simply covered. Putting the
/// scaffold here means screens still never think about either concern.
struct Screen<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Tokens.Palette.page.ignoresSafeArea())
            .safeAreaPadding(.bottom, Tokens.Space.tabBar)
    }
}

struct AppTabBar: View {
    @Binding var selection: AppShell.Tab

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppShell.Tab.allCases) { tab in
                let isOn = selection == tab
                Button {
                    selection = tab
                } label: {
                    VStack(spacing: 4) {
                        tab.icon(isOn: isOn).image(24)
                        Text(tab.title).style(isOn ? .tabOn : .tab)
                    }
                    .foregroundStyle(isOn ? Tokens.Palette.violetDeep : Tokens.Palette.grey)
                    .padding(.top, 9)
                    .frame(maxWidth: .infinity)
                    .frame(height: Tokens.Space.tabBar, alignment: .top)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 10)
        .background {
            Tokens.Palette.box
                .overlay(alignment: .top) { Tokens.Palette.line.frame(height: 1) }
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

#Preview {
    AppShell()
}
