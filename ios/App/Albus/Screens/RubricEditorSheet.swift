import SwiftUI
import AlbusCore

/// An edit in progress.
///
/// A plain value rather than the `@Model` itself, so Cancel actually cancels.
/// Editing the model directly would persist every keystroke and leave a
/// half-typed rubric behind the moment the sheet is dismissed.
struct RubricDraft: Identifiable, Equatable {
    var id: UUID
    var name: String
    var body: String
    var marksText: String
    var items: [Row]
    /// True when this draft came from a rubric that already exists.
    var isExisting: Bool

    struct Row: Identifiable, Equatable {
        var id = UUID()
        var code: String = ""
        var name: String = ""
        var marksText: String = ""
        var guidance: String = ""

        var trimmedCode: String? { code.trimmed.nilIfEmpty }
        var trimmedName: String { name.trimmed }
        var trimmedGuidance: String? { guidance.trimmed.nilIfEmpty }
        /// Nil when blank or outside what the server holds (0–`Rubric.maxMarks`).
        var marks: Int? {
            guard let marks = Int(marksText.trimmed), (0...Rubric.maxMarks).contains(marks) else { return nil }
            return marks
        }
        /// Blank, or a mark the server holds. Anything else blocks Save.
        var hasValidMarks: Bool { marksText.trimmed.isEmpty || marks != nil }
        var isUsable: Bool { !trimmedName.isEmpty }
    }

    static var empty: RubricDraft {
        RubricDraft(id: UUID(), name: "", body: "", marksText: "", items: [], isExisting: false)
    }

    @MainActor
    init(_ rubric: Rubric) {
        id = rubric.id
        name = rubric.name
        body = rubric.body ?? ""
        // A rubric saved before the total was required starts from what its
        // criteria add up to, so opening it is not met with a blocked Save.
        marksText = rubric.effectiveTotalMarks.map(String.init) ?? ""
        items = rubric.sortedItems.map {
            Row(code: $0.code ?? "", name: $0.name,
                marksText: $0.marks.map(String.init) ?? "", guidance: $0.guidance ?? "")
        }
        isExisting = true
    }

    init(id: UUID, name: String, body: String, marksText: String,
         items: [Row], isExisting: Bool) {
        self.id = id
        self.name = name
        self.body = body
        self.marksText = marksText
        self.items = items
        self.isExisting = isExisting
    }

    var trimmedName: String { name.trimmed }
    var trimmedBody: String? { body.trimmed.nilIfEmpty }
    /// What the whole rubric is out of. Nil until it is a whole number the
    /// server takes (`rubrics.total_marks`, 1–1000).
    var totalMarks: Int? {
        guard let marks = Int(marksText.trimmed), Self.totalRange.contains(marks) else { return nil }
        return marks
    }
    static let totalRange = 1...Rubric.maxMarks
    var usableItems: [Row] { items.filter(\.isUsable) }
    /// What the criteria add up to, or zero when none carry marks. Each mark
    /// is already within 0–1000 and there are at most forty, so this cannot
    /// overflow however much is pasted into a marks box.
    var criteriaMarks: Int { usableItems.compactMap(\.marks).filter { $0 > 0 }.reduce(0, +) }
    /// Every named criterion's marks are blank or a number the server holds.
    var criteriaMarksAreValid: Bool { usableItems.allSatisfy(\.hasValidMarks) }

    /// A rubric with a name but nothing to mark against would produce confident
    /// grading out of thin air. The sheet will not save one.
    ///
    /// The total is required too: it is the scale the marks come back on, and
    /// asking for it here is what lets the Grader stop asking before every
    /// marking.
    var isSavable: Bool {
        !trimmedName.isEmpty && (trimmedBody != nil || !usableItems.isEmpty) && totalMarks != nil
            && criteriaMarksAreValid
    }

