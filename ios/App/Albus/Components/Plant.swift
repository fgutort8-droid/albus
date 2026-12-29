import SwiftUI

/// A task as a plant: a pot in the course's colour with one leaf per step.
/// Green leaves are done.
///
/// It says what the progress bar, the percentage and "2/7" used to say between
/// them. Past nine steps the leaves stand for shares of the plan, because a
/// tenth would not fit on the stem.
struct Plant: View {
    /// Nil for something no course owns: a grey pot.
    let subject: Tokens.SubjectColor?
    let steps: Int
    var done: Int = 0
    var width: CGFloat = 38
    /// The leaves still to grow: white on a coloured window.
    var faint: Color = Tokens.Palette.leafFaint

    private static let mostLeaves = 9
    private static let art = CGRect(x: 5, y: -2, width: 50, height: 92)

    /// How many leaves there are, and how many of them are green.
    static func leaves(steps: Int, done: Int) -> (all: Int, green: Int) {
        guard steps > mostLeaves else { return (max(0, steps), min(max(0, done), max(0, steps))) }
        let share = Int((Double(done) / Double(steps) * Double(mostLeaves)).rounded())
        // The last leaf turns only when the last step is done, and the first
        // as soon as there is something to show for it.
        let green = done >= steps ? mostLeaves : min(mostLeaves - 1, max(done > 0 ? 1 : 0, share))
        return (mostLeaves, green)
    }

    private var pot: (main: Color, rim: Color) {
        guard let subject else { return (Color(hex: 0xCFC6B6), Color(hex: 0xBDB3A1)) }
        return (subject.color, subject.rim)
    }

    var body: some View {
        let leaves = Self.leaves(steps: steps, done: done)
        Canvas { context, size in
            let scale = size.width / Self.art.width
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -Self.art.minX, y: -Self.art.minY)

            let top: CGFloat = 58
            let gap = leaves.all > 0 ? min(11, 44 / CGFloat(leaves.all)) : 0
            func stem(to y: CGFloat, _ color: Color) {
                var line = Path()
                line.move(to: CGPoint(x: 30, y: top))
                line.addLine(to: CGPoint(x: 30, y: y))
                context.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
            }
            if leaves.all > 0 { stem(to: top - 6 - CGFloat(leaves.all - 1) * gap - 4, faint) }
            if leaves.green > 0 { stem(to: top - 6 - CGFloat(leaves.green - 1) * gap - 6, Tokens.Palette.leaf) }

            for index in 0..<leaves.all {
                var leaf = context
                leaf.translateBy(x: 30, y: top - 6 - CGFloat(index) * gap)
                leaf.scaleBy(x: index.isMultiple(of: 2) ? -1 : 1, y: 1)
                leaf.rotate(by: .degrees(-24))
                leaf.fill(Self.leaf, with: .color(index < leaves.green ? Tokens.Palette.leaf : faint))
            }

            var body = Path()
            body.move(to: CGPoint(x: 12, y: 64))
            body.addLine(to: CGPoint(x: 48, y: 64))
            body.addLine(to: CGPoint(x: 44.5, y: 88))
            body.addQuadCurve(to: CGPoint(x: 42.5, y: 90), control: CGPoint(x: 44.3, y: 90))
            body.addLine(to: CGPoint(x: 17.5, y: 90))
            body.addQuadCurve(to: CGPoint(x: 15.5, y: 88), control: CGPoint(x: 15.7, y: 90))
            body.closeSubpath()
            context.fill(body, with: .color(pot.main))
            context.fill(Path(roundedRect: CGRect(x: 9, y: 57, width: 42, height: 9), cornerRadius: 3),
                         with: .color(pot.rim))
        }
        .frame(width: width, height: width * Self.art.height / Self.art.width)
        .accessibilityHidden(true)
    }

    private static let leaf: Path = {
        var path = Path()
        path.move(to: .zero)
        path.addCurve(to: CGPoint(x: 17, y: -3), control1: CGPoint(x: 3, y: -7), control2: CGPoint(x: 12, y: -8))
        path.addCurve(to: .zero, control1: CGPoint(x: 13, y: 3), control2: CGPoint(x: 5, y: 4))
        path.closeSubpath()
        return path
    }()
}
