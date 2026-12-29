import SwiftUI
import SwiftData
import PhotosUI
import AlbusCore

/// Albus Grader — the first-party tool.
///
/// Two questions, in the order a student can answer them:
///   1. What am I marking?      — an assignment, a file, photos, or pasted text
///   2. What against?           — a saved rubric, one you upload, or nothing
///   …then it is marked.
///
/// **Step 2 is what makes a real grade possible.** A rubric says what it is
/// marked out of — its total is required when it is written — so marks come
/// back on the course's own scale without asking for it again. And rather than
/// refusing to mark work with no rubric on file, the student can hand one
/// over, or accept a blind reading that is clearly labelled as not a grade.
struct GraderScreen: View {
    @Environment(\.modelContext) private var context
    @Environment(AccountDeletion.self) private var accountDeletion
    @Environment(LocalAccount.self) private var localAccount
    @Environment(\.dismiss) private var dismiss
    /// Owns the marking, so it carries on if the student leaves this screen.
    @Environment(MarkingCoordinator.self) private var marking

    /// Opened from an assignment rather than from Tools.
    ///
    /// There were two graders until this existed: this screen, and a `Form`
    /// sheet on the task detail page that could not upload, could not
    /// photograph a rubric and never asked how the student's course marks — so
    /// the same button meant two different products depending on where it was
    /// pressed. One flow, entered from either place.
    var assignment: Assignment?

    @Query(sort: \Assignment.deadline) private var assignments: [Assignment]
    @Query(sort: \Rubric.updatedAt, order: .reverse) private var rubrics: [Rubric]
    @Query(sort: \Grading.createdAt, order: .reverse) private var gradings: [Grading]

    /// Where the student is in the flow. One value, so back always means back.
    enum Stage: Equatable {
        case start, work, rubric, marking, result
    }

    /// Where a Grader opened from an assignment stands, given whether the
    /// plan has a marking to spend.
    ///
    /// The assignment answers "what am I marking?" already, so the flow can
    /// start at the work rather than at a chooser with one obvious answer
    /// pre-ticked. But only with a marking to spend: the first screen is the
    /// one that says marking needs Plus or Pro, or that this week's are used
    /// up, and skipping it let a student fill in the whole flow and be turned
    /// away only when they pressed mark.
    ///
    /// Asked as the screen opens, from the plan on the phone, and again once
    /// the server has answered, because the phone's plan can be behind either
    /// way. A student who has just bought Plus can arrive still showing Free,
    /// and one whose last marking went on another phone can arrive still
    /// showing one left. The second answer moves them on or back, but never
    /// off work they have started.
    static func taskEntryStage(_ stage: Stage, hasMarking: Bool, workStarted: Bool) -> Stage {
        switch stage {
        case .start where hasMarking: .work
        case .work where !hasMarking && !workStarted: .start
        default: stage
        }
    }

    /// Whether the student has begun giving the work: typed or pasted it, or
    /// is choosing or reading a file or photo of it, or has chosen one that
    /// couldn't be read. A chosen photo counts from the moment it is picked
    /// (`photo`): a refresh landing then must not hide it.
    private var workStarted: Bool {
        !work.text.isEmpty || work.isReading || work.failure != nil
            || importing || workPhotoPicking || photo != nil
    }

    @State private var stage: Stage = .start
    /// The grader's allowance comes from the one call that answers for the
    /// whole app, not from a grader-specific meter. `grading_allowance()` used
    /// to be that meter and it reported only this feature — which is how it
    /// ended up counting differently from the gate that refuses.
    @Environment(EntitlementService.self) private var entitlements
    @Environment(Preferences.self) private var preferences
    /// Set when "Mark my work" was pressed with the AI not allowed.
    @State private var askingAI = false

    // What is being marked.
    @State private var chosenAssignment: Assignment?
    @State private var work = WorkInput()
    @State private var importing = false
    @State private var photo: PhotosPickerItem?
    @State private var workPhotoPicking = false

    // What it is marked against.
    @State private var chosenRubric: Rubric?
    @State private var acceptedBlind = false
    /// Positions of the chosen rubric's criteria the student left out of this
    /// marking. Empty marks them all; cleared when another rubric is chosen.
    @State private var leftOutCriteria: Set<Int> = []
    @State private var editingRubric: RubricDraft?
    @State private var rubricPhotoPicking = false
    @State private var rubricPhoto: PhotosPickerItem?
    /// Reads a photo of a rubric; only the one chosen last counts.
    @State private var rubricScan = WorkInput()
    @State private var syncFailure: String?
    /// Set when a new rubric was asked for with the plan's rubrics used up.
    @State private var rubricLimitReached: Int?

    @State private var failure: GradingService.Failure?
    @State private var result: Grading?
    @State private var showingPaywall = false

    /// Which line the marking screen is on, whether the cactus is breathing,
    /// and how it is reacting to the line that just changed.
    @State private var beat = 0
    @State private var breathing = false
    @State private var glance: Glance = .still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The marking breath, unless the student has asked for less motion.
    /// Read where the cactus is drawn, so turning Reduce Motion on
    /// mid-marking stops it.
    private var breathes: Bool { breathing && !reduceMotion }
    /// This screen opened on a marking another one started, and the student
    /// came back to watch it finish.
    @State private var resumedJob = false