    /// What is wrong with the total, or missing: nil while there is nothing to
    /// say. A total that is all a rubric still needs says what it is for,
    /// because that is why it cannot be saved yet.
    var totalHint: String? {
        if !marksText.trimmed.isEmpty, totalMarks == nil {
            return "A whole number from 1 to 1000."
        }
        if criteriaMarks > 0, let totalMarks, totalMarks != criteriaMarks {
            return "Your criteria add up to \(criteriaMarks), so marks come back out of \(criteriaMarks)."
        }
        if totalMarks == nil, !trimmedName.isEmpty, trimmedBody != nil || !usableItems.isEmpty {
            return "What the whole rubric is out of. Marks come back on this scale."
        }
        return nil
    }

    /// Keeps the total in step with the criteria while it still matches them,
    /// so a student who fills in criteria marks does not have to add them up.
    /// A total typed by hand that differs is left alone.
    mutating func criteriaMarksChanged(from old: Int, to new: Int) {
        guard new > 0, marksText.trimmed.isEmpty || totalMarks == old else { return }
        marksText = String(new)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Two ways in, because both are real: most students have a rubric as a block of
/// text on the sheet, some want it split into criteria they can see marks
/// against. Neither is required to use the other.
///
/// Built around a `List` rather than `AlbusSheet`'s plain `ScrollView`: the
/// criteria need `.onDelete` / `.onMove`, which only a `List` gives you.
struct RubricEditorSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State var draft: RubricDraft
    let onSave: (RubricDraft) -> Void

    @State private var editMode: EditMode = .inactive

    private var bodyRemaining: Int { Rubric.maxBodyCharacters - draft.body.serverLength }

    private var isEditing: Bool { editMode.isEditing }

    var body: some View {
        VStack(spacing: 0) {
            SheetTop(title: "What's it marked against?", close: .cross { dismiss() })

            List {
                Field("Name") {
                    FieldInput(label: "Name", prompt: "e.g. Mr Hall's essay rubric", text: $draft.name)
                }
                .fieldRow()
                .padding(.top, 7)

                Field("Paste the rubric",
                      problem: bodyRemaining < 500 ? "\(max(0, bodyRemaining)) characters left." : nil) {
                    FieldEditor(prompt: "", text: $draft.body, minHeight: draft.items.isEmpty ? 96 : 48,
                                mostHeight: 240)
                        .accessibilityLabel("Paste the rubric")
                        // The server caps the column at the same number.
                        // Enforcing it here means a rubric that saves locally
                        // is one the server will also accept, rather than one
                        // that syncs and silently truncates.
                        .onChange(of: draft.body) {
                            if draft.body.serverLength > Rubric.maxBodyCharacters {
                                draft.body = draft.body.cappedForServer(Rubric.maxBodyCharacters)
                            }
                        }
                }
                .fieldRow()

                // Asked here, once, rather than before every marking. A mark
                // that cannot be used is said beside it, not here as well. A
                // total still to come is no mistake: amber, never announced.
                let isMissing = draft.marksText.trimmed.isEmpty
                let isProblem = draft.criteriaMarksAreValid && !isMissing
                Field("Total marks",
                      hint: isProblem ? nil : draft.totalHint,
                      problem: isProblem ? draft.totalHint : nil,
                      isAmber: draft.criteriaMarksAreValid && draft.totalHint != nil) {
                    FieldInput(label: "Total marks", prompt: "e.g. 32", text: $draft.marksText)
                        .keyboardType(.numberPad)
                }
                .fieldRow()

                SectionTitle("Criteria (optional)") {
                    if !draft.items.isEmpty {
                        TextLink(isEditing ? "Done" : "Edit") {
                            withAnimation { editMode = isEditing ? .inactive : .active }
                        }
                        .padding(.trailing, 11)
                    }
                }
                .padding(.bottom, 7)
                .fieldRow()

                ForEach($draft.items) { $row in
                    CriterionRow(row: $row, isEditing: isEditing)
                        .boxedRow(isFirst: row.id == draft.items.first?.id,
                                  isLast: !canAddCriterion && row.id == draft.items.last?.id)
                }
                .onDelete { draft.items.remove(atOffsets: $0) }
                .onMove { draft.items.move(fromOffsets: $0, toOffset: $1) }

                if canAddCriterion {
                    Button { draft.items.append(.init()) } label: {
                        HStack(spacing: 14) {
                            Icon.plus.image(20).frame(width: 22)
                            Text("Add criterion").style(.lineStrong)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(Tokens.Palette.violetDeep)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .boxedRow(isFirst: draft.items.isEmpty, isLast: true)
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 1)
            .contentMargins(.bottom, 24, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .environment(\.editMode, $editMode)
            .onChange(of: draft.criteriaMarks) { old, new in
                draft.criteriaMarksChanged(from: old, to: new)
            }
        }
        .footBar {
            AlbusButton(title: draft.isExisting ? "Save" : "Add rubric", isEnabled: draft.isSavable) {
                onSave(draft)
                dismiss()
            }
        }
        .sheetPaper()
    }

    private var canAddCriterion: Bool { draft.items.count < Rubric.maxItems }

    private struct CriterionRow: View {
        @Binding var row: RubricDraft.Row
        let isEditing: Bool

        private var hasBadMarks: Bool { row.isUsable && !row.hasValidMarks }
        private var second: Color { hasBadMarks ? Tokens.Palette.onAmber : Tokens.Palette.grey }

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    if !isEditing {
                        input("Letter", prompt: "A", text: $row.code, style: .body, color: second)
                            .frame(width: 22)
                            .textInputAutocapitalization(.characters)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        input("What it marks", prompt: "What it marks", text: $row.name,
                              style: .bodyStrong, color: Tokens.Palette.ink)
                        input("How it's marked", prompt: "How it's marked (optional)", text: $row.guidance,
                              style: .line, color: second, axis: .vertical)
                            .lineLimit(1...3)
                    }
                    input("Marks", prompt: "Marks", text: $row.marksText, style: .value, color: Tokens.Palette.ink)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 56)
                }
                .frame(minHeight: 58)
                if hasBadMarks {
                    Text("Each criterion's marks are a whole number from 0 to 1000.")
                        .style(.label)
                        .foregroundStyle(Tokens.Palette.onAmber)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, isEditing ? 0 : 36)
                        .padding(.bottom, 12)
                }
            }
            .padding(.horizontal, 10)
            .background(hasBadMarks ? Tokens.Palette.amberBox : .clear,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.day, style: .continuous))
            .padding(.horizontal, -10)
        }

