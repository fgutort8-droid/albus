import SwiftUI
import SwiftData
import AlbusCore

/// One assignment, and the plan Albus built for it.
///
/// This is where the rubric layer is visible: steps carry the criterion they
/// serve and the tools that help, which is the difference between "study
/// history 6–7" and a plan you can start.
struct TaskDetailScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(PlanCoordinator.self) private var coordinator
    @Environment(Preferences.self) private var preferences
    @Environment(FocusSession.self) private var focusSession
    @Environment(EntitlementService.self) private var entitlements

    let assignment: Assignment

    @State private var expanded: UUID?
    @State private var showingPaywall = false
    @State private var editing: StepDraft?
    @State private var addingStep = false
    @State private var focusing: PlanSessionRecord?
    @State private var reordering = false
    @State private var grading = false
    @State private var viewingGrade: Grading?
    @State private var confirmingDelete = false
    @State private var changingStudyHours = false

    private var subject: Tokens.SubjectColor { assignment.course?.subjectColor ?? .violet }
    private var steps: [Subtask] { assignment.subtasks.sorted { $0.ordinal < $1.ordinal } }

    /// Every step's tools, computed once for the plan.
    ///
    /// Not per row: which tools a step gets depends on what earlier steps used,
    /// so asking row by row made each one re-derive the whole plan. Measured at
    /// 197ms to render twenty steps, against a 16ms frame.
    /// How much of this plan the scheduler could not place.
    private var unplacedCount: Int {
        steps.reduce(into: 0) { n, step in
            if coordinator.unplacedStepIDs.contains(step.id) { n += 1 }
        }
    }

    /// Minutes of this plan the scheduler could not place.
    private var unplacedMinutes: Int {
        let ids = Set(steps.map(\.id))
        let seconds = coordinator.unplacedItems
            .filter { ids.contains($0.id) }
            .reduce(0) { $0 + $1.duration }
        return Int((seconds / 60).rounded(.up))
    }

    @ViewBuilder private var doesNotFitBox: some View {
        let copy = Self.doesNotFit(unplaced: unplacedCount, of: steps.count,
                                   minutes: unplacedMinutes, deadline: assignment.deadline)
        if copy.isPast {
            ProblemBox(title: copy.title, message: copy.message)
        } else {
            ProblemBox(title: copy.title, message: copy.message) {
                AlbusButton(title: "Change study hours", kind: .white, isSmall: true, hugs: true) {
                    changingStudyHours = true
                }
            }
        }
    }

    /// The "doesn't fit" card's words.
    ///
    /// It says how much work has no time, never how much more time would fit
    /// it: a step can miss its slot by minutes, or only because the free time
    /// is in pieces too small for it, so "about an hour more would fit it" was
    /// a promise the scheduler never made.
    static func doesNotFit(unplaced: Int, of total: Int, minutes: Int, deadline: Date,
                           now: Date = .now) -> (title: String, message: String, isPast: Bool) {
        let all = unplaced == total
        let what = all ? "This plan doesn't" : "\(unplaced) \(unplaced == 1 ? "step doesn't" : "steps don't")"
        if deadline < now {
            return ("\(what) fit before the deadline",
                    "The deadline has passed, so there's no time left to place \(all || unplaced > 1 ? "them" : "it").",
                    true)
        }
        return ("\(what) fit before \(dayName(deadline, now: now))",
                "About \(HomeScreen.duration(minutes)) of this work has no time before then. "
                    + "More study hours before the deadline would help.",
                false)
    }

    /// "Monday" within the week, "30 Nov" beyond it.
    static func dayName(_ date: Date, now: Date = .now) -> String {
        let days = Calendar.current.dateComponents([.day], from: now, to: date).day ?? 0
        return days < 6 ? date.formatted(.dateTime.weekday(.wide))
                        : date.formatted(.dateTime.day().month(.abbreviated))
    }

    private var toolsByStep: [UUID: [StudyTool]] {
        StudyTool.suggestions(forPlanOf: assignment)
    }
    private var doneCount: Int { steps.filter { $0.completedAt != nil }.count }
    private var remainingMinutes: Int {
        steps.filter { $0.completedAt == nil }.reduce(0) { $0 + $1.estimatedMinutes }
    }
    /// The first unfinished step. Everything before it is history; this is the
    /// one the screen argues for. A record argues for nothing.
    private var nextStepID: UUID? {
        isRecord ? nil : steps.first { $0.completedAt == nil }?.id
    }

    /// An archived assignment: the server refused it after work was done on
    /// it, so the screen shows that work and offers nothing that would plan,
    /// mark or change it. Deleting it is still offered.
    private var isRecord: Bool { assignment.isArchived }

    /// Minutes the timer counted on a record's steps: what was done, rather
    /// than what is left, since nothing more will be planned for it.
    private var focusedMinutes: Int {
        steps.flatMap(\.sessions).reduce(0) { $0 + ($1.focusedSeconds ?? 0) } / 60
    }

    var body: some View {
        // A deleted assignment can still be rendered once before the navigation
        // stack tears this screen down, and reading a deleted SwiftData object's
        // relationships is undefined. Nothing rather than a crash on the way
        // out.
        if assignment.isDeleted {
            Color.clear
        } else {
            content
        }
    }

    private var content: some View {
        WindowPage(window) {
            MenuButton(rows: [
                MenuRow(id: 0, title: "Delete assignment", icon: .trash, isDestructive: true) {
                    confirmingDelete = true
                }
            ]) {
                Icon.more.image(28).frame(width: Tokens.Space.touch, height: Tokens.Space.touch)
            }
            .accessibilityLabel("Assignment options")
        } extra: {
            if let left = timeLine {
                Text(left).style(.body.digits)
            }
        } content: {
            if isRecord {
                EmptyBox("Albus couldn't add this one to your plan", line: "What you did on it is kept here.")
                instructions
                markings
            } else {
                instructions
                if steps.isEmpty {
                    // An empty list, not a warning: nothing has gone wrong yet.
                    EmptyBox("No steps yet") {
                        AlbusButton(title: "Add a step", isSmall: true, hugs: true) { addingStep = true }
                    }
                } else if isEveryStepDone {
                    AlbusBox(title: "Every step is done", line: "Hand it in and take the evening back.",
                             bloom: 1, size: 64)
                }
                markIt
                markings
            }
            plan
        }
        // Asked before, not undone after. Nothing here is recoverable, and a
        // plan represents real work the student did on top of it.
        .question("Delete this assignment?",
                  message: "Its plan, scheduled time and saved marking go with it. A marking in progress may still appear in your history. This cannot be undone.",
                  isPresented: $confirmingDelete,
                  choices: [
                      DialogChoice(title: "Delete", kind: .red) {
                          // Dismiss first: the pop starts before the row
                          // disappears, so this screen is never asked to lay
                          // out work that is gone.
                          dismiss()
                          coordinator.deleteAssignment(assignment, context: context,
                                                       focusSession: focusSession,
                                                       availability: preferences.availability)
                      },
                      .cancel("Keep it")
                  ])
        .sheet(isPresented: $showingPaywall) { PaywallScreen() }
        // A sheet, not a push: this screen already has a destination, and two
        // `isPresented` destinations in one scope route through one of them.
        // Leaving it re-places the week (`NotificationSettingsScreen`).
        .sheet(isPresented: $changingStudyHours) {
            NotificationSettingsScreen(isSheet: true)
        }
        .sheet(item: $editing) { draft in
            StepEditorSheet(draft: draft) { saved in
                guard let step = steps.first(where: { $0.id == saved.id }) else { return }
                coordinator.updateStep(step, title: saved.title, minutes: saved.minutes,
                                       context: context, availability: preferences.availability)
            } onDelete: {
                guard let step = steps.first(where: { $0.id == draft.id }) else { return }
                coordinator.deleteStep(step, context: context,
                                       availability: preferences.availability)
            }
        }
        .sheet(isPresented: $addingStep) {
            StepEditorSheet(draft: .empty) { saved in
                coordinator.addStep(to: assignment, title: saved.title, minutes: saved.minutes,
                                    context: context, availability: preferences.availability)
            }
        }
        .fullScreenCover(item: $focusing) { record in
            FocusModeScreen(record: record)
        }
        // Pushed, not presented.
        //
        // This used to open `GradeSheet` — a `Form` in a sheet that could not
        // upload a file, could not photograph a rubric and never asked how the
        // student's course marks, so "Mark my work" meant two different
        // products depending on whether you tapped it here or in Tools. There
        // is one grader now, and it arrives knowing which assignment it is on.
        .navigationDestination(isPresented: $grading) {
            Screen { GraderScreen(assignment: assignment) }
        }
        .sheet(item: $viewingGrade) { GradeResultView(grading: $0) }
        .sheet(isPresented: $reordering) {
            StepReorderSheet(steps: steps) { source, destination in
                coordinator.moveSteps(in: assignment, from: source, to: destination,
                                      context: context, availability: preferences.availability)
            }
        }
    }

    /// Opens Focus Mode on the block the scheduler placed for this step, or a
    /// fresh one starting now when the student got there early.
    private func start(_ step: Subtask) {
        focusing = coordinator.session(toStart: step, context: context)
    }

    // MARK: - The window

    private var isEveryStepDone: Bool { !steps.isEmpty && doneCount == steps.count }

    /// The task's own page wears its course's colour, and its plant grows a
    /// leaf for each step.
    private var window: WindowLook {
        let day = DeadlineText.day(assignment.deadline)
        let due = assignment.deadline < .now ? "Overdue · \(day)" : "Due \(day)"
        var lines = ["\(assignment.course?.displayName ?? "General") · \(due)"]
        if isRecord, let rubric = assignment.rubric {
            lines.append("Marked against \(rubric.name)")
        } else if assignment.priorityValue == .high {
            lines.append("High priority")
        }
        let count = steps.isEmpty ? nil : "\(doneCount) of \(steps.count) steps" + (isRecord ? " done" : "")
        return WindowLook(
            tone: .subject(subject),
            top: .back("Home", label: "Back to home") { dismiss() },
            title: assignment.title,
            line: lines.joined(separator: "\n"),
            boldLine: count,
            figure: .plant(subject, steps: steps.count, done: doneCount),
            bottomSpace: 36)
    }

    private var timeLine: String? {
        if isRecord {
            return focusedMinutes > 0 ? "\(DurationText.short(minutes: focusedMinutes)) focused" : nil
        }
        return remainingMinutes > 0 ? "\(DurationText.short(minutes: remainingMinutes)) left" : nil
    }

    /// What the student wrote down from the teacher.
    @ViewBuilder private var instructions: some View {
        if let notes = assignment.notes, !notes.isEmpty {
            Text(notes)
                .style(.body)
                .foregroundStyle(Tokens.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .box()
        }
    }

    // MARK: - Marking

    /// Marking, offered whenever there is an assignment to mark.
    ///
    /// It used to appear only once the assignment was finished, or had been
    /// marked before. That is the wrong way round: the moment a student most
    /// wants a grade is on the draft, while there is still time to act on it —
    /// and a finished piece is the one case where feedback arrives too late to
    /// change anything. The gate also meant the second entry point could not
    /// be reached at all in a fresh account, which is why it went so long
    /// without anyone noticing it opened a different grader.
    private var markIt: some View {
        let isMarked = !previousMarkings.isEmpty
        return RowBox(assignment.rubric?.name ?? "Mark it against a rubric",
                      line: isMarked ? "Marked before" : nil,
                      trailing: {
                          AlbusButton(title: isMarked ? "Mark it again" : "Mark my work",
                                      kind: isEveryStepDone ? .main : .soft,
                                      isSmall: true, hugs: true) { grading = true }
                              .fixedSize()
                              .accessibilityIdentifier("markMyWork")
                      })
    }

    private var previousMarkings: [Grading] {
        assignment.gradings.sorted { $0.createdAt > $1.createdAt }
    }

    /// Each time this was marked. A record keeps its own to read, and is not
    /// marked again.
    @ViewBuilder private var markings: some View {
        let previous = previousMarkings
        if !previous.isEmpty {
            if isRecord { SectionTitle("Marked before") }
            VStack(spacing: 0) {
                ForEach(previous) { grade in
                    Button { viewingGrade = grade } label: {
                        ListRow(grade.createdAt.formatted(.dateTime.month().day().hour().minute())) {
                            HStack(spacing: 14) {
                                if let score = grade.scoreText {
                                    Text(score)
                                        .style(.bodyBold.digits)
                                        .foregroundStyle(Tokens.Palette.ink)
                                } else {
                                    Text("Comments")
                                        .style(.body)
                                        .foregroundStyle(Tokens.Palette.grey)
                                }
                                RowArrow()
                            }
                        }
                    }
                    .buttonStyle(PressStyle())
                }
            }
            .box(isTight: true)
        }
    }

    // MARK: - Plan

    @ViewBuilder private var plan: some View {
        if !steps.isEmpty {
            if isRecord {
                SectionTitle("Steps")
            } else {
                SectionTitle("Albus's plan") { editPlan }
            }

            if isWritingSteps {
                AlbusBox(title: "Albus is writing more specific steps", line: "You can start on these now.",
                         titleStyle: .bodyStrong)
            }
            if unplacedCount > 0 {
                // Said plainly rather than hidden: the student needs to move the
                // deadline, cut scope, or study more hours, and none of those
                // decisions are the app's to make quietly.
                doesNotFitBox
            }

            // Usable from the first moment, even while the AI is still
            // writing steps of its own.
            let tools = toolsByStep
            ForEach(stepGroups) { group in
                if group.isOpen, let (index, step) = group.steps.first {
                    StepBox(step: step, number: index + 1, tools: tools[step.id] ?? [],
                            isNext: step.id == nextStepID, isReadOnly: isRecord,
                            onToggleDone: { toggleDone(step) },
                            onStartSession: { start(step) },
                            onEdit: { edit(step) },
                            onTap: { tap(step) })
                } else {
                    VStack(spacing: 0) {
                        ForEach(group.steps, id: \.step.id) { index, step in
                            StepLine(step: step, number: index + 1, isReadOnly: isRecord,
                                     onToggleDone: { toggleDone(step) },
                                     onTap: { tap(step) })
                        }
                    }
                    .box(isTight: true)
                }
            }
        }
    }

    private var editPlan: some View {
        var rows = [MenuRow(id: 0, title: "Add a step", icon: .plus) { addingStep = true }]
        if steps.count > 1 {
            rows.append(MenuRow(id: 1, title: "Reorder", icon: .reorder) {
                // The reorder sheet holds these steps: they stay.
                coordinator.claim(assignment)
                reordering = true
            })
        }
        return MenuButton(rows: rows) {
            Icon.more.image(26).frame(width: Tokens.Space.touch, height: Tokens.Space.touch)
        }
        .accessibilityLabel("Edit plan")
    }

    /// Steps in a row share a box; the one to do now, and one the student
    /// opened, each have their own.
    private struct StepGroup: Identifiable {
        var steps: [(index: Int, step: Subtask)]
        let isOpen: Bool
        var id: UUID { steps[0].step.id }
    }

    private var stepGroups: [StepGroup] {
        steps.enumerated().reduce(into: [StepGroup]()) { groups, pair in
            let isOpen = pair.element.id == nextStepID || pair.element.id == expanded
            if !isOpen, let last = groups.last, !last.isOpen {
                groups[groups.count - 1].steps.append((pair.offset, pair.element))
            } else {
                groups.append(StepGroup(steps: [(pair.offset, pair.element)], isOpen: isOpen))
            }
        }
    }

    private func toggleDone(_ step: Subtask) {
        coordinator.setCompleted(step, step.completedAt == nil, context: context,
                                 availability: preferences.availability)
    }

    private func edit(_ step: Subtask) {
        // The editor holds this step: it stays.
        coordinator.claim(assignment)
        editing = StepDraft(step)
    }

    private func tap(_ step: Subtask) {
        withAnimation(Tokens.Motion.quick) { expanded = expanded == step.id ? nil : step.id }
    }

    /// The phone's steps are in place, and the AI's could still replace them.
    private var isWritingSteps: Bool { coordinator.isWritingSteps(assignment) }
}

