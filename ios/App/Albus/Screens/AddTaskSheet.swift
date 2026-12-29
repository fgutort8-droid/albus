import SwiftUI
import SwiftData
import AlbusCore

/// Adding an assignment.
///
/// The flow asks for everything Albus needs to plan well and nothing else:
/// what it is, what kind, what it is marked against, anything the teacher said,
/// how urgent it is, when it is due, and how long the student thinks it will
/// take. Rubric and instructions are the two that actually change the plan —
/// both were previously either impossible to supply or silently ignored.
struct AddTaskSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(Preferences.self) private var preferences
    @Environment(EntitlementService.self) private var entitlements

    @Query(sort: \Course.displayName) private var courses: [Course]
    @Query(sort: \Rubric.updatedAt, order: .reverse) private var rubrics: [Rubric]

    let onAdd: (NewAssignment) -> Void

    @State private var title = ""
    @State private var taskType = "essay"
    @State private var courseID: UUID?
    @State private var rubricID: UUID?
    @State private var notes = ""
    @State private var priority: AssignmentPriority = .normal
    @State private var deadline = Calendar.current.date(byAdding: .day, value: 3, to: .now) ?? .now
    @State private var hours = 2.0
    @State private var creatingRubric: RubricDraft?
    @State private var addingCourse = false
    /// Set when a new rubric was asked for with the plan's rubrics used up.
    @State private var rubricLimitReached: Int?
    /// Why a rubric written here did not reach the server. It stays on the
    /// phone and selected, so without this it looked saved.
    @State private var rubricSyncFailure: String?
    @State private var showingPaywall = false

    /// The vocabulary the server's check constraint accepts. Kept here rather
    /// than as free text so a typo is a compile error, not a 422.
    // The list lives in `TaskType` now. It used to be written out here and
    // again in OnboardingFlow, and the two had already drifted — onboarding was
    // missing `presentation` and `other`.

    private var selectedCourse: Course? { courses.first { $0.id == courseID } }
    private var selectedRubric: Rubric? { rubrics.first { $0.id == rubricID } }

    private var canAdd: Bool {
        title.trimmed.count >= 2
    }

    var body: some View {
        AlbusSheet("What's on your plate?", close: .cross { dismiss() }) {
            Field("Title") {
                FieldInput(label: "Title", prompt: "What is it?", text: $title)
                    .textInputAutocapitalization(.sentences)
                    .onChange(of: title) {
                        if title.serverLength > NewAssignment.maxTitleCharacters {
                            title = title.cappedForServer(NewAssignment.maxTitleCharacters)
                        }
                    }
            }

            MenuField(label: "Type",
                      options: TaskType.offered.map { (value: $0.rawValue, title: $0.title) },
                      selection: $taskType)

            // Subjects had no way of being created, so the picker was
            // permanently empty and every assignment was "General" — which
            // also meant Albus never knew what the student takes.
            MenuField(label: "Subject",
                      options: [(value: UUID?.none, title: "None")]
                          + courses.map { (value: UUID?.some($0.id), title: $0.displayName) },
                      selection: $courseID,
                      linkTitle: "New subject\u{2026}") { addingCourse = true }

            MenuField(label: "Marked against",
                      options: [(value: UUID?.none, title: "None")]
                          + rubrics.map { (value: UUID?.some($0.id), title: $0.name) },
                      selection: $rubricID,
                      hint: selectedRubric?.summary ?? "Optional",
                      problem: rubricSyncFailure,
                      linkTitle: "New rubric\u{2026}") { newRubric() }

            Field("Instructions (optional)") {
                FieldEditor(prompt: "Anything the teacher said: sources to use, a word count, a question to answer.",
                            text: $notes)
                    .accessibilityLabel("Instructions")
                    .onChange(of: notes) {
                        if notes.serverLength > NewAssignment.maxNoteCharacters {
                            notes = notes.cappedForServer(NewAssignment.maxNoteCharacters)
                        }
                    }
            }

            Field("Priority") {
                HStack(spacing: 0) {
                    ForEach(AssignmentPriority.allCases) { option in
                        ChoicePart(title: option.title, isChosen: option == priority, height: 44,
                                   corner: Tokens.Radius.row) {
                            withAnimation(Tokens.Motion.quick) { priority = option }
                        }
                    }
                }
                .padding(.horizontal, -10)
                .padding(.top, 6)
                .padding(.bottom, -5)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Priority")
            }

            Field("Due") {
                DateTimePills(date: $deadline, earliest: .now, height: 44)
                    .padding(.top, 6)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Due")
            }

            HoursField(hours: $hours, range: 0.5...20, isAbout: true)
        } foot: {
            AlbusButton(title: "Plan it", isEnabled: canAdd, action: add)
        }
        // A component belongs to a subject. Leaving Paper 3 selected after the
        // student switches from Biology to History would send a code that
        // resolves to nothing — a silently ungrounded plan rather than a
        // visible mistake.
        .sheet(isPresented: $addingCourse) {
            NewSubjectSheet(onAdd: addCourse)
        }
        .sheet(item: $creatingRubric) { draft in
            RubricEditorSheet(draft: draft) { saved in
                // Saved through the same path the Rubrics tab uses, then
                // selected — so a rubric written here is a real saved rubric,
                // reusable next time, not a one-off attached to this task.
                rubricSyncFailure = nil
                if let created = RubricWriter.commit(saved, context: modelContext,
                                                     onSyncFailure: { rubricSyncFailure = $0 }) {
                    rubricID = created
                }
            }
        }
        .rubricLimitDialog($rubricLimitReached, planName: entitlements.plan.displayName) {
            showingPaywall = true
        }
        .sheet(isPresented: $showingPaywall) { PaywallScreen() }
    }

    /// The rubric editor, when the plan has room for one more. When it has
    /// not, the plan says so now: the server would turn the rubric away once
    /// written, and a task planned against it would be planned without it.
    private func newRubric() {
        if let limit = entitlements.rubricLimit(reachedBy: rubrics.count) {
            rubricLimitReached = limit
        } else {
            creatingRubric = .empty
        }
    }

    /// Colours cycle through the token set rather than being chosen: a subject's
    /// colour is a property of the course, and picking one per assignment is how
    /// HIST ends up red on one screen and green on another.
    private func addCourse(_ choice: SubjectChoice) {
        let name = choice.displayName.trimmed
        guard !name.isEmpty else { return }

        let palette = Tokens.SubjectColor.allCases
        let colour = palette[courses.count % palette.count]
        let course = Course(displayName: name, colorKey: colour)
        modelContext.insert(course)
        try? modelContext.save()
        courseID = course.id

        Task {
            // The remote id is what the breakdown endpoint needs to attach the
            // assignment to a course. Without it the subject stays local, which
            // is worse but not broken.
            if let remote = await ProfileService().createCourse(
                displayName: name, colorKey: colour.rawValue
            ) {
                course.remoteID = remote
                try? modelContext.save()
            }
        }
    }

    private func add() {
        onAdd(NewAssignment(
            title: title.trimmed,
            taskType: taskType,
            deadline: deadline,
            estimatedMinutes: Int(hours * 60),
            priority: priority,
            course: selectedCourse,
            rubric: selectedRubric,
            notes: notes.trimmed.nilIfEmpty
        ))
        dismiss()
    }
}

/// The subject the student named.
struct SubjectChoice {
    let displayName: String
}

/// Adding a subject: the student types its name.
///
/// Built from the same scaffold as every other popup: a `.alert` with a text
/// field is the single most "default iPhone" control there is.
private struct NewSubjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onAdd: (SubjectChoice) -> Void

    @State private var name = ""

    private var canAdd: Bool { !name.trimmed.isEmpty }

    var body: some View {
        // A fixed height rather than .medium/.large: this is one field, and
        // giving it half the screen would be mostly empty paper under the
        // keyboard.
        AlbusSheet("What's it called?", close: .cross { dismiss() }, detents: [.height(340)]) {
            Field {
                FieldInput(label: "Subject", prompt: "e.g. History", text: $name)
                    .textInputAutocapitalization(.words)
            }
        } foot: {
            AlbusButton(title: "Add", isEnabled: canAdd, action: submit)
        }
    }

    private func submit() {
        onAdd(SubjectChoice(displayName: name.trimmed))
        dismiss()
    }
}