        private func input(_ label: String, prompt: String, text: Binding<String>,
                           style: Tokens.TextStyle, color: Color, axis: Axis = .horizontal) -> some View {
            TextField(text: text, prompt: Text(prompt).foregroundStyle(Tokens.Palette.placeholder), axis: axis) {
                Text(label)
            }
            .font(style.font)
            .foregroundStyle(color)
            .tint(Tokens.Palette.violet)
        }
    }
}

private extension View {
    /// A white box on its own in the list.
    func fieldRow() -> some View {
        listRowInsets(EdgeInsets(top: 7, leading: Tokens.Space.edge, bottom: 7, trailing: Tokens.Space.edge))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    /// One row of a box that several rows make together.
    func boxedRow(isFirst: Bool, isLast: Bool) -> some View {
        let side = Tokens.Space.edge + Tokens.Space.inside
        let top = isFirst ? Tokens.Radius.box : 0, bottom = isLast ? Tokens.Radius.box : 0
        return listRowInsets(EdgeInsets(top: isFirst ? 8 : 0, leading: side, bottom: isLast ? 8 : 0, trailing: side))
            .listRowBackground(
                UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                       bottomTrailingRadius: bottom, topTrailingRadius: top, style: .continuous)
                    .fill(Tokens.Palette.box)
                    .padding(.horizontal, Tokens.Space.edge)
            )
            .listRowSeparator(.hidden)
    }
}