/// A step's number, or its tick. Tapping it marks the step done, or opens it
/// again; it is the only thing on a closed row that does.
private struct StepMark: View {
    let step: Subtask
    let number: Int
    var isNext = false
    /// In its own box, where the number is as dark as the title.
    var isStrong = false
    let isReadOnly: Bool
    let action: () -> Void

    var body: some View {
        let isDone = step.completedAt != nil
        Button(action: action) {
            Group {
                if isDone {
                    DoneTick()
                } else {
                    Text("\(number)")
                        .style(isStrong ? .boxTitle : .number)
                        .foregroundStyle(isStrong ? Tokens.Palette.ink : Tokens.Palette.grey)
                }
            }
            .frame(width: 22, alignment: .leading)
            .contentShape(Rectangle().inset(by: -12))
        }
        .buttonStyle(PressStyle())
        .disabled(isReadOnly)
        .accessibilityLabel("Step \(number)")
        .accessibilityValue(isDone ? "Completed" : isNext ? "Next up" : "Not started")
        .accessibilityHint(isReadOnly ? "" : isDone ? "Double tap to mark as not done" : "Double tap to mark as done")
    }
}

/// One closed step: a line in a box of them.
private struct StepLine: View {
    let step: Subtask
    let number: Int
    /// A record's step: shown, never ticked, started or edited.
    let isReadOnly: Bool
    let onToggleDone: () -> Void
    let onTap: () -> Void

