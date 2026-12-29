import SwiftUI
import SwiftData
import AlbusCore

/// What came back from a marking.
///
/// Used in three places — straight after a grading, reopened from history, and
/// reopened from the assignment it belongs to — so it takes a `Grading` and
/// owns no flow of its own. Straight after a grading it is a page with a way
/// on (`foot`); reopened, it is a sheet with a cross.
///
/// **The order of this screen is the argument it makes.** The mark and what it
/// was based on share the window, what to change comes next, and the criteria
/// last. A student who reads only the top of the screen should not be able to
/// come away with a number whose basis they never saw.
struct GradeResultView<Foot: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let grading: Grading
    private let isSheet: Bool
    private let foot: Foot

    /// Drives the one animation on this screen. A grade is the sentence the
    /// student came for, and letting it settle in rather than appear fully
    /// formed is the difference between a result and a readout.
    @State private var revealed = false
    /// Albus's flower opens for full marks.
    @State private var bloom = 0.0

    /// The end of the Grader's own flow.
    init(grading: Grading, @ViewBuilder foot: () -> Foot) {
        self.grading = grading
        self.isSheet = false
        self.foot = foot()
    }

    private var isBlind: Bool { grading.basis == .blind }

    var body: some View {
        if isSheet {
            page.sheetPaper()
        } else {
            page
        }
    }

    private var page: some View {
        WindowPage(window) {
            if isSheet {
                IconTap(icon: .cross, label: "Close") { dismiss() }
            }
        } extra: {
            if !isBlind { mark }
        } content: {
            if isBlind {
                EmptyBox("A read, not a grade",
                         line: "Add the rubric this is marked against and Albus can give you an estimated mark and feedback.")
            }
            improvements
            feedback
            criteria
            Text("About \(grading.approximateWords) words marked")
                .style(.small)
                .foregroundStyle(Tokens.Palette.grey)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            foot
        }
        .task {
            // Guarded so reopening a grading from history does not replay the
            // reveal every time the view is reconstructed by a scroll.
            guard !revealed else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.7)) { revealed = true }
            guard !isBlind, grading.fraction == 1 else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.9).delay(0.35)) { bloom = 1 }
        }
    }

    // MARK: - The window

    /// **The blind case is amber, and says so before anything else.** A
    /// reading with no rubric behind it must never be mistaken for a grade.
    private var window: WindowLook {
        var look = WindowLook(top: isSheet ? .plain : .back(nil, label: "Back") { dismiss() },
                              foldedTitle: grading.headline ?? "Marked",
                              figure: .albus(mood: .calm, bloom: bloom),
                              bottomSpace: 40,
                              keepsTrailing: isSheet,
                              isInSheet: isSheet)
        if isBlind {
            look.tone = .amber
            look.title = GradingBasis.blindTitle
            look.foldedTitle = nil
            look.line = GradingBasis.blindLine
            look.figure = .albus(mood: .cooked)
        }
        return look
    }

    /// The one number the student came for, and what it was measured against.
    ///
    /// The grade in the course's own scale when there is one, with the raw
    /// marks beside it; otherwise the marks. A rubric that carries no marks is
    /// a real case, and rendering it as "0" would be a lie about the work.
    private var mark: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: grading.headlineIsGrade ? 14 : 3) {
                if let headline = grading.headline {
                    let (large, small) = parts(of: headline)
                    Text(large)
                        .style(.figure(84))
                        .minimumScaleFactor(0.4)
                    if let small { Text(small).style(.figure(small.hasPrefix("/") ? 34 : 30)) }
                } else {
                    Text("Marked").style(.figure(52))
                }
            }
            .lineLimit(1)
            .scaleEffect(revealed ? 1 : 0.86, anchor: .leading)
            .opacity(revealed ? 1 : 0)
            .padding(.top, 14)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenMark)
            .accessibilityAddTraits(.isHeader)

            Text(grading.basis.line)
                .style(.body)
                .foregroundStyle(Tokens.Palette.onViolet)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            if let note = grading.headline == nil ? "Albus returned feedback without a score." : grading.gradeNote,
               !note.isEmpty {
                Text(note)
                    .style(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
            }
        }
    }

    /// "24" and "/30", or "B+" and "24/30".
    private func parts(of headline: String) -> (String, String?) {
        if grading.headlineIsGrade { return (headline, grading.scoreText) }
        guard let slash = headline.firstIndex(of: "/") else { return (headline, nil) }
        return (String(headline[..<slash]), String(headline[slash...]))
    }

    private var spokenMark: String {
        guard let headline = grading.headline else { return "Marked" }
        guard grading.headlineIsGrade, let score = grading.scoreText else { return headline }
        return "\(headline), \(score)"
    }

    // MARK: - The feedback

    @ViewBuilder private var improvements: some View {
        if !grading.improvements.isEmpty {
            SectionTitle("What to change", isFirst: !isBlind)
            ForEach(Array(grading.improvements.enumerated()), id: \.offset) { index, move in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("\(index + 1)")
                        .style(.boxTitle)
                        .foregroundStyle(Tokens.Palette.grey)
                        .frame(width: 20, alignment: .leading)
                    VStack(alignment: .leading, spacing: 5) {
                        Balanced { Text(move.change).style(.boxTitle) }
                            .foregroundStyle(Tokens.Palette.ink)
                        if !move.why.isEmpty {
                            Text(move.why)
                                .style(.reading)
                                .foregroundStyle(Tokens.Palette.grey)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .box()
                .accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private var feedback: some View {
        if !grading.feedback.isEmpty {
            SectionTitle(isBlind ? "Albus's read" : "Overall",
                         isFirst: !isBlind && grading.improvements.isEmpty)
            Text(grading.feedback)
                .style(.reading)
                .foregroundStyle(Tokens.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .box()
        }
    }

    @ViewBuilder private var criteria: some View {
        if !grading.criteria.isEmpty {
            SectionTitle(isBlind ? "What stood out" : "Against the rubric",
                         isFirst: !isBlind && grading.improvements.isEmpty && grading.feedback.isEmpty)
            ForEach(grading.criteria) { CriterionBox(criterion: $0) }
        }
    }
}

extension GradeResultView where Foot == EmptyView {
    /// Reopened, as a sheet.
    init(grading: Grading) {
        self.grading = grading
        self.isSheet = true
        self.foot = EmptyView()
    }
}

private struct CriterionBox: View {
    let criterion: GradedCriterion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(criterion.displayName)
                    .style(.boxTitle)
                    .foregroundStyle(Tokens.Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let score = criterion.scoreText {
                    MarkText(score: score)
                }
            }
            if !criterion.comment.isEmpty {
                Text(criterion.comment)
                    .style(.reading)
                    .foregroundStyle(Tokens.Palette.ink)
                    .padding(.top, 8)
            }

            // The student's own sentence, next to the mark it earned or cost. A
            // criticism beside the line it is about reads as marking; the same
            // criticism alone reads as invented.
            if let quote = criterion.quote, !quote.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("“\(quote)”")
                        .style(.reading)
                        .foregroundStyle(Tokens.Palette.ink)
                    if let source = criterion.whereFound, !source.isEmpty {
                        Text(source)
                            .style(.label)
                            .foregroundStyle(Tokens.Palette.onWash)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Tokens.Palette.wash,
                            in: RoundedRectangle(cornerRadius: Tokens.Radius.day, style: .continuous))
                .padding(.top, 14)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .box()
        .accessibilityElement(children: .combine)
    }
}

/// "24/30" with the part that was earned large.
struct MarkText: View {
    let score: String
    var size: CGFloat = 21

    var body: some View {
        let slash = score.firstIndex(of: "/") ?? score.endIndex
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(String(score[..<slash]))
                .style(.figure(size))
                .foregroundStyle(Tokens.Palette.ink)
            if slash < score.endIndex {
                Text(String(score[slash...]))
                    .style(.body.digits)
                    .foregroundStyle(Tokens.Palette.grey)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score)
    }
}

/// What a marking was measured against, said with the mark. The waiting page
/// says the blind case too: it is known before the result, and for a reading
/// with no rubric it is the most important thing on the screen.
extension GradingBasis {
    static let blindTitle = "Albus is grading blindly"
    static let blindLine = "There was no rubric for this, so Albus can only say what it thinks is strong or weak "
        + "on its own reading. It has not awarded marks, and this may not reflect your real grade."

    var line: String {
        switch self {
        case .blind: Self.blindLine
        case .personal: "Estimated against your rubric"
        case .curriculum: "Estimated against your course's marking criteria"
        }
    }
}
