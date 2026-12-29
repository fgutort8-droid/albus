import SwiftUI

// Everything a student can open or use sits in a white box: 24-point corners,
// no shadow and no outline, one idea in each, two lines at most.

enum BoxTone {
    case white
    /// Something about this part needs the student.
    case amber

    var fill: Color {
        switch self {
        case .white: Tokens.Palette.box
        case .amber: Tokens.Palette.amberBox
        }
    }

    /// The second line, dark enough for the box it is on.
    var line: Color {
        switch self {
        case .white: Tokens.Palette.grey
        case .amber: Tokens.Palette.onAmber
        }
    }
}

extension View {
    /// Puts this in a box. `isTight` is for a list of rows, which bring their
    /// own height.
    func box(_ tone: BoxTone = .white, isTight: Bool = false,
             corner: CGFloat = Tokens.Radius.box) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Tokens.Space.inside)
            .padding(.vertical, isTight ? 8 : Tokens.Space.inside)
            .background(tone.fill, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// A box's title with its one grey line.
struct BoxWords: View {
    let title: String
    var line: String?
    var tone: BoxTone = .white
    var titleStyle: Tokens.TextStyle = .boxTitle

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .style(titleStyle)
                .foregroundStyle(Tokens.Palette.ink)
            if let line {
                Text(line)
                    .style(.line)
                    .foregroundStyle(tone.line)
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Words at the left, one thing at the right.
struct RowBox<Lead: View, Trailing: View>: View {
    let title: String
    var line: String?
    var tone: BoxTone = .white
    @ViewBuilder var lead: Lead
    @ViewBuilder var trailing: Trailing

    init(_ title: String, line: String? = nil, tone: BoxTone = .white,
         @ViewBuilder lead: () -> Lead = { EmptyView() },
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.line = line
        self.tone = tone
        self.lead = lead()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: Lead.self == EmptyView.self ? 12 : 18) {
            lead
            BoxWords(title: title, line: line, tone: tone)
            trailing
        }
        .box(tone)
    }
}

/// The name of a group of boxes, with at most one thing beside it.
struct SectionTitle<Trailing: View>: View {
    let title: String
    /// The first thing under the window needs less room above it.
    var isFirst = false
    @ViewBuilder var trailing: Trailing

    init(_ title: String, isFirst: Bool = false,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.isFirst = isFirst
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .style(.section)
                .foregroundStyle(Tokens.Palette.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            // Never folded into the heading: a control must stay a control.
            trailing
                .foregroundStyle(Tokens.Palette.ink)
                .padding(.vertical, -12)
                .padding(.trailing, -11)
        }
        .padding(.horizontal, Tokens.Space.inside)
        .padding(.top, isFirst ? 8 : Tokens.Space.betweenGroups - Tokens.Space.betweenBoxes)
    }
}

/// A quiet sentence on the page itself, under the box it is about.
struct PageLine: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .style(.line)
            .foregroundStyle(Tokens.Palette.grey)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Tokens.Space.inside)
    }
}

/// One row in a box of rows: words at the left, one thing at the right.
struct ListRow<Trailing: View>: View {
    let title: String
    var line: String?
    var minHeight: CGFloat = 46
    @ViewBuilder var trailing: Trailing

    init(_ title: String, line: String? = nil, minHeight: CGFloat = 46,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.line = line
        self.minHeight = minHeight
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .style(.bodyStrong)
                    .foregroundStyle(Tokens.Palette.ink)
                if let line {
                    Text(line)
                        .style(.line)
                        .foregroundStyle(Tokens.Palette.grey)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, line == nil ? 0 : 8)
            trailing
        }
        .frame(minHeight: minHeight)
        .contentShape(Rectangle())
    }
}

/// A box with one switch and the sentence that says what it does.
struct SwitchBox: View {
    let title: String
    let line: String
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $isOn) {
                Text(title)
                    .style(.boxTitle)
                    .foregroundStyle(Tokens.Palette.ink)
            }
            .tint(Tokens.Palette.violet)
            Text(line)
                .style(.line)
                .foregroundStyle(Tokens.Palette.grey)
                .fixedSize(horizontal: false, vertical: true)
        }
        .box()
    }
}

/// One row with a switch.
struct SwitchRow: View {
    let title: String
    var line: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .style(.bodyStrong)
                    .foregroundStyle(Tokens.Palette.ink)
                if let line {
                    Text(line)
                        .style(.line)
                        .foregroundStyle(Tokens.Palette.grey)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, line == nil ? 0 : 8)
        }
        .tint(Tokens.Palette.violet)
        .frame(minHeight: 46)
    }
}
