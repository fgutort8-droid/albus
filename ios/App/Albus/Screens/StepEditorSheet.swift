import SwiftUI
import AlbusCore

/// A step being edited.
///
/// A value, not the `@Model`, so Cancel cancels — editing the model directly
/// would persist every keystroke and re-run the scheduler on each one.
struct StepDraft: Identifiable, Equatable {
    var id: UUID
    var title: String
    var minutesText: String
    var isExisting: Bool

    static var empty: StepDraft {
        StepDraft(id: UUID(), title: "", minutesText: "30", isExisting: false)
    }

    @MainActor
    init(_ step: Subtask) {
        id = step.id
        title = step.title
        minutesText = String(step.estimatedMinutes)
        isExisting = true
    }

    init(id: UUID, title: String, minutesText: String, isExisting: Bool) {
        self.id = id
        self.title = title
        self.minutesText = minutesText
        self.isExisting = isExisting
    }

    /// Clamped to the same range the coordinator enforces, so what the sheet
    /// shows is what gets saved.
    var minutes: Int { max(5, min(600, Int(minutesText.trimmed) ?? 30)) }
    var isSavable: Bool { title.trimmed.count >= 2 }
}

/// Editing one step of the plan.
///
/// Albus proposes; the student decides. A plan you cannot correct is one you
/// stop trusting the first time it is wrong about how long something takes —
/// and being wrong about that is normal, which is the whole reason the app
/// learns from measured sessions.
struct StepEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State var draft: StepDraft
    let onSave: (StepDraft) -> Void
    var onDelete: (() -> Void)?

    @State private var confirmingDelete = false

    private static let presets = [15, 25, 30, 45, 60, 90]

    private var preset: Binding<Int> {
        Binding(get: { Int(draft.minutesText.trimmed) ?? 0 }, set: { draft.minutesText = String($0) })
    }

    var body: some View {
        AlbusSheet(draft.isExisting ? "What changed?" : "What are you doing?",
                   close: .cross { dismiss() }, detents: [.height(560), .large]) {
            Field("The step") {
                FieldInput(label: "The step", prompt: "Read chapter 4 and take notes",
                           text: $draft.title, lines: 1...4)
                    .textInputAutocapitalization(.sentences)
            }

            Field("How long", hint: "Anywhere between 5 and 600 minutes.") {
                HStack {
                    FieldInput(label: "How long, in minutes", prompt: "30", text: $draft.minutesText)
                        .keyboardType(.numberPad)
                    Text("minutes")
                        .style(.body)
                        .foregroundStyle(Tokens.Palette.grey)
                        .accessibilityHidden(true)
                }
            }

            ChoiceBar(options: Self.presets, selection: preset) { "\($0)m" }

            if draft.isExisting, onDelete != nil {
                AlbusButton(title: "Delete step", kind: .wordRed) { confirmingDelete = true }
            }
        } foot: {
            AlbusButton(title: "Save", isEnabled: draft.isSavable) {
                onSave(draft)
                dismiss()
            }
        }
        .question("Delete this step?",
                  message: "The time it was holding goes back to the rest of your plan.",
                  isPresented: $confirmingDelete,
                  choices: [
                      DialogChoice(title: "Delete", kind: .red) {
                          onDelete?()
                          dismiss()
                      },
                      .cancel()
                  ])
    }
}

/// Reordering the plan.
///
/// A `List` in edit mode rather than drag handles on the main screen, where a
/// drag gesture would fight the scroll view. A separate sheet gets the system behaviour for
/// free and is honest about being a mode.
struct StepReorderSheet: View {
    @Environment(\.dismiss) private var dismiss

    let steps: [Subtask]
    let onMove: (IndexSet, Int) -> Void

    private static let rowHeight: CGFloat = 58

    var body: some View {
        VStack(spacing: 14) {
            SheetTop(title: "Reorder plan", close: .done { dismiss() })
            List {
                ForEach(steps) { step in
                    HStack(spacing: 10) {
                        Text(step.title)
                            .style(.bodyStrong)
                            .foregroundStyle(Tokens.Palette.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(DurationText.short(minutes: step.estimatedMinutes))
                            .style(.line.digits)
                            .foregroundStyle(Tokens.Palette.grey)
                    }
                    .frame(minHeight: Self.rowHeight)
                    .listRowInsets(EdgeInsets(top: 0, leading: Tokens.Space.inside, bottom: 0, trailing: 6))
                    .listRowBackground(Tokens.Palette.box)
                    .listRowSeparator(.hidden)
                }
                .onMove(perform: onMove)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .environment(\.editMode, .constant(.active))
            .environment(\.defaultMinListRowHeight, Self.rowHeight)
            .contentMargins(.vertical, 8, for: .scrollContent)
            .background(Tokens.Palette.box)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
            // As tall as its rows; a long plan scrolls inside.
            .frame(maxHeight: CGFloat(steps.count) * Self.rowHeight + 24)
            .padding(.horizontal, Tokens.Space.edge)
            Spacer(minLength: 0)
        }
        .sheetPaper()
    }
}