    var body: some View {
        let isDone = step.completedAt != nil
        HStack(spacing: 14) {
            StepMark(step: step, number: number, isReadOnly: isReadOnly, action: onToggleDone)
            Button(action: onTap) {
                HStack(spacing: 10) {
                    Text(step.title)
                        .style(isDone ? .body : .bodyStrong)
                        .foregroundStyle(isDone ? Tokens.Palette.grey : Tokens.Palette.ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !isDone || isReadOnly {
                        Text(DurationText.short(minutes: step.estimatedMinutes))
                            .style(.line.digits)
                            .foregroundStyle(Tokens.Palette.grey)
                    }
                }
                .padding(.vertical, 6)
                .frame(minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .accessibilityHint("Shows more about this step")
        }
    }
}

/// The step to do now, or one the student opened, with what helps.
private struct StepBox: View {
    let step: Subtask
    let number: Int
    /// Handed down rather than derived here — see `toolsByStep`.
    let tools: [StudyTool]
    let isNext: Bool
    let isReadOnly: Bool
    let onToggleDone: () -> Void
    let onStartSession: () -> Void
    let onEdit: () -> Void
    let onTap: () -> Void

    private var isDone: Bool { step.completedAt != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                StepMark(step: step, number: number, isNext: isNext, isStrong: true,
                         isReadOnly: isReadOnly, action: onToggleDone)
                Button(action: onTap) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(step.title)
                            .style(.boxTitle)
                            .foregroundStyle(isDone ? Tokens.Palette.grey : Tokens.Palette.ink)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        // The button below says it for the step to do now.
                        if !isNext {
                            Text(DurationText.short(minutes: step.estimatedMinutes))
                                .style(.line.digits)
                                .foregroundStyle(Tokens.Palette.grey)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .disabled(isNext)
            }

            if let guidance = step.guidance, !guidance.isEmpty {
                Text(guidance)
                    .style(.body)
                    .foregroundStyle(Tokens.Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
            }
            if let code = step.criterionCode {
                Text("Serves criterion \(code)")
                    .style(.line)
                    .foregroundStyle(Tokens.Palette.grey)
                    .padding(.top, 2)
            }
            if !tools.isEmpty, !isDone {
                VStack(spacing: 8) {
                    ForEach(tools) { ToolChip(tool: $0) }
                }
                .padding(.top, 14)
            }

            if isNext {
                // Starting a session opens Focus Mode; it never completes the
                // step by itself.
                AlbusButton(title: "Start \(DurationText.short(minutes: step.estimatedMinutes)) session",
                            icon: .play, action: onStartSession)
                    .padding(.top, 16)
                HStack(spacing: 10) {
                    AlbusButton(title: "Mark done", kind: .soft, isHalf: true, action: onToggleDone)
                    AlbusButton(title: "Edit step", kind: .soft, isHalf: true, action: onEdit)
                }
                .padding(.top, 10)
            } else if !isReadOnly {
                AlbusButton(title: "Edit step", kind: .soft, isSmall: true, action: onEdit)
                    .padding(.top, 16)
            }
        }
        .box()
    }
}
