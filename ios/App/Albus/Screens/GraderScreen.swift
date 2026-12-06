import SwiftUI
import SwiftData
import PhotosUI
import AlbusCore

/// Albus Grader — the first-party tool.
///
/// Four questions, in the order a student can answer them:
///   1. What am I marking?      — an assignment, a file, photos, or pasted text
///   2. What against?           — a saved rubric, one you upload, or nothing
///   3. How do you want it?     — the scale their course actually uses
///   4. …then mark it.
///
/// **Step 2 and 3 are what make a real grade possible.** Albus has no way to
/// know whether a course marks out of 100, in IB 1–7, or in letter bands — so
/// rather than inventing a scale, the student says. And rather than refusing to
/// mark work with no rubric on file, they can hand one over, or accept a blind
/// reading that is clearly labelled as not a grade.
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
        case start, work, rubric, presentation, marking, result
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
    /// is choosing or reading a file or photo of it. A chosen photo counts
    /// from the moment it is picked (`photo`), not only once it is being read:
    /// loading it comes first, and a refresh landing then must not hide it.
    private var workStarted: Bool {
        !work.isEmpty || extracting || importing || workPhotoPicking || photo != nil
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
    @State private var work = ""
    @State private var sourceLabel: String?
    @State private var importing = false
    @State private var photo: PhotosPickerItem?
    @State private var workPhotoPicking = false
    @State private var extracting = false
    @State private var extractionFailure: WorkExtractor.Failure?
    /// Whether the work that could not be read was a photo or a file, so the
    /// card reopens the picker it came from: a blank text file and a scanned
    /// PDF fail the same way a blurred photo does.
    @State private var extractionWasPhoto = false

    // What it is marked against.
    @State private var chosenRubric: Rubric?
    @State private var acceptedBlind = false
    /// Positions of the chosen rubric's criteria the student left out of this
    /// marking. Empty marks them all; cleared when another rubric is chosen.
    @State private var leftOutCriteria: Set<Int> = []
    @State private var editingRubric: RubricDraft?
    @State private var rubricPhotoPicking = false
    @State private var rubricPhoto: PhotosPickerItem?
    @State private var syncFailure: String?
    /// Set when a new rubric was asked for with the plan's rubrics used up.
    @State private var rubricLimitReached: Int?

    // How the student wants it back.
    @State private var presentation = ""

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

    private var wordCount: Int {
        work.split(whereSeparator: \.isWhitespace).count
    }

    /// What this grading will be called in history.
    ///
    /// The work itself is deliberately never stored, so without a label a list
    /// of past gradings is a column of identical dates. The assignment's title
    /// when there is one, otherwise where the text came from — a filename, a
    /// photo — and nothing at all for text pasted straight in, which the server
    /// then names for us.
    private var workTitle: String? {
        chosenAssignment?.title ?? sourceLabel
    }

    /// Blind is the absence of a rubric, however the student got here — they
    /// picked none, or the assignment they chose has none on file.
    private var isBlind: Bool {
        chosenRubric == nil && (chosenAssignment?.rubric == nil)
    }

    /// Whether the scale question is asked (`asksForScale(isBlind:markingTotal:)`).
    private var asksForScale: Bool {
        Self.asksForScale(isBlind: isBlind, markingTotal: markingTotal)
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

    /// "How does your course mark this?" is asked only when nothing has said
    /// already. A rubric's total is required when it is written, so asking for
    /// the scale again before every marking was asking twice. Still asked with
    /// no rubric, and whenever the criteria being marked leave the scale
    /// unknown.
    static func asksForScale(isBlind: Bool, markingTotal: Int?) -> Bool {
        isBlind || markingTotal == nil
    }

    /// The scale a marking comes back on, worked out as the server does
    /// (`statedTotal` and `normaliseGrade` in `grade_prompt.ts`), so the app
    /// skips the question only when the marker will know the answer.
    ///
    /// The marked criteria's own marks when any carry marks: the overall is
    /// their sum, so the total is too. Otherwise the rubric's total, but only
    /// for the whole rubric: when the student ticks some criteria, the whole
    /// sheet's total says nothing about those alone, and the server drops it.
    static func markingTotal(rubricTotal: Int?, criterionMarks: [Int?], narrowed: Bool) -> Int? {
        let summed = criterionMarks.compactMap { $0 }
            .filter { (1...Rubric.maxMarks).contains($0) }
            .reduce(0, +)
        if summed > 0 { return summed }
        guard !narrowed, let rubricTotal, (1...Rubric.maxMarks).contains(rubricTotal) else { return nil }
        return rubricTotal
    }

    /// What the waiting screen describes: the marking this screen started, or,
    /// back on one already running, that one.
    private var markingIsBlind: Bool {
        resumedJob ? (marking.current?.isBlind ?? isBlind) : isBlind
    }

    private var markingWordCount: Int {
        resumedJob ? (marking.current?.wordCount ?? 0) : wordCount
    }

    /// How many criterion cards the waiting screen sketches: one per criterion
    /// of the rubric being marked against, within reason, or three when blind.
    private var skeletonCriteria: Int {
        Self.skeletonCriteria(rubricItems: (chosenRubric ?? chosenAssignment?.rubric)?.items.count ?? 0)
    }

    static func skeletonCriteria(rubricItems: Int) -> Int {
        rubricItems <= 0 ? 3 : min(rubricItems, 6)
    }

    var body: some View {
        Group {
            // The result owns the whole screen.
            //
            // It has its own `ScrollView`, and putting that inside this one
            // gave a long grading two nested scrollers fighting each other —
            // the criteria list would scroll to its end and then the page
            // underneath would start moving. The flow's own footer rides above
            // it as a safe-area inset instead.
            if stage == .result, let result {
                GradeResultView(grading: result)
                    .safeAreaInset(edge: .bottom) { resultFooter }
            } else {
                flow
            }
        }
        .scrollContentBackground(.hidden)
        .navigationTitle("Albus Grader")
        .navigationBarTitleDisplayMode(.inline)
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
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data),
                      let text = try? await WorkExtractor.text(from: .image(image))
                else {
                    syncFailure = "No words found in that photo of the rubric. Try one in good light with the page flat, or paste it."
                    return
                }
                // Straight into the editor rather than saved silently: OCR of a
                // photographed handout is worth a glance before it becomes the
                // thing a grade is based on.
                var draft = RubricDraft.empty
                draft.body = text.cappedForServer(Rubric.maxBodyCharacters)
                draft.name = "Photographed rubric"
                editingRubric = draft
            }
        }
        .fileImporter(isPresented: $importing,
                      allowedContentTypes: [.pdf, .plainText, .rtf, .text],
                      allowsMultipleSelection: false) { outcome in
            guard case .success(let urls) = outcome, let url = urls.first else { return }
            extract(.file(url), label: url.lastPathComponent)
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = UIImage(data: data) else { return }
                extract(.image(image), label: "Photo of your work")
            }
        }
    }

    /// Every stage that is a question rather than an answer.
    private var flow: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.xl) {
                switch stage {
                case .start:        startStage
                case .work:         workStage
                case .rubric:       rubricStage
                case .presentation: presentationStage
                case .marking:      markingStage
                case .result:       resultStage
                }
            }
            // The plan warning arrives and leaves with its own short move;
            // nothing changes the flag inside an animation of its own.
            .animation(Tokens.Motion.quick, value: entitlements.refreshFailed)
            .padding(Tokens.Spacing.xl)
        }
    }

    // MARK: - 0 · Start

    @ViewBuilder private var startStage: some View {
        if entitlements.refreshFailed {
            EntitlementRefreshNotice()
        }

        card(rail: Tokens.Palette.accent) {
            // No model is named anywhere in the Grader. Which one marks is
            // ours to change, and the student is choosing a marking, not a model.
            HStack {
                Text("A full grading")
                    .font(Tokens.Typography.overline).fontWeight(.bold)
                    .foregroundStyle(Tokens.Palette.accent)
                    .padding(.horizontal, Tokens.Spacing.s)
                    .padding(.vertical, 3)
                    .background(Tokens.Palette.accentWash, in: Capsule())
                Spacer()
                meter
            }
            Text("Estimates a mark against your rubric and gives feedback, "
                 + "with examples from your writing. Your teacher's mark may differ.")
                .font(Tokens.Typography.caption)
                .foregroundStyle(Tokens.Palette.inkSecondary)
        }

        VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            SectionHeader(label: "How it works") { EmptyView() }
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: Tokens.Spacing.m) {
                    Text("\(index + 1)")
                        .font(Tokens.Typography.caption).fontWeight(.bold)
                        .foregroundStyle(Tokens.Palette.accent)
                        .frame(width: 22, height: 22)
                        .background(Tokens.Palette.accentWash, in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        Text(step.0).font(Tokens.Typography.cardTitle)
                            .foregroundStyle(Tokens.Palette.ink)
                        Text(step.1).font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Palette.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        if grader.hasAny {
            PrimaryButton(title: "Grade a piece of work") { stage = .work }
        } else {
            blockedCard
        }

        historyLink
    }

    /// Everything marked before.
    ///
    /// Shown even when a student is out of gradings — that is precisely when
    /// they want to reread the one they have, and it is the only thing on the
    /// screen they can still do.
    @ViewBuilder private var historyLink: some View {
        if !gradings.isEmpty {
            NavigationLink {
                Screen { GradingHistoryScreen() }
            } label: {
                HStack(spacing: Tokens.Spacing.m) {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(Tokens.Palette.accent)
                        .frame(width: 32, height: 32)
                        .background(Tokens.Palette.accentWash,
                                    in: RoundedRectangle(cornerRadius: Tokens.Radius.chip))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Marked work")
                            .font(Tokens.Typography.cardTitle)
                            .foregroundStyle(Tokens.Palette.ink)
                        Text(gradings.count == 1
                             ? "1 grading, kept"
                             : "\(gradings.count) gradings, kept")
                            .font(Tokens.Typography.caption)
                            .foregroundStyle(Tokens.Palette.inkSecondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Tokens.Palette.inkMuted)
                }
                .padding(Tokens.Spacing.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Tokens.Palette.cardSurface,
                            in: RoundedRectangle(cornerRadius: Tokens.Radius.card))
                .overlay {
                    RoundedRectangle(cornerRadius: Tokens.Radius.card)
                        .strokeBorder(Tokens.Palette.hairline, lineWidth: 0.5)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private var steps: [(String, String)] {
        [("Give me the work", "Pick a task, upload a file, photograph it, or paste it."),
         ("Say what marks it", "A rubric you've saved, or one you hand me now."),
         ("Get the marks back", "Estimated marks and feedback, with examples from your writing.")]
    }

    // MARK: - 1 · The work

    @ViewBuilder private var workStage: some View {
        stageTitle("What am I marking?",
                   "Pick a task to use its title and saved rubric. Add the work below.")

        // Arriving from an assignment answers this question before the student
        // sees the screen. Saying so is the difference between "already sorted"
        // and "my tap did nothing".
        if let chosen = chosenAssignment {
            AlbusNote("Marking **\(chosen.title)**. Pick another below to change it.")
        }

        if !markableAssignments.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                SectionHeader(label: "Your work") { EmptyView() }
                ForEach(markableAssignments) { assignment in
                    Button { choose(assignment) } label: {
                        assignmentRow(assignment)
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionHeader(label: "Or bring it in") { EmptyView() }
            importRow("Upload a file", "PDF or plain text", "arrow.up.doc") { importing = true }
            importRow("Choose a photo", "Clear handwriting works best", "photo") {
                workPhotoPicking = true
            }
        }

        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionHeader(label: "Or paste it") { EmptyView() }
            TextEditor(text: $work)
                .font(Tokens.Typography.body)
                .frame(minHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(Tokens.Spacing.m)
                .background(Tokens.Palette.cardSurface,
                            in: RoundedRectangle(cornerRadius: Tokens.Radius.card))
                .overlay {
                    RoundedRectangle(cornerRadius: Tokens.Radius.card)
                        .strokeBorder(Tokens.Palette.hairline, lineWidth: 0.5)
                }
        }

        if extracting {
            WorkingLine(text: "Reading it…")
        }
        if let extractionFailure {
            ProblemCard(title: extractionFailure.headline,
                        message: extractionFailure.message(fromPhoto: extractionWasPhoto)) {
                if extractionWasPhoto {
                    CardButton(title: "Choose another photo") { workPhotoPicking = true }
                } else {
                    CardButton(title: "Choose another file") { importing = true }
                }
                CardButton(title: "Paste instead", style: .secondary) { self.extractionFailure = nil }
            }
        }
        if let sourceLabel, !work.isEmpty {
            AlbusNote("Read **\(sourceLabel)** — \(wordCount) words.", isBusy: true)
        }

        PrimaryButton(title: "Continue", isEnabled: wordCount > 30) { stage = .rubric }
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
    /// is drawn by `assignmentRow`, which only exists for rows in this list. An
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

    @ViewBuilder private var rubricStage: some View {
        stageTitle("What should I mark it against?",
                   "Your rubric gives Albus criteria for estimating a mark.")

        // A rubric written here that the server turned away, or a photo Albus
        // could not read. Both were set and never shown: a rubric past the
        // plan's limit looked saved, and a failed photo did nothing at all.
        if let syncFailure {
            ProblemLine(message: syncFailure)
        }

        if !rubrics.isEmpty {
            VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
                SectionHeader(label: "Saved rubrics") { EmptyView() }
                ForEach(rubrics.prefix(6)) { rubric in
                    Button {
                        chosenRubric = rubric
                        acceptedBlind = false
                    } label: {
                        selectableRow(title: rubric.name,
                                      detail: rubric.source,
                                      selected: chosenRubric?.id == rubric.id)
                    }
                    .buttonStyle(.plain)
                }
            }
        }

        if let rubric = chosenRubric, rubric.sortedItems.count > 1 {
            criteriaPicker(rubric.sortedItems)
        }

        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionHeader(label: "Or add one") { EmptyView() }
            // The same editor and the same writer the Rubrics tab uses, so a
            // rubric added here is a real saved rubric rather than a one-off
            // that vanishes after marking.
            importRow("Type or paste a rubric", "Saved for next time", "doc.text") {
                whenRoomForRubric { editingRubric = .empty }
            }
            importRow("Choose a photo of a rubric", "From a handout or the board", "photo") {
                whenRoomForRubric { rubricPhotoPicking = true }
            }
        }

        // Blind is offered, never defaulted into silently.
        Button { acceptedBlind = true; chosenRubric = nil } label: {
            blindOption
        }
        .buttonStyle(.plain)

        PrimaryButton(title: asksForScale ? "Continue" : "Mark my work",
                      isEnabled: (chosenRubric != nil || acceptedBlind
                                  || chosenAssignment?.rubric != nil)
                                 && criteriaToMark != []) {
            afterRubric()
        }
    }

    /// On to the scale question, or straight to marking when the rubric
    /// already says what it is out of.
    private func afterRubric() {
        if asksForScale {
            stage = .presentation
        } else {
            // Nothing typed for an earlier rubric rides along unseen.
            presentation = ""
            startMarking()
        }
    }

    /// The chosen rubric's criteria, each ticked to be marked. Leaving one out
    /// marks the work on the rest only, and the total is theirs.
    private func criteriaPicker(_ items: [RubricItem]) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionHeader(label: "Criteria to mark") { EmptyView() }
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                Button {
                    if leftOutCriteria.contains(index) {
                        leftOutCriteria.remove(index)
                    } else {
                        leftOutCriteria.insert(index)
                    }
                } label: {
                    selectableRow(title: item.displayName,
                                  detail: Self.criterionDetail(marks: item.marks, guidance: item.guidance),
                                  selected: !leftOutCriteria.contains(index))
                }
                .buttonStyle(.plain)
            }
        }
    }

    static func criterionDetail(marks: Int?, guidance: String?) -> String {
        if let marks { return marks == 1 ? "1 mark" : "\(marks) marks" }
        return guidance?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "No marks set"
    }

    /// What this marking sends as its criteria (`criteriaToMark(count:leftOut:)`).
    private var criteriaToMark: [Int]? {
        Self.criteriaToMark(count: chosenRubric?.sortedItems.count ?? 0, leftOut: leftOutCriteria)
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

    private var blindOption: some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            HStack(spacing: Tokens.Spacing.s) {
                AlbusCactus(size: 26, mood: .cooked)
                Text("No extra rubric")
                    .font(Tokens.Typography.cardTitle)
                    .foregroundStyle(Tokens.Palette.ink)
                Spacer()
                if acceptedBlind {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Tokens.Palette.accent)
                }
            }
            Text("Albus uses your task's saved rubric if it has one. Otherwise, "
                 + "you get feedback without a grade or marks.")
                .font(Tokens.Typography.caption)
                .foregroundStyle(Tokens.Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Tokens.Spacing.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.Palette.cardSurface,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: Tokens.Radius.card)
                .strokeBorder(acceptedBlind ? Tokens.Palette.accent : Tokens.Palette.hairline,
                              lineWidth: acceptedBlind ? 1.5 : 0.5)
        }
    }

    // MARK: - 3 · How they are marked

    @ViewBuilder private var presentationStage: some View {
        stageTitle("How does your course mark this?",
                   "Albus can't know your scale. Tell it, and the result comes "
                   + "back as an estimate in that format.")

        TextEditor(text: $presentation)
            .font(Tokens.Typography.body)
            .frame(minHeight: 110)
            .scrollContentBackground(.hidden)
            .padding(Tokens.Spacing.m)
            .background(Tokens.Palette.cardSurface,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.card))
            .overlay {
                RoundedRectangle(cornerRadius: Tokens.Radius.card)
                    .strokeBorder(Tokens.Palette.hairline, lineWidth: 0.5)
            }

        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            SectionHeader(label: "For example") { EmptyView() }
            ForEach(presentationExamples, id: \.self) { example in
                Button { presentation = example } label: {
                    Text(example)
                        .font(Tokens.Typography.caption)
                        .foregroundStyle(Tokens.Palette.accent)
                        .padding(.horizontal, Tokens.Spacing.m)
                        .padding(.vertical, Tokens.Spacing.s)
                        .background(Tokens.Palette.accentWash, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }

        // No separate warning for a scale asked of a marking with no rubric:
        // the line below already says there will be no marks, and saying it
        // twice in a row is what made this screen read as generated.

        Text(isBlind
             ? "No rubric, so no marks — a read, not a grade."
             : "Marked against your rubric.")
            .font(Tokens.Typography.caption)
            .foregroundStyle(Tokens.Palette.inkSecondary)

        PrimaryButton(title: "Mark my work") { startMarking() }
    }

    /// Marking is the AI; nothing is sent until the student allows it.
    private func startMarking() {
        if preferences.mayUseAI { Task { await submit() } } else { askingAI = true }
    }

    private var presentationExamples: [String] {
        ["Out of 100, with a letter grade",
         "IB 1–7, with the criterion bands",
         "Percentage, and how far off the next grade I am",
         "Focus the feedback on what needs work"]
    }

    // MARK: - 4 · Marking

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

    @ViewBuilder private var markingStage: some View {
        VStack(spacing: Tokens.Spacing.l) {
            AlbusCactus(size: 74, mood: .busy)
                // A slow breath, not a bounce. The cactus is concentrating.
                // The repeat only while motion is allowed: turned off, a
                // plain animation takes over from it, which is what ends it.
                .scaleEffect(breathes ? 1.04 : 0.97)
                .animation(breathes ? .easeInOut(duration: 1.6).repeatForever(autoreverses: true)
                                    : .default,
                           value: breathes)
                // And a glance as each line changes, so half a minute of the
                // same breath reads as reading rather than as a loop.
                .rotationEffect(.degrees(reduceMotion ? 0 : glance.angle), anchor: .bottom)
                .offset(y: reduceMotion ? 0 : glance.drop)

            Text(markingIsBlind ? "Reading your work." : "Marking against your rubric.")
                .font(Tokens.Typography.cardTitle)
                .foregroundStyle(Tokens.Palette.ink)

            // The lines take turns in one place. Sliding in from below, the
            // line arriving and the line leaving both ran across the word
            // count under them at every change.
            ZStack {
                // Every line, unseen, so the place is as tall as the tallest.
                ForEach(markingBeats, id: \.self) { line in
                    Text(line).hidden().accessibilityHidden(true)
                }
                Text(markingBeats[min(beat, markingBeats.count - 1)])
                    .foregroundStyle(Tokens.Palette.inkSecondary)
                    .id(beat)
                    .transition(.opacity)
            }
            .font(Tokens.Typography.caption)
            .multilineTextAlignment(.center)

            Text("\(markingWordCount) words. This can take a moment.")
                .font(Tokens.Typography.micro)
                .foregroundStyle(Tokens.Palette.inkMuted)

            // Nobody has to watch it: the marking carries on without this
            // screen, and the student hears when it is done.
            VStack(spacing: Tokens.Spacing.xs) {
                SecondaryButton(title: "Keep using Albus") { dismiss() }
                Text("We'll tell you when your feedback is ready.")
                    .font(Tokens.Typography.micro)
                    .foregroundStyle(Tokens.Palette.inkMuted)
            }
            .padding(.top, Tokens.Spacing.xs)

            // Where the feedback will land, instead of a spinner: every
            // section of the result, in the places they will appear. Blind as
            // the marking under way is, which may be one this screen resumed.
            GradeResultSkeleton(criteria: skeletonCriteria, isBlind: markingIsBlind)
                .padding(.top, Tokens.Spacing.s)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Tokens.Spacing.xxl)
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

        var drop: CGFloat { self == .nod ? 2 : 0 }

        /// Each way.
        var duration: Double { self == .lean ? 0.42 : 0.32 }
    }

    private func look(_ kind: Glance) async {
        withAnimation(.easeInOut(duration: kind.duration)) { glance = kind }
        try? await Task.sleep(for: .seconds(kind.duration))
        withAnimation(.easeInOut(duration: kind.duration)) { glance = .still }
    }

    // MARK: - 5 · Result

    /// Sits over the result rather than after it, so it is reachable without
    /// scrolling to the bottom of a long grading.
    private var resultFooter: some View {
        HStack(spacing: Tokens.Spacing.m) {
            SecondaryButton(title: "Mark something else") { reset() }
            NavigationLink {
                Screen { GradingHistoryScreen() }
            } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Tokens.Palette.accent)
                    .frame(width: 46, height: 46)
                    .background(Tokens.Palette.cardSurface, in: Circle())
                    .overlay { Circle().strokeBorder(Tokens.Palette.hairline, lineWidth: 0.5) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Marked work")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Tokens.Spacing.xl)
        .padding(.top, Tokens.Spacing.xl)
        .padding(.bottom, Tokens.Spacing.m)
        // The page's own colour, faded in over the result, rather than a
        // material. A material sized to the buttons drew a grey box across the
        // feedback, the one thing the student is reading.
        //
        // Solid behind the buttons, faded only across the padding above them:
        // a single gradient stretched to the screen's bottom edge left the
        // text behind the buttons half visible.
        .background {
            VStack(spacing: 0) {
                LinearGradient(colors: [Self.pageBottom.opacity(0), Self.pageBottom],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: Tokens.Spacing.xl)
                Self.pageBottom
            }
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
        }
    }

    private static let pageBottom = Tokens.Palette.backgroundStops[Tokens.Palette.backgroundStops.count - 1].color

    /// The failure half of the result stage. Still inside the scrolling flow —
    /// it is four lines, not a document.
    @ViewBuilder private var resultStage: some View {
        if let failure {
            // Running out is the one failure a retry cannot fix, so it does not
            // offer one, and `blockedCard` says it in full.
            if failure.isAnswerableByUpgrading {
                blockedCard
            } else {
                // The end of a flow failed, so this is the screen, not a strip:
                // what did not happen, and what was kept, so nobody fears
                // starting over. Never "it costs nothing": the phone cannot
                // know whether the attempt used a marking.
                VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
                    AlbusCactus(size: 56, mood: .calm, isWorried: true)
                    Text(failure.headline)
                        .font(Tokens.Typography.title)
                        .tracking(Tokens.Tracking.display)
                        .foregroundStyle(Tokens.Palette.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(failure.errorDescription ?? "")
                        .font(Tokens.Typography.body)
                        .foregroundStyle(Tokens.Palette.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .onAppear { AccessibilityNotification.Announcement(failure.headline).post() }

                keptSummary

                PrimaryButton(title: "Try again") { afterRubric() }
                Button("Change something first") { stage = .work }
                    .font(Tokens.Typography.label)
                    .foregroundStyle(Tokens.Palette.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .buttonStyle(.plain)
            }
            historyLink
        }
    }

    /// What a failed marking kept: the work, the rubric and the scale.
    private var keptSummary: some View {
        VStack(spacing: 0) {
            keptRow("Work", sourceLabel.map { "\($0) · \(wordCount) words" } ?? "\(wordCount) words")
            Divider().overlay(Tokens.Palette.hairline)
            keptRow("Rubric", chosenRubric?.name ?? "None")
            if !presentation.isEmpty {
                Divider().overlay(Tokens.Palette.hairline)
                keptRow("Mark as", presentation)
            }
        }
        .background(Tokens.Palette.cardSurface,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.problemCard, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Tokens.Radius.problemCard, style: .continuous)
                .strokeBorder(Tokens.Palette.hairline, lineWidth: 0.5)
        }
    }

    private func keptRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Tokens.Spacing.m) {
            Text(label)
                .font(Tokens.Typography.label)
                .fontWeight(.regular)
                .foregroundStyle(Tokens.Palette.inkSecondary)
            Spacer(minLength: Tokens.Spacing.s)
            Text(value)
                .font(Tokens.Typography.label)
                .foregroundStyle(Tokens.Palette.ink)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .padding(.horizontal, Tokens.Spacing.l)
        .padding(.vertical, Tokens.Spacing.m + 2)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Pieces

    /// The grader's allowance, in the plan's own terms.
    ///
    /// Three states, and they are genuinely three. This drew five dots and said
    /// "3 left this week" while a free student was being stopped by a daily cap
    /// of two — both numbers true, and together a lie. It now reads one number
    /// from one window, and that window is the one the server enforces.
    private var grader: EntitlementService.Allowance { entitlements.plan.grader }

    @ViewBuilder private var meter: some View {
        // Only while there are markings to use. Out of them, or never on this
        // plan, `blockedCard` further down says so in full — and says the
        // right one of the two — so the meter repeating it was the same news
        // twice. `hasAny` checks `isIncluded` before `remaining`, which still
        // keeps "0 left this week" away from somebody who never had any.
        if !grader.hasAny {
            EmptyView()
        } else if let left = grader.remaining, let limit = grader.limit {
            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    ForEach(0..<limit, id: \.self) { index in
                        Capsule()
                            .fill(index < left ? Tokens.Palette.accent
                                               : Tokens.Palette.hairline)
                            .frame(width: 14, height: 4)
                    }
                }
                Text("\(left) left this week")
                    .font(Tokens.Typography.overline)
                    .foregroundStyle(Tokens.Palette.inkSecondary)
            }
            // A capsule changing colour has nothing to bounce: the app's quick
            // fade rather than a spring.
            .animation(Tokens.Motion.quick, value: left)
        } else {
            Text("No plan limit")
                .font(Tokens.Typography.overline)
                .foregroundStyle(Tokens.Palette.inkSecondary)
        }
    }

    /// Why marking is unavailable, and what to do about it.
    ///
    /// Two cards, because there are two situations and they want opposite
    /// sentences. Somebody who has never had a grading needs a price; somebody
    /// who has used this week's needs a date. Showing the second to the first
    /// promises a Monday that never arrives; showing the first to the second
    /// sells a Plus subscriber Plus.
    private var blockedCard: some View {
        let notOnPlan = !grader.isIncluded
        return VStack(alignment: .leading, spacing: Tokens.Spacing.m) {
            AlbusCactus(size: 56, mood: notOnPlan ? .calm : .cooked)
            Text(notOnPlan
                 ? "Marking is part of Plus and Pro."
                 : "That's this week's markings used.")
                .font(Tokens.Typography.cardTitle)
                .foregroundStyle(Tokens.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(notOnPlan ? offerLine : returnsLine)
                .font(Tokens.Typography.caption)
                .foregroundStyle(Tokens.Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            PrimaryButton(title: notOnPlan ? "See the plans" : "Compare plans") {
                showingPaywall = true
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Tokens.Spacing.l)
        .background(Tokens.Palette.cardSurface,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.card))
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
            ? "" : " Pro marks five a week."
        guard let resets = grader.resetsAt, resets > .now else {
            return "They come back as the week rolls on.\(upgrade)"
        }
        let when = Calendar.current.isDateInToday(resets)
            ? resets.formatted(date: .omitted, time: .shortened)
            : resets.formatted(date: .abbreviated, time: .shortened)
        return "The next one is back \(when).\(upgrade)"
    }

    private func stageTitle(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.s) {
            Text(title)
                .font(Tokens.Typography.title)
                .foregroundStyle(Tokens.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail)
                .font(Tokens.Typography.caption)
                .foregroundStyle(Tokens.Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func assignmentRow(_ assignment: Assignment) -> some View {
        let rubric = assignment.rubric != nil ? "Rubric on file" : "No rubric saved"
        return selectableRow(
            title: assignment.title,
            // Finished work is listed on purpose; without the word, a student
            // wonders why a task they completed is still here.
            detail: assignment.statusValue == .completed ? "Finished · \(rubric)" : rubric,
            selected: chosenAssignment?.id == assignment.id
        )
    }

    private func selectableRow(title: String, detail: String, selected: Bool) -> some View {
        HStack(spacing: Tokens.Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Tokens.Typography.cardTitle)
                    .foregroundStyle(Tokens.Palette.ink)
                    .lineLimit(1)
                Text(detail).font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Palette.inkSecondary)
            }
            Spacer()
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(selected ? Tokens.Palette.accent : Tokens.Palette.hairline)
        }
        .padding(Tokens.Spacing.l)
        .background(Tokens.Palette.cardSurface,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: Tokens.Radius.card)
                .strokeBorder(selected ? Tokens.Palette.accent : Tokens.Palette.hairline,
                              lineWidth: selected ? 1.5 : 0.5)
        }
    }

    private func importRow(_ title: String, _ detail: String, _ icon: String,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) { importRowLabel(title, detail, icon) }
            .buttonStyle(.plain)
    }

    private func importRowLabel(_ title: String, _ detail: String, _ icon: String) -> some View {
        HStack(spacing: Tokens.Spacing.m) {
            Image(systemName: icon)
                .foregroundStyle(Tokens.Palette.accent)
                .frame(width: 32, height: 32)
                .background(Tokens.Palette.accentWash,
                            in: RoundedRectangle(cornerRadius: Tokens.Radius.chip))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Tokens.Typography.cardTitle)
                    .foregroundStyle(Tokens.Palette.ink)
                Text(detail).font(Tokens.Typography.caption)
                    .foregroundStyle(Tokens.Palette.inkSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Tokens.Palette.inkMuted)
        }
        .padding(Tokens.Spacing.l)
        .background(Tokens.Palette.cardSurface,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.card))
        .overlay {
            RoundedRectangle(cornerRadius: Tokens.Radius.card)
                .strokeBorder(Tokens.Palette.hairline, lineWidth: 0.5)
        }
    }

    private func card(rail: Color, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Tokens.Spacing.m) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Tokens.Spacing.l)
            .background(Tokens.Palette.cardSurface,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.card))
            .overlay(alignment: .leading) {
                Rectangle().fill(rail).frame(width: 4)
                    .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.card))
            }
    }

    // MARK: - Actions

    /// Back to the top, without re-asking what has not changed.
    ///
    /// The rubric and the scale survive: a student who marks a draft and then
    /// the revision is marking the same thing against the same criteria, and
    /// making them answer both questions again is the fastest way to make a
    /// second grading not worth the trouble. The work does not survive — that
    /// is the thing being replaced.
    private func reset() {
        work = ""
        sourceLabel = nil
        extractionFailure = nil
        result = nil
        failure = nil
        beat = 0
        stage = .work
    }

    private func choose(_ assignment: Assignment) {
        chosenAssignment = assignment
        chosenRubric = assignment.rubric
        sourceLabel = assignment.title
    }

    private func extract(_ source: WorkExtractor.Source, label: String) {
        if case .image = source { extractionWasPhoto = true } else { extractionWasPhoto = false }
        extracting = true
        extractionFailure = nil
        Task {
            do {
                work = try await WorkExtractor.text(from: source)
                sourceLabel = label
            } catch {
                extractionFailure = (error as? WorkExtractor.Failure) ?? .unreadable
            }
            extracting = false
        }
    }

    private func submit() async {
        // The account this marking is for. A result that comes back after the
        // phone deleted that account, signed it out or handed over to another
        // is not saved: it would land among whoever's tasks the phone holds now.
        let accountGeneration = accountDeletion.generation
        let localGeneration = localAccount.generation
        stage = .marking
        failure = nil

        // The coordinator marks, stores and announces. It carries on if the
        // student leaves this screen, and finds the result if the answer is
        // lost on the way back.
        let outcome = await marking.mark(
            work: work,
            rubric: chosenRubric,
            criteria: criteriaToMark,
            assignment: chosenAssignment,
            presentation: presentation,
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
        if case .marked = outcome { work = "" }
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
    var headline: String {
        switch self {
        case .empty: "No words found in this"
        case .unreadable: "Albus can't open this file"
        case .tooLarge: "That file is too big to read on the phone"
        }
    }

    /// The photo advice only for a photo: an empty file is not blurred.
    func message(fromPhoto: Bool) -> String {
        if self == .empty, !fromPhoto {
            return "Albus found no words in this file. Choose another, or paste the text."
        }
        return errorDescription ?? ""
    }
}