    /// What this grading will be called in history.
    ///
    /// The work itself is deliberately never stored, so without a label a list
    /// of past gradings is a column of identical dates. The assignment's title
    /// when there is one, otherwise where the text came from — a filename, a
    /// photo — and nothing at all for text pasted straight in, which the server
    /// then names for us.
    private var workTitle: String? {
        chosenAssignment?.title ?? work.label
    }

    /// Blind is the absence of a rubric, however the student got here — they
    /// picked none, or the assignment they chose has none on file.
    private var isBlind: Bool {
        chosenRubric == nil && (chosenAssignment?.rubric == nil)
    }

    /// Whether the rubric needs its total before it can be marked
    /// (`needsTotal(isBlind:markingTotal:)`).
    private var needsTotal: Bool {
        Self.needsTotal(isBlind: isBlind, markingTotal: markingTotal)
    }

    /// What this marking will be out of, for the criteria actually being
    /// marked (`markingTotal(rubricTotal:criterionMarks:narrowed:)`).
    private var markingTotal: Int? {
        guard let rubric = chosenRubric ?? chosenAssignment?.rubric else { return nil }
        let items = rubric.sortedItems
        // Only the chosen rubric can be narrowed; an assignment's is marked whole.
        let chosen = rubric === chosenRubric ? criteriaToMark : nil
        let marked = chosen.map { positions in
            positions.filter(items.indices.contains).map { items[$0] }
        } ?? items
        return Self.markingTotal(rubricTotal: rubric.totalMarks,
                                 criterionMarks: marked.map(\.marks),
                                 narrowed: chosen != nil)
    }

    /// Whether marking has to wait for the rubric's total. There is no
    /// question about the scale any more: a rubric's total is required when it
    /// is written, so asking again before every marking was asking twice
    /// (owner, 6 Dec 2026). Only a rubric saved before that can still be
    /// missing one, and the student adds it in the rubric's own editor rather
    /// than typing a scale that is thrown away after one marking. Blind is
    /// never given marks, so it never needs a total.
    static func needsTotal(isBlind: Bool, markingTotal: Int?) -> Bool {
        !isBlind && markingTotal == nil
    }

    /// Whether the student may tick only some of a rubric's criteria: only
    /// when every one carries marks the server would hold. The total of a
    /// narrowed marking is the ticked criteria's sum, and the server drops
    /// the whole sheet's total for one, so ticking criteria without marks
    /// would leave the marking with no scale at all.
    static func canNarrow(criterionMarks: [Int?]) -> Bool {
        criterionMarks.count > 1
            && criterionMarks.allSatisfy { $0.map { (1...Rubric.maxMarks).contains($0) } ?? false }
    }

    /// The scale a marking comes back on (`Rubric.markedOutOf`), so the app
    /// starts a marking only when the marker will know the answer.
    static func markingTotal(rubricTotal: Int?, criterionMarks: [Int?], narrowed: Bool) -> Int? {
        Rubric.markedOutOf(total: rubricTotal, criterionMarks: criterionMarks, narrowed: narrowed)
    }

    /// What the waiting screen describes: the marking this screen started, or,
    /// back on one already running, that one.
    private var markingIsBlind: Bool {
        resumedJob ? (marking.current?.isBlind ?? isBlind) : isBlind
    }

