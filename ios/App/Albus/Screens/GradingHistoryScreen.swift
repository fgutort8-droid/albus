import SwiftUI
import SwiftData
import AlbusCore

/// Everything Albus has marked, newest first.
///
/// Gradings were being written and then losing their only way back: a result
/// lived until the student left the screen, and reopening one was possible only
/// from the assignment it belonged to — which loose work, uploads and photos do
/// not have. Marking a draft and marking the revision is *the* use case the
/// weekly allowance was sized around, and comparing the two was impossible.
///
/// Reads the local store rather than the server. That is the existing shape for
/// gradings — they are written locally the moment one comes back — and it means
/// history opens instantly and works on a train.
struct GradingHistoryScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Grading.createdAt, order: .reverse) private var gradings: [Grading]

    /// What the student is looking at now. `Grading` is a `@Model`, so this is
    /// a reference into the store rather than a copy of the result.
    @State private var opened: Grading?

    var body: some View {
        WindowPage(window) {
            let groups = sections
            LazyVStack(alignment: .leading, spacing: Tokens.Space.betweenBoxes) {
                ForEach(groups, id: \.0) { title, items in
                    SectionTitle(title, isFirst: title == groups.first?.0)
                    ForEach(items) { grading in
                        Button { opened = grading } label: { row(grading) }
                            .buttonStyle(PressStyle())
                    }
                }
            }
        }
        .sheet(item: $opened) { GradeResultView(grading: $0) }
    }

    private var window: WindowLook {
        var look = WindowLook(top: .back(nil, label: "Back") { dismiss() }, title: "Marked work", bottomSpace: 22)
        if gradings.isEmpty {
            look.title = "Nothing marked yet"
            look.line = "Your saved markings on this phone appear here, so you can put a draft next to the version you fixed."
            look.figure = .albus(mood: .calm)
            look.bottomSpace = nil
        }
        return look
    }

    /// Grouped by how a student remembers time, not by calendar month. Five
    /// gradings in a week is the whole free allowance, so "Earlier" is where
    /// almost everything ends up and the recent ones stay findable.
    private var sections: [(String, [Grading])] {
        let calendar = Calendar.current
        var today: [Grading] = []
        var week: [Grading] = []
        var earlier: [Grading] = []

        for grading in gradings {
            if calendar.isDateInToday(grading.createdAt) {
                today.append(grading)
            } else if let cutoff = calendar.date(byAdding: .day, value: -7, to: .now),
                      grading.createdAt > cutoff {
                week.append(grading)
            } else {
                earlier.append(grading)
            }
        }

        return [("Today", today), ("This week", week), ("Earlier", earlier)]
            .filter { !$0.1.isEmpty }
    }

    /// The work, when, and the grade at a glance.
    ///
    /// A blind reading gets words rather than a number — the same rule the
    /// result screen follows, and for the same reason: anything at the right
    /// that looks like a mark will be read as one.
    private func row(_ grading: Grading) -> some View {
        RowBox(grading.displayTitle, line: subtitle(grading), trailing: {
            if let headline = grading.headline {
                MarkText(score: headline, size: 26)
            }
        })
    }

    private func subtitle(_ grading: Grading) -> String {
        let when = grading.createdAt.formatted(date: .abbreviated, time: .shortened)
        switch grading.basis {
        case .blind:      return "A read, no rubric · \(when)"
        case .personal:   return when
        case .curriculum: return "Course criteria · \(when)"
        }
    }
}
