import SwiftUI
import SwiftData
import AlbusCore

/// The rubric library: save the sheet your teacher handed out once, use it on
/// every assignment it applies to.
///
/// This is the "smoother flow" half of the add screen. Typing a rubric in while
/// creating an assignment is the reason nobody would do it twice; picking a
/// saved one from a list is the reason they would.
struct RubricsScreen: View {
    @Environment(\.modelContext) private var context
    @Environment(EntitlementService.self) private var entitlements

    @Query(sort: \Rubric.updatedAt, order: .reverse) private var rubrics: [Rubric]

    @State private var editing: RubricDraft?
    @State private var deleting: Rubric?
    @State private var syncFailure: String?
    /// Set when a new rubric was asked for with the plan's rubrics used up.
    @State private var rubricLimitReached: Int?
    @State private var showingPaywall = false

    var body: some View {
        WindowPage(window) {
            IconTap(icon: .plus, label: "Add a rubric") { addRubric() }
        } content: {
            if let syncFailure {
                ProblemBox(sentence: syncFailure)
            }
            // Lazy, so a long list costs only the rows on the screen.
            LazyVStack(alignment: .leading, spacing: Tokens.Space.betweenBoxes) {
                ForEach(rubrics) { rubric in
                    Button { editing = RubricDraft(rubric) } label: {
                        RowBox(rubric.name, line: rubric.summary, trailing: { RowArrow() })
                    }
                    .buttonStyle(PressStyle())
                    .contentShape(.contextMenuPreview,
                                  RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
                    .contextMenu {
                        Button("Duplicate") { duplicate(rubric) }
                        Button("Delete", role: .destructive) { deleting = rubric }
                    }
                }
            }
        }
        .sheet(item: $editing) { draft in
            RubricEditorSheet(draft: draft) { saved in
                commit(saved)
            }
        }
        .rubricLimitDialog($rubricLimitReached, planName: entitlements.plan.displayName) {
            showingPaywall = true
        }
        .sheet(isPresented: $showingPaywall) { PaywallScreen() }
        // Deleting a rubric must never delete the student's work. The model
        // relationship nullifies rather than cascades; this says so.
        .question(deleting.map { "Delete \($0.name)?" } ?? "",
                  message: deleting.map(deleteWarning) ?? "",
                  isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                  choices: [
                      DialogChoice(title: "Delete", kind: .red) { [deleting] in
                          if let deleting { remove(deleting) }
                      },
                      .cancel()
                  ])
    }

    /// The tab's name and nothing above it. With no rubrics saved, the window
    /// says what one is for.
    private var window: WindowLook {
        guard rubrics.isEmpty else {
            return WindowLook(top: .title("Rubrics"), bottomSpace: 20, keepsTrailing: true)
        }
        return WindowLook(top: .greeting("Rubrics"), title: "No rubrics yet",
                          line: "Paste the marking criteria from an assignment sheet. Albus can use it to shape your plan.",
                          figure: .albus(), bottomSpace: 46,
                          button: AlbusButton(title: "Add a rubric", kind: .white, hugs: true) { addRubric() },
                          keepsTrailing: true)
    }

    private func deleteWarning(_ rubric: Rubric) -> String {
        let used = rubric.assignments.count
        guard used > 0 else { return "This can't be undone." }
        return used == 1
            ? "One assignment uses this rubric. The assignment is kept — it no longer has this rubric attached."
            : "\(used) assignments use this rubric. They're kept — they no longer have this rubric attached."
    }

    // MARK: - Writes
    //
    // All of it lives in RubricWriter, because the add-assignment sheet creates
    // rubrics too and the two paths have to produce the same thing.

    private func commit(_ draft: RubricDraft) {
        RubricWriter.commit(draft, context: context) { syncFailure = $0 }
    }

    /// Runs `start` when the plan has room for one more rubric. When it has
    /// not, the plan says so now, instead of the server after the rubric is
    /// written.
    private func whenRoomForRubric(_ start: () -> Void) {
        if let limit = entitlements.rubricLimit(reachedBy: rubrics.count) {
            rubricLimitReached = limit
        } else {
            start()
        }
    }

    private func addRubric() {
        whenRoomForRubric { editing = .empty }
    }

    /// A copy is a new rubric, and counts against the plan like one.
    private func duplicate(_ rubric: Rubric) {
        whenRoomForRubric {
            RubricWriter.duplicate(rubric, context: context) { syncFailure = $0 }
        }
    }

    private func remove(_ rubric: Rubric) {
        RubricWriter.delete(rubric, context: context, onFailure: { syncFailure = $0 })
        deleting = nil
    }
}
