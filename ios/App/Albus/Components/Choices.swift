import SwiftUI

/// A row of choices as one box with parts, never one box per choice. The
/// chosen part is pale violet with bold violet words.
///
/// The parts share the width in proportion to their words; when they do not
/// fit, as on a small phone, the row scrolls sideways instead of squeezing.
struct ChoiceBar<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let title: (Value) -> String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            SharedWidthRow { parts(padding: 6) }
                .padding(4)
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) { parts(padding: 15) }
                        .padding(4)
                }
                .onChange(of: selection, initial: true) { _, chosen in
                    withAnimation(Tokens.Motion.quick) { reader.scrollTo(chosen, anchor: .center) }
                }
            }
        }
        .background(Tokens.Palette.box, in: RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func parts(padding: CGFloat) -> some View {
        ForEach(options, id: \.self) { option in
            ChoicePart(title: title(option), isChosen: option == selection, height: 40,
                       corner: Tokens.Radius.choice, padding: padding) {
                withAnimation(Tokens.Motion.quick) { selection = option }
            }
            .id(option)
        }
    }
}

/// The same thing in several rows: three or two across.
struct ChoiceGrid<Value: Hashable>: View {
    let options: [Value]
    var columns = 3
    /// Nothing is chosen until the student chooses.
    @Binding var selection: Value?
    let title: (Value) -> String

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: columns), spacing: 4) {
            ForEach(options, id: \.self) { option in
                ChoicePart(title: title(option), isChosen: option == selection, height: 44,
                           corner: Tokens.Radius.row, padding: 4) {
                    withAnimation(Tokens.Motion.quick) { selection = option }
                }
            }
        }
        .padding(6)
        .background(Tokens.Palette.box, in: RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// One part of a row or grid of choices.
struct ChoicePart: View {
    let title: String
    let isChosen: Bool
    var height: CGFloat = 40
    var corner: CGFloat = Tokens.Radius.choice
    var padding: CGFloat = 6
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .style(isChosen ? .lineBold : .line)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(isChosen ? Tokens.Palette.violetDeep : Tokens.Palette.grey)
                .padding(.horizontal, padding)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(isChosen ? Tokens.Palette.wash : .clear,
                            in: RoundedRectangle(cornerRadius: corner, style: .continuous))
                // Never less than a finger's 44 points, whatever is drawn.
                .contentShape(Rectangle().inset(by: min(0, (height - Tokens.Space.touch) / 2)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? [.isSelected] : [])
    }
}

/// Side by side, each as wide as it needs, the rest shared out equally.
private struct SharedWidthRow: Layout {
    private func widths(_ subviews: Subviews, in width: CGFloat?) -> [CGFloat] {
        // Bold is wider than medium, so a part must not grow when it is chosen:
        // a little is added to each.
        let ideal = subviews.map { $0.sizeThatFits(.unspecified).width + 4 }
        let total = ideal.reduce(0, +)
        guard let width, width > total, !ideal.isEmpty else { return ideal }
        let share = (width - total) / CGFloat(ideal.count)
        return ideal.map { $0 + share }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        return CGSize(width: widths(subviews, in: width).reduce(0, +),
                      height: subviews.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (view, width) in zip(subviews, widths(subviews, in: bounds.width)) {
            view.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width
        }
    }
}

/// Minus and plus in one pale violet pill.
struct StepperPill: View {
    /// What is being changed, for VoiceOver.
    let label: String
    /// Its value in words, for VoiceOver.
    let value: String
    var canLower = true
    var canRaise = true
    let lower: () -> Void
    let raise: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            half(.minus, isOn: canLower, action: lower)
            half(.plus, isOn: canRaise, action: raise)
        }
        .background(Tokens.Palette.wash, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: if canRaise { raise() }
            case .decrement: if canLower { lower() }
            @unknown default: break
            }
        }
    }

    private func half(_ icon: Icon, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            icon.image(16)
                .foregroundStyle(Tokens.Palette.violetDeep.opacity(isOn ? 1 : 0.35))
                .frame(width: 44, height: 36)
                // The pill is 36 high; the tap area is 44.
                .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(PressStyle())
        .disabled(!isOn)
    }
}

/// How long something takes, dragged along a line.
struct AlbusSlider: View {
    /// What is being changed, for VoiceOver.
    let label: String
    /// Its value in words, for VoiceOver.
    let spoken: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    /// Where the thumb was when the finger took hold of it.
    @GestureState private var held: Double?

    private static var thumb: CGFloat { 26 }

    private func set(_ raw: Double) {
        let stepped = (raw / step).rounded() * step
        let bounded = min(range.upperBound, max(range.lowerBound, stepped))
        if bounded != value { value = bounded }
    }

    var body: some View {
        GeometryReader { track in
            let room = track.size.width - Self.thumb
            let share = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            ZStack(alignment: .leading) {
                Capsule().fill(Tokens.Palette.line).frame(height: 6)
                Capsule().fill(Tokens.Palette.violet)
                    .frame(width: Self.thumb / 2 + room * share, height: 6)
                Circle()
                    .fill(Tokens.Palette.violet)
                    .strokeBorder(.white, lineWidth: 3)
                    .padding(2)
                    .background(Tokens.Palette.violet, in: Circle())
                    .frame(width: Self.thumb, height: Self.thumb)
                    // Only the thumb moves it, with 44 points to take hold of:
                    // a scroll that starts on the track must not change what
                    // the student chose.
                    .padding((Tokens.Space.touch - Self.thumb) / 2)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .updating($held) { _, held, _ in held = held ?? share }
                        .onChanged { drag in
                            guard room > 0 else { return }
                            let moved = (held ?? share) + drag.translation.width / room
                            set(range.lowerBound + moved * (range.upperBound - range.lowerBound))
                        })
                    .padding(-(Tokens.Space.touch - Self.thumb) / 2)
                    .offset(x: room * share)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: Tokens.Space.touch)
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(spoken)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(value + step)
            case .decrement: set(value - step)
            @unknown default: break
            }
        }
    }
}
