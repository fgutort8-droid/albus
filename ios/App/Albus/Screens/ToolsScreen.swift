import SwiftUI
import AlbusCore

/// The tool library: what to open, and when it helps.
///
/// Two hundred-odd tools is too many to scroll, so the screen is built around
/// finding one: search first, categories second, and a count so the size of the
/// library is legible rather than overwhelming.
struct ToolsScreen: View {
    @Environment(\.openURL) private var openURL

    @State private var category: StudyTool.Category = .all
    @State private var query = ""
    @State private var confirming: StudyTool?

    private var visible: [StudyTool] {
        StudyTool.allCases.filter {
            (category == .all || $0.category == category) && $0.matches(query)
        }
    }

    /// Search cuts across categories, so grouping the results keeps them
    /// readable when a query spans several.
    private var grouped: [(StudyTool.Category, [StudyTool])] {
        let byCategory = Dictionary(grouping: visible, by: \.category)
        return StudyTool.Category.allCases
            .filter { $0 != .all }
            .compactMap { key in
                guard let tools = byCategory[key], !tools.isEmpty else { return nil }
                return (key, tools)
            }
    }

    var body: some View {
        WindowPage(WindowLook(top: .title("Tools"), bottomSpace: 18), keyboard: .immediately) {
            EmptyView()
        } extra: {
            searchField
                .padding(.horizontal, -18)
                .padding(.top, 10)
        } content: {
            // First, always, and never inside the grid.
            //
            // `StudyTool` is a catalogue of external URLs — every entry opens
            // Safari, and its own doc comment is explicit that every
            // destination is a compile-time constant. Albus Grader has no URL
            // and opens a screen, so it is not a case in that enum and is not
            // filtered by the category row or the search field: it is the
            // app's own tool, not a link to somebody else's.
            if query.isEmpty && (category == .all || category == .writing) {
                albusGraderCard
            }

            ChoiceBar(options: StudyTool.Category.allCases, selection: $category) { $0.title }

            if visible.isEmpty {
                NothingHere(title: "Nothing matches",
                            line: "Try a tool name, category, or what you're trying to do — “cite”, “graph”, “focus”.")
            } else {
                LazyVStack(alignment: .leading, spacing: Tokens.Space.betweenBoxes) {
                    ForEach(grouped, id: \.0) { key, tools in
                        // A chosen category is already named by the row of
                        // them, lit up just above.
                        if category == .all { SectionTitle(key.title) }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Tokens.Space.betweenBoxes),
                                                 count: 2),
                                  spacing: Tokens.Space.betweenBoxes) {
                            ForEach(tools) { tool in
                                ToolBox(tool: tool) { confirming = tool }
                            }
                        }
                    }
                }
            }
        }
        // Leaving the app is a visible step, not a side effect of a tap — and
        // the host is named, so a student always knows where they are going.
        //
        // A sheet rather than the system action sheet it was. This is the one
        // place Albus vouches for someone else's software, and *why* a tool is
        // worth opening is the useful half — a system dialog renders that as
        // two lines of grey subtitle under a shouted title, which is exactly
        // backwards.
        .sheet(item: $confirming) { tool in
            LeavingSheet(tool: tool,
                         onOpen: {
                             openURL(tool.url)
                             confirming = nil
                         },
                         onCancel: { confirming = nil })
        }
    }

    /// The one first-party entry in a screen full of other people's software,
    /// and the only picture on it: every other box is another company's
    /// product and shows no mark at all (`StudyTool`).
    ///
    /// Kept as it was through the new look: whole Albus, one short line and
    /// one solid button on the app's violet wash.
    private var albusGraderCard: some View {
        NavigationLink {
            Screen { GraderScreen() }
        } label: {
            HStack(spacing: 16) {
                AlbusCactus(size: 52, mood: .calm)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Albus Grader")
                        .style(.boxTitle)
                        .foregroundStyle(Tokens.Palette.ink)
                    // What it is for, and nothing about plans: the Grader
                    // itself says what the student's plan includes.
                    Text("Feedback on your work")
                        .style(.line)
                        .foregroundStyle(Tokens.Palette.onWash)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Icon.arrowRight.image(18)
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Tokens.Palette.violet, in: Circle())
                    .accessibilityHidden(true)
            }
            .padding(16)
            // The wash, flat, where the tools below are white: colour alone
            // says this one is Albus's.
            .background(Tokens.Palette.wash,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }

    private var searchField: some View {
        HStack(spacing: 12) {
            Icon.search.image(21).foregroundStyle(Tokens.Palette.grey).accessibilityHidden(true)
            TextField(text: $query, prompt: Text("Search tools").foregroundStyle(Tokens.Palette.grey)) {
                Text("Search tools")
            }
            .font(Tokens.TextStyle.value.font)
            .foregroundStyle(Tokens.Palette.ink)
            .tint(Tokens.Palette.violet)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .submitLabel(.search)
            if !query.isEmpty {
                IconTap(icon: .crossCircle, size: 22, label: "Clear search") { query = "" }
                    .foregroundStyle(Tokens.Palette.grey)
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .frame(height: 48)
        .background(Tokens.Palette.box, in: Capsule())
    }

    private struct ToolBox: View {
        let tool: StudyTool
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(tool.name)
                        .style(.slimTitle)
                        .foregroundStyle(Tokens.Palette.ink)
                        .lineLimit(2)
                    Text(tool.reason)
                        .style(.line)
                        .foregroundStyle(Tokens.Palette.grey)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                // Room for a name and a two-line reason, so boxes side by side
                // stay the same height.
                .frame(maxWidth: .infinity, minHeight: 64, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .background(Tokens.Palette.box,
                            in: RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
            }
            .buttonStyle(PressStyle())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(tool.name). \(tool.reason)")
            .accessibilityHint("Opens \(tool.host) via its link")
        }
    }
}

/// "You're about to leave Albus."
struct LeavingSheet: View {
    let tool: StudyTool
    let onOpen: () -> Void
    let onCancel: () -> Void

    var body: some View {
        AlbusSheet("Open \(tool.name)?", close: .cross(onCancel), detents: [.height(300)]) {
            (Text("This opens ")
                + Text(tool.host).font(Tokens.TextStyle.bodyBold.font).foregroundStyle(Tokens.Palette.ink)
                + Text(". Albus doesn't include your account details or work in the link."))
                .style(.body)
                .foregroundStyle(Tokens.Palette.grey)
                .fixedSize(horizontal: false, vertical: true)
                .box()
        } foot: {
            AlbusButton(title: "Open link", action: onOpen)
        }
    }
}