    var body: some View {
        // Not a `Group`, which hands what follows to each page in turn: moving
        // from one step to the next would then count as leaving the Grader.
        ZStack {
            if stage == .result, let result {
                GradeResultView(grading: result) { afterResult }
            } else {
                flow
            }
        }
        .task {
            // Back while a marking is still running: watch that one finish
            // rather than start a new flow beside it.
            if marking.current != nil, stage == .start {
                resumedJob = true
                stage = .marking
                return
            }
            // Asked twice (`taskEntryStage`): from the plan on the phone as the
            // screen opens, and again once the server has answered.
            var arrivedFromTask = false
            if let assignment, chosenAssignment == nil {
                choose(assignment)
                arrivedFromTask = true
                stage = Self.taskEntryStage(stage, hasMarking: grader.hasAny,
                                            workStarted: workStarted)
            }
            await entitlements.refresh()
            if arrivedFromTask {
                stage = Self.taskEntryStage(stage, hasMarking: grader.hasAny,
                                            workStarted: workStarted)
            }
        }
        .onAppear { marking.isWatched = true }
        .onDisappear { marking.isWatched = false }
        .onChange(of: marking.lastOutcome) { _, outcome in
            // Only for a marking this screen came back to. One it started
            // itself is finished by `submit()`.
            guard resumedJob, stage == .marking, let outcome else { return }
            resumedJob = false
            Task { await finish(outcome) }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: stage)
        .sheet(isPresented: $showingPaywall) { PaywallScreen() }
        .sheet(isPresented: $askingAI) {
            AIPermissionView(
                isSheet: true,
                onAllow: {
                    preferences.aiAllowed = true
                    askingAI = false
                    Task { await submit() }
                },
                onNotNow: { askingAI = false })
        }
        .rubricLimitDialog($rubricLimitReached, planName: entitlements.plan.displayName) {
            showingPaywall = true
        }
        .sheet(item: $editingRubric) { draft in
            RubricEditorSheet(draft: draft) { saved in
                RubricWriter.commit(saved, context: context) { syncFailure = $0 }
                // Select what was just written, so the student does not have to
                // find it in a list they were not looking at.
                chosenRubric = rubrics.first { $0.id == saved.id }
                acceptedBlind = false
            }
        }
        .photosPicker(isPresented: $workPhotoPicking, selection: $photo, matching: .images)
        .photosPicker(isPresented: $rubricPhotoPicking, selection: $rubricPhoto, matching: .images)
        // A choice of criteria belongs to the rubric it was made on.
        .onChange(of: chosenRubric?.id) { leftOutCriteria = [] }
        .onChange(of: rubricPhoto) { _, item in
            guard let item else { return }
            rubricPhoto = nil // so that the same photo can be chosen once more
            rubricScan.words { try await item.loadTransferable(type: Data.self) } use: { scanned in
                switch scanned {
                case .failure:
                    syncFailure = "No words found in that photo of the rubric. Try one in good light with the page flat, or paste it."
                case .success(let text):
                    // Straight into the editor rather than saved silently: OCR of a
                    // photographed handout is worth a glance before it becomes the
                    // thing a grade is based on.
                    var draft = RubricDraft.empty
                    draft.body = text.cappedForServer(Rubric.maxBodyCharacters)
                    draft.name = "Photographed rubric"
                    edit(draft)
                }
            }
        }
        // `.text` lets a rich-text file be picked too. That one isn't read, and
        // the message says what to use instead, which a greyed-out file can't.
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.pdf, .plainText, .text],
                      allowsMultipleSelection: false) { work.readFile($0) }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            photo = nil // so that the same photo can be chosen once more
            work.readPhoto { try await item.loadTransferable(type: Data.self) }
        }
    }

    /// Every stage that is a question rather than an answer. Each is a page of
    /// its own, so each opens at its top.
    @ViewBuilder private var flow: some View {
        switch stage {
        case .start: startPage
        case .work: workPage
        case .rubric: rubricPage
        case .marking: markingPage
        case .result: failurePage
        }
    }

    private var back: WindowLook.TopRow { .back(nil, label: "Back") { dismiss() } }

    // MARK: - 0 · Start

    private var startPage: some View {
        WindowPage(startWindow) {
            if entitlements.refreshFailed {
                EntitlementRefreshNotice()
            }
            historyLink

            SectionTitle("How it works", isFirst: gradings.isEmpty && !entitlements.refreshFailed)
            VStack(spacing: 0) {
                ForEach(Array(["Give me the work", "Say what marks it", "Get the marks back"].enumerated()),
                        id: \.offset) { index, step in
                    HStack(spacing: 14) {
                        Text("\(index + 1)")
                            .style(.number)
                            .foregroundStyle(Tokens.Palette.grey)
                            .frame(width: 22, alignment: .leading)
                        Text(step)
                            .style(.bodyStrong)
                            .foregroundStyle(Tokens.Palette.ink)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 46)
                    .accessibilityElement(children: .combine)
                }
            }
            .box(isTight: true)
            PageLine("Your teacher's mark may differ.")
        }
        // The plan warning arrives and leaves with its own short move; nothing
        // changes the flag inside an animation of its own.
        .animation(Tokens.Motion.quick, value: entitlements.refreshFailed)
    }

    /// No model is named anywhere in the Grader. Which one marks is ours to
    /// change, and the student is choosing a marking, not a model.
    private var startWindow: WindowLook {
        guard grader.hasAny else { return blockedWindow }
        return WindowLook(top: back, title: "Albus Grader",
                          // The allowance in the plan's own terms: one number
                          // from one window, the one the server enforces.
                          line: grader.remaining.map { "\($0) left this week" } ?? "No plan limit",
                          figure: .albus(),
                          button: AlbusButton(title: "Grade a piece of work", kind: .white, hugs: true) {
                              stage = .work
                          })
    }

    /// Everything marked before.
    ///
    /// Shown even when a student is out of gradings — that is precisely when
    /// they want to reread the one they have, and it is the only thing on the
    /// screen they can still do.
    @ViewBuilder private var historyLink: some View {
        if !gradings.isEmpty {
            markedWork(line: gradings.count == 1 ? "1 grading, kept" : "\(gradings.count) gradings, kept")
        }
    }

    private func markedWork(line: String? = nil) -> some View {
        NavigationLink {
            Screen { GradingHistoryScreen() }
        } label: {
            RowBox("Marked work", line: line, trailing: { RowArrow() })
        }
        .buttonStyle(PressStyle())
    }

    // MARK: - 1 · The work

    private var workPage: some View {
        WindowPage(WindowLook(top: back, title: "What am I marking?", bottomSpace: 22)) {
            // Arriving from an assignment answers this question before the
            // student sees the screen, so its row is already lit.
            if !markableAssignments.isEmpty {
                pickList {
                    ForEach(markableAssignments) { assignment in
                        let rubric = assignment.rubric != nil ? "Rubric on file" : "No rubric saved"
                        // Finished work is listed on purpose; without the word,
                        // a student wonders why a task they completed is here.
                        pickRow(assignment.title,
                                line: assignment.statusValue == .completed ? "Finished · \(rubric)" : rubric,
                                isOn: chosenAssignment?.id == assignment.id) { choose(assignment) }
                    }
                }
            }

            SectionTitle("Add the work below", isFirst: markableAssignments.isEmpty)
            pair {
                importBox("Upload a file", line: "PDF or plain text", icon: .file) { importing = true }
                importBox("Choose a photo", line: "Clear handwriting works best", icon: .photo) { workPhotoPicking = true }
            }

            if work.isReading {
                HStack(spacing: 12) {
                    WorkingLine(text: "Reading it…")
                    Spacer(minLength: 0)
                    // A photo can take long to come from iCloud. A text that is
                    // there already doesn't have to wait for it.
                    if !work.text.isEmpty {
                        AlbusButton(title: "Keep my text", kind: .soft, isSmall: true, hugs: true) { work.useTheBox() }
                    }
                }
                .padding(.vertical, -8)
                .box()
            }
            if let unread = work.failure {
                ProblemBox(title: unread.headline(fromPhoto: work.failedPhoto),
                           message: unread.message(fromPhoto: work.failedPhoto)) {
                    if work.failedPhoto {
                        AlbusButton(title: "Choose another photo", isSmall: true, hugs: true) { workPhotoPicking = true }
                    } else {
                        AlbusButton(title: "Choose another file", isSmall: true, hugs: true) { importing = true }
                    }
                    // An older text may still be in the box. Using it is a choice.
                    AlbusButton(title: work.text.isEmpty ? "Paste instead" : "Keep my text",
                                kind: .soft, isSmall: true, hugs: true) { work.useTheBox() }
                }
            }
            // An unread file stands where the empty box was, until the student
            // says they will paste.
            if work.failure == nil || !work.text.isEmpty {
                Field("Or paste it", hint: readLine) {
                    FieldEditor(prompt: "", text: $work.text, minHeight: 92)
                        .accessibilityLabel("Or paste it")
                }
            }

            AlbusButton(title: "Continue", isEnabled: work.canContinue) { stage = .rubric }
                .padding(.top, 18)
        }
    }

    private var readLine: String? {
        guard let label = work.label, !work.text.isEmpty else { return nil }
        return "Read \(label) — \(work.wordCount) words."
    }

    /// What the picker offers, and why it is not simply "active work".
    ///
    /// **Finished work stays markable for a month.** Filtering to `.active`
    /// dropped an assignment out of this list at the exact moment it became
    /// most worth marking — a student ticks the last step, taps Mark my work,
    /// and the thing they just finished is the one option missing.
    ///
    /// **Whatever the screen was opened with is always first, and never cut.**
    /// Arriving from an assignment pre-selects it in `.task`, but the checkmark
    /// is drawn by its row, which only exists for work in this list. An
    /// assignment that was finished, or sat past the cap, was selected with
    /// nothing on screen saying so — indistinguishable from a broken button.
    private var markableAssignments: [Assignment] {
        Self.markable(from: assignments, chosen: chosenAssignment)
    }

    /// The rule above, as a function of its inputs so it can be tested.
    ///
    /// Twelve rather than six: Plus allows ten open at once and Pro has no cap,
    /// so six silently hid work on both paid plans.
    static func markable(from all: [Assignment],
                         chosen: Assignment?,
                         now: Date = .now,
                         keepFinishedFor: TimeInterval = 30 * 24 * 60 * 60,
                         limit: Int = 12) -> [Assignment] {
        let active = all.filter { $0.statusValue == .active }
        let recentlyFinished = all
            .filter { $0.statusValue == .completed
                      && $0.updatedAt > now.addingTimeInterval(-keepFinishedFor) }
            .sorted { $0.updatedAt > $1.updatedAt }

        var shown = active + recentlyFinished
        if let chosen {
            shown.removeAll { $0.id == chosen.id }
            shown.insert(chosen, at: 0)
        }
        return Array(shown.prefix(limit))
    }

    // MARK: - 2 · The rubric

    private var rubricPage: some View {
        WindowPage(WindowLook(top: back, title: "What should I mark it against?", bottomSpace: 22)) {
            // A rubric written here that the server turned away, or a photo
            // Albus could not read. Both were set and never shown: a rubric
            // past the plan's limit looked saved, and a failed photo did
            // nothing at all.
            if let syncFailure {
                ProblemBox(sentence: syncFailure)
            }
            if rubrics.isEmpty { addRubric }

            pickList {
                ForEach(rubrics.prefix(6)) { rubric in
                    pickRow(rubric.name, line: rubric.summary, isOn: chosenRubric?.id == rubric.id) {
                        chosenRubric = rubric
                        acceptedBlind = false
                    }
                }
                // Blind is offered, never defaulted into silently.
                pickRow("No extra rubric",
                        line: "Albus uses your task's saved rubric if it has one. Otherwise, "
                            + "you get feedback without a grade or marks.",
                        isOn: acceptedBlind) {
                    acceptedBlind = true
                    chosenRubric = nil
                }
            }

            if let rubric = chosenRubric,
               Self.canNarrow(criterionMarks: rubric.sortedItems.map(\.marks)) {
                criteriaPicker(rubric.sortedItems)
            }

            if needsTotal {
                ProblemBox(message: "This rubric doesn't say what it's marked out of yet.") {
                    AlbusButton(title: "Add its total", isSmall: true, hugs: true, isEnabled: canMark) { afterRubric() }
                }
            }

            if !rubrics.isEmpty {
                SectionTitle("Or add one")
                addRubric
            }

            if !needsTotal {
                AlbusButton(title: "Mark my work", isEnabled: canMark) { afterRubric() }
                    .padding(.top, 18)
            }
        }
    }

    private var canMark: Bool {
        (chosenRubric != nil || acceptedBlind || chosenAssignment?.rubric != nil)
            && criteriaToMark != []
    }

    /// The same editor and the same writer the Rubrics tab uses, so a rubric
    /// added here is a real saved rubric rather than a one-off that vanishes
    /// after marking.
    private var addRubric: some View {
        pair {
            importBox("Type or paste a rubric", icon: .file) { whenRoomForRubric { edit(.empty) } }
            importBox("Choose a photo of a rubric", icon: .photo) { whenRoomForRubric { rubricPhotoPicking = true } }
        }
    }

    /// Straight to marking, or, for a rubric saved before totals were
    /// required, into its editor to add one. Saving it selects it, and the
    /// button then marks.
    private func afterRubric() {
        if needsTotal, let rubric = chosenRubric ?? chosenAssignment?.rubric {
            edit(RubricDraft(rubric))
        } else {
            startMarking()
        }
    }

    /// Marking is the AI; nothing is sent until the student allows it.
    private func startMarking() {
        if preferences.mayUseAI { Task { await submit() } } else { askingAI = true }
    }

    /// The chosen rubric's criteria, each ticked to be marked. Leaving one out
    /// marks the work on the rest only, and the total is theirs.
    @ViewBuilder private func criteriaPicker(_ items: [RubricItem]) -> some View {
        SectionTitle("Criteria to mark")
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                let isOn = !leftOutCriteria.contains(index)
                Button {
                    if isOn { leftOutCriteria.insert(index) } else { leftOutCriteria.remove(index) }
                } label: {
                    HStack(spacing: 16) {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isOn ? Tokens.Palette.violet : .clear)
                            .strokeBorder(isOn ? .clear : Tokens.Palette.mark, lineWidth: 1.5)
                            .overlay { if isOn { Icon.check.image(15).foregroundStyle(.white) } }
                            .frame(width: 24, height: 24)
                        Text(item.displayName)
                            .style(isOn ? .bodyStrong : .body)
                            .foregroundStyle(isOn ? Tokens.Palette.ink : Tokens.Palette.grey)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(Self.criterionDetail(marks: item.marks, guidance: item.guidance))
                            .style(.line.digits)
                            .foregroundStyle(Tokens.Palette.grey)
                    }
                    .padding(.vertical, 6)
                    .frame(minHeight: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .box(isTight: true)
    }

    static func criterionDetail(marks: Int?, guidance: String?) -> String {
        if let marks { return marks == 1 ? "1 mark" : "\(marks) marks" }
        return guidance?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "No marks set"
    }

    /// What this marking sends as its criteria (`criteriaToMark(count:leftOut:)`).
    /// Only while the criteria can be ticked at all: a choice made before the
    /// rubric lost a criterion's marks is not sent from behind a hidden list.
    private var criteriaToMark: [Int]? {
        Self.criteriaToMark(criterionMarks: chosenRubric?.sortedItems.map(\.marks) ?? [],
                            leftOut: leftOutCriteria)
    }

    /// The same, from the criteria's marks: a selection counts only while
    /// `canNarrow` shows the list, so one made before a criterion lost its
    /// marks (the editor can do that) is dropped rather than sent unseen.
    static func criteriaToMark(criterionMarks: [Int?], leftOut: Set<Int>) -> [Int]? {
        guard canNarrow(criterionMarks: criterionMarks) else { return nil }
        return criteriaToMark(count: criterionMarks.count, leftOut: leftOut)
    }

    /// The positions of the criteria to mark, in the rubric's own order, which
    /// is the order the server stores them in (`upsert_rubric`). Nil when all
    /// of them are marked: the server then marks the whole rubric, exactly as
    /// before this choice existed. Empty when every one was left out, which
    /// the Grader does not let through.
    static func criteriaToMark(count: Int, leftOut: Set<Int>) -> [Int]? {
        guard count > 1, !leftOut.isEmpty else { return nil }
        return (0..<count).filter { !leftOut.contains($0) }
    }

    /// The only way into the rubric editor. A photo still being read is dropped
    /// at once, so it can't replace what is being written.
    private func edit(_ draft: RubricDraft) {
        rubricScan.clear()
        editingRubric = draft
    }

    /// Runs `start` when the plan has room for one more rubric. When it has
    /// not, the plan says so now: the server would turn the rubric away once
    /// written, so nothing could be marked against it.
    private func whenRoomForRubric(_ start: () -> Void) {
        if let limit = entitlements.rubricLimit(reachedBy: rubrics.count) {
            rubricLimitReached = limit
        } else {
            syncFailure = nil
            start()
        }
    }

    // MARK: - 3 · Marking

    /// Thirty to forty seconds is a long time to look at a spinner.
    ///
    /// The lines say what the feedback can hold and what happens next, never
    /// what the model is doing at that moment: it does not report progress, so
    /// neither does this. A student who does not read them still gets a screen
    /// that is visibly alive.
    private var markingBeats: [String] {
        markingIsBlind
            ? ["Albus is preparing your feedback.",
               "You can keep using Albus while you wait.",
               "Your feedback can highlight strengths.",
               "It can also suggest what to improve.",
               "Your feedback will appear here when it is ready."]
            : ["Albus is preparing your feedback.",
               "Your rubric guides the feedback.",
               "Any marks are estimates.",
               "Your teacher's mark may differ.",
               "You can keep using Albus while you wait.",
               "Your feedback will appear here when it is ready."]
    }

    private var markingPage: some View {
        GeometryReader { page in
            ScrollView {
                VStack(spacing: 0) {
                    markingWindow
                        .frame(height: markingIsBlind ? max(430, page.size.height * 0.694) : page.size.height)
                    // Known before the result, and what stops a reading being
                    // taken for a grade.
                    if markingIsBlind {
                        ProblemBox(title: GradingBasis.blindTitle, message: GradingBasis.blindLine)
                            .padding(.horizontal, Tokens.Space.edge)
                            .padding(.top, 20)
                            .padding(.bottom, 24)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .windowBar(isLight: true)
        .task {
            breathing = true
            // Stops at the last line rather than looping. Coming back round to
            // "Reading it through" after forty seconds reads as stuck.
            var next = ContinuousClock.now
            while beat < markingBeats.count - 1 {
                // Five seconds a line, measured from the last change, so the
                // glance in between never stretches the wait.
                next += .seconds(5)
                try? await Task.sleep(until: next, clock: .continuous)
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.35)) { beat += 1 }
                // None on the last line: Albus has finished looking, and only
                // breathes until the feedback arrives. Reduce Motion is not
                // checked here, where it could be stale this far into the
                // wait; the cactus reads it where it is drawn.
                if beat < markingBeats.count - 1 {
                    await look(beat.isMultiple(of: 2) ? .nod : .lean)
                }
            }
        }
    }

    private var markingWindow: some View {
        VStack(alignment: .leading, spacing: 0) {
            IconTap(icon: .caretLeft, size: 22, label: "Back") { dismiss() }
                .padding(.leading, -15)
                .padding(.top, 2)

            Balanced {
                Text(markingIsBlind ? "Reading your work" : "Marking against your rubric")
                    .style(.big(34))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityAddTraits(.isHeader)
            .padding(.top, 10)

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Spinner(size: 17).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                // The lines take turns in one place, and every line, unseen,
                // keeps that place as tall as the tallest.
                ZStack(alignment: .topLeading) {
                    ForEach(markingBeats, id: \.self) { line in
                        Text(line).hidden().accessibilityHidden(true)
                    }
                    Text(markingBeats[min(beat, markingBeats.count - 1)])
                        .id(beat)
                        .transition(.opacity)
                }
                .style(.body)
                .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Tokens.Palette.onViolet)
            .padding(.top, 10)

            // Nobody has to watch it: the marking carries on without this
            // screen, and the student hears when it is done.
            AlbusButton(title: "Keep using Albus", kind: .white, hugs: true) { dismiss() }
                .padding(.top, 18)
            Text("This can take a moment. We'll tell you when your feedback is ready.")
                .style(.body)
                .foregroundStyle(Tokens.Palette.onViolet)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            BigAlbus(width: markingIsBlind ? 128 : 210) { size in
                AlbusCactus(size: size, mood: .busy)
                    // A slow breath, not a bounce. The cactus is concentrating.
                    // The repeat only while motion is allowed: turned off, a
                    // plain animation takes over from it, which is what ends it.
                    .scaleEffect(breathes ? 1.03 : 0.98, anchor: .bottom)
                    .animation(breathes ? .easeInOut(duration: 1.6).repeatForever(autoreverses: true)
                                        : .default,
                               value: breathes)
                    // And a glance as each line changes, so half a minute of the
                    // same breath reads as reading rather than as a loop.
                    .rotationEffect(.degrees(reduceMotion ? 0 : glance.angle), anchor: .bottom)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { BigWindowPaper(light: markingIsBlind ? 230 : 350) }
    }

    /// What Albus does as a marking line changes: leans in, as if reading the
    /// work, or gives a small nod. Out and back, under a second.
    private enum Glance {
        case still, lean, nod

        var angle: Double {
            switch self {
            case .still: 0
            case .lean: 3
            case .nod: -2
            }
        }

        /// Each way.
        var duration: Double { self == .lean ? 0.42 : 0.32 }
    }

    private func look(_ kind: Glance) async {
        withAnimation(.easeInOut(duration: kind.duration)) { glance = kind }
        try? await Task.sleep(for: .seconds(kind.duration))
        withAnimation(.easeInOut(duration: kind.duration)) { glance = .still }
    }

    // MARK: - 4 · Result

    /// What to do once the feedback is read.
    @ViewBuilder private var afterResult: some View {
        AlbusButton(title: "Mark something else") { reset() }
            .padding(.top, 12)
        markedWork()
    }

    /// The failure half of the result stage.
    ///
    /// Running out is the one failure a retry cannot fix, so it does not offer
    /// one, and `blockedWindow` says it in full. For the rest, the end of a
    /// flow failed, so this is the whole page: what did not happen, and what
    /// was kept, so nobody fears starting over. Never "it costs nothing": the
    /// phone cannot know whether the attempt used a marking.
    @ViewBuilder private var failurePage: some View {
        if let failure, failure.isAnswerableByUpgrading {
            WindowPage(blockedWindow) { historyLink }
        } else {
            WindowPage(WindowLook(
                tone: .amber, top: back,
                title: failure?.headline ?? "",
                line: failure?.errorDescription,
                figure: .albus(mood: .calm, isWorried: true),
                button: AlbusButton(title: "Try again", hugs: true) { startMarking() }
            )) {
                // Back from another screen, the work this was about is no
                // longer held here, so there is nothing to list.
                if work.text.isEmpty {
                    Button { stage = .work } label: {
                        RowBox("Change something first", trailing: { RowArrow() })
                    }
                    .buttonStyle(PressStyle())
                } else {
                    VStack(spacing: 0) {
                        keptRow("Work", work.label.map { "\($0) · \(work.wordCount) words" } ?? "\(work.wordCount) words")
                        keptRow("Rubric", chosenRubric?.name ?? "None")
                        AlbusButton(title: "Change something first", kind: .soft, isSmall: true) { stage = .work }
                            .padding(.top, 14)
                    }
                    .box()
                }
                historyLink
            }
            .onAppear {
                if let failure { AccessibilityNotification.Announcement(failure.headline).post() }
            }
        }
    }

    /// One thing a failed marking kept.
    private func keptRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(label)
                .style(.body)
                .foregroundStyle(Tokens.Palette.grey)
            Spacer(minLength: 0)
            Text(value)
                .style(.bodyStrong)
                .foregroundStyle(Tokens.Palette.ink)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Pieces

    private var grader: EntitlementService.Allowance { entitlements.plan.grader }

    /// Why marking is unavailable, and what to do about it.
    ///
    /// Two windows, because there are two situations and they want opposite
    /// sentences. Somebody who has never had a grading needs a price; somebody
    /// who has used this week's needs a date. Showing the second to the first
    /// promises a Monday that never arrives; showing the first to the second
    /// sells a Plus subscriber Plus.
    private var blockedWindow: WindowLook {
        let notOnPlan = !grader.isIncluded
        return WindowLook(
            top: back,
            title: notOnPlan ? "Marking is part of Plus and Pro" : "That's this week's markings used",
            line: notOnPlan ? offerLine : returnsLine,
            figure: .albus(mood: notOnPlan ? .calm : .cooked),
            button: AlbusButton(title: notOnPlan ? "See the plans" : "Compare plans", kind: .white, hugs: true) {
                showingPaywall = true
            })
    }

    /// What the next plan up buys, in gradings rather than adjectives.
    ///
    /// Named as plans, not as bare counts. "Plus marks two pieces of work a
    /// week" sat under a title about Plus and Pro and read as a statement about
    /// what the student already had — so a Free student was told, on the screen
    /// refusing them, that they got two a week. Every clause now starts with
    /// the plan it belongs to.
    private var offerLine: String {
        "Plus includes two markings a week, against your own rubric. "
        + "Pro includes five."
    }

    /// When the next one is back, said as a time rather than a duration.
    ///
    /// "In 4 hours" is a number a student has to do arithmetic on; "back on
    /// Tuesday" is a thing they can plan around. Falls back to the vaguer line
    /// only when the server could not say — never invents a time.
    private var returnsLine: String {
        let upgrade = entitlements.plan.tier == .pro
            ? "" : "\nPro marks five a week."
        guard let resets = grader.resetsAt, resets > .now else {
            return "They come back as the week rolls on.\(upgrade)"
        }
        let when = Calendar.current.isDateInToday(resets)
            ? resets.formatted(date: .omitted, time: .shortened)
            : resets.formatted(date: .abbreviated, time: .shortened)
        return "The next one is back \(when).\(upgrade)"
    }

    /// Rows to choose one of, in one box.
    private func pickList(@ViewBuilder _ rows: () -> some View) -> some View {
        VStack(spacing: 2) { rows() }
            .padding(6)
            .background(Tokens.Palette.box,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
    }

    private func pickRow(_ title: String, line: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .style(.boxTitle)
                        .foregroundStyle(isOn ? Tokens.Palette.violetDeep : Tokens.Palette.ink)
                    Text(line)
                        .style(.line)
                        .foregroundStyle(isOn ? Tokens.Palette.onWash : Tokens.Palette.grey)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                ChoiceMark(isOn: isOn)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(minHeight: 62)
            .background(isOn ? Tokens.Palette.wash : .clear,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    /// Two boxes side by side, as tall as each other.
    private func pair(@ViewBuilder _ boxes: () -> some View) -> some View {
        HStack(spacing: 10) { boxes() }
            .fixedSize(horizontal: false, vertical: true)
    }

    private func importBox(_ title: String, line: String? = nil, icon: Icon,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                icon.image(26)
                    .foregroundStyle(Tokens.Palette.violetDeep)
                    .padding(.bottom, 11)
                Balanced { Text(title).style(.slimTitle) }
                    .foregroundStyle(Tokens.Palette.ink)
                if let line {
                    Text(line)
                        .style(.line)
                        .foregroundStyle(Tokens.Palette.grey)
                        .padding(.top, 3)
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .box()
        }
        .buttonStyle(PressStyle())
    }

    // MARK: - Actions

    /// Back to the top, without re-asking what has not changed.
    ///
    /// The rubric survives: a student who marks a draft and then the
    /// revision is marking the same thing against the same criteria, and
    /// making them answer again is the fastest way to make a second grading
    /// not worth the trouble. The work does not survive — that
    /// is the thing being replaced.
    private func reset() {
        work.clear()
        result = nil
        failure = nil
        beat = 0
        stage = .work
    }

    private func choose(_ assignment: Assignment) {
        chosenAssignment = assignment
        chosenRubric = assignment.rubric
        work.label = assignment.title
    }

    private func submit() async {
        // The account this marking is for. A result that comes back after the
        // phone deleted that account, signed it out or handed over to another
        // is not saved: it would land among whoever's tasks the phone holds now.
        let accountGeneration = accountDeletion.generation
        let localGeneration = localAccount.generation
        rubricScan.clear() // no editor may open over the marking
        stage = .marking
        failure = nil

        // The coordinator marks, stores and announces. It carries on if the
        // student leaves this screen, and finds the result if the answer is
        // lost on the way back.
        let outcome = await marking.mark(
            work: work.text,
            rubric: chosenRubric,
            criteria: criteriaToMark,
            assignment: chosenAssignment,
            title: workTitle,
            isBlind: isBlind,
            context: context,
            mayStore: { [accountDeletion, localAccount] in
                !accountDeletion.requiresCleanup && accountDeletion.generation == accountGeneration
                    && localAccount.generation == localGeneration
            },
            // Read at each send, so turning the AI off stops a retry too.
            mayUseAI: { [preferences] in preferences.mayUseAI })

        // Dropped once marked: holding an essay in memory behind a visible
        // result serves nobody.
        if case .marked = outcome { work.text = "" }
        await finish(outcome)
    }

    /// Shows how a marking ended: its result, or why there is none.
    private func finish(_ outcome: MarkingCoordinator.Outcome) async {
        switch outcome {
        case .discarded:
            return
        case .marked(let id):
            var descriptor = FetchDescriptor<Grading>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            result = try? context.fetch(descriptor).first
            await entitlements.refresh()
            stage = .result
        case .failed(let error):
            failure = error

            // Running out is not something the student did wrong, so it opens
            // the plans rather than an error — but only after the plan has been
            // re-read, so the screen behind it stops claiming a grading is
            // available.
            //
            // The server's refusal already distinguishes "not on your plan"
            // from "this week's is spent", and those are the two cases the card
            // renders differently. Re-reading the plan is what lets the card
            // name the date; it is not what decides which card to show.
            if error.isAnswerableByUpgrading {
                await entitlements.refresh()
                if case .allowanceUsed = error {
                    failure = .allowanceUsed(resetsAt: entitlements.plan.grader.resetsAt)
                }
                showingPaywall = true
            }
            stage = .result
        }
    }
}

/// The failure screen's title: what did not happen. The sentence under it is
/// the failure's own `errorDescription`.
extension GradingService.Failure {
    var headline: String {
        switch self {
        case .offline: "Marking needs a connection"
        case .tooFast: "That's a lot of marking at once"
        case .atCapacity: "Albus is busy right now"
        case .notSaved: "Marked, but not saved on this phone"
        case .unusableResponse, .unavailable, .answerLost: "Marking didn't finish"
        case .tooLong, .tooLongToMark, .tooShort, .noRubric, .rejected:
            "This can't be marked as it is"
        case .needsVerification: "Sign in to carry on"
        case .paused: "Marking is paused"
        case .fairUseReached: "Marking has reached its safety limit"
        case .notOnPlan, .allowanceUsed: "No markings left"
        }
    }
}

extension WorkExtractor.Failure {
    func headline(fromPhoto: Bool) -> String {
        switch self {
        case .empty: "No words found in this"
        case .unreadable: fromPhoto ? "Albus can't open this photo" : "Albus can't open this file"
        case .tooLarge: "That file is too big to read on the phone"
        }
    }

    /// The photo advice only for a photo, and the file advice only for a file:
    /// an empty file is not blurred, and a photo is not one to swap for a PDF.
    func message(fromPhoto: Bool) -> String {
        switch self {
        case .empty where !fromPhoto:
            "Albus found no words in this file. Choose another, or paste the text."
        case .unreadable where fromPhoto:
            "It may still be in iCloud. Check your connection and choose it again, or paste the text."
        default:
            errorDescription ?? ""
        }
    }
}
