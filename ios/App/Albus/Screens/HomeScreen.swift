import SwiftUI
import SwiftData
import AlbusCore

/// Home: the work, not the work's parts.
///
/// This screen listed individual scheduled blocks, and a separate Tasks tab
/// listed the assignments those blocks belonged to — the same information twice,
/// with the less useful half given the more prominent slot. A student keeps
/// track of *assignments*; the steps are what they open an assignment to see.
///
/// So Home is the assignment list now, and the plan lives one tap in. The single
/// exception is the "up next" row: what to do *right now* is the one question a
/// planner must answer without navigation, and it names the assignment rather
/// than exposing the plan.
///
/// It asks the store for current work only: open assignments, and the blocks
/// from last week on. Finished work grows for as long as a student uses Albus,
/// so it is read only when they choose Done.
struct HomeScreen: View {
    /// Open by the store's reckoning; `isOpen` below has the last word.
    @Query private var candidates: [Assignment]
    @Query private var blocks: [PlanSessionRecord]
    /// One assignment of any kind, or none: whether this is a first run.
    @Query private var anyAssignment: [Assignment]

    @State private var filter: Filter

    /// The app opens on All; a snapshot can open on another filter.
    init(filter: Filter = .all) {
        _filter = State(initialValue: filter)
        _candidates = Query(HomeWork.open)
        _blocks = Query(HomeWork.blocks(for: .now))
        _anyAssignment = Query(HomeWork.anything)
    }

    var body: some View {
        // Asked here once and handed down. Reading every step also means that
        // ticking one updates Home, which a query on assignments does not do.
        let work = openWork
        HomePage(filter: $filter, open: work.assignments, steps: work.steps,
                 hasAssignments: !anyAssignment.isEmpty, sessions: blocks)
    }

    private var openWork: (assignments: [Assignment], steps: [Subtask]) {
        var open: [Assignment] = [], steps: [Subtask] = []
        for assignment in candidates {
            steps += assignment.subtasks
            if Self.isOpen(assignment) { open.append(assignment) }
        }
        return (open, steps)
    }

    enum Filter: String, CaseIterable, Identifiable {
        case all, dueSoon, overdue, needsTime, done
        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: "All"
            case .dueSoon: "Due soon"
            case .overdue: "Overdue"
            case .needsTime: "Needs time"
            case .done: "Done"
            }
        }
    }

    static func isOpen(_ assignment: Assignment) -> Bool {
        !assignment.isArchived && !assignment.isComplete
    }

    /// Whether a filter lists an assignment. An archived one is a closed
    /// record of work rather than open work, so it is listed under Done only.
    static func shows(_ assignment: Assignment, in filter: Filter, now: Date,
                      needsTimeIDs: Set<UUID>) -> Bool {
        guard isOpen(assignment) else { return filter == .done }
        return showsOpen(assignment, in: filter, now: now, needsTimeIDs: needsTimeIDs)
    }

    /// The same for an assignment already known to be open.
    static func showsOpen(_ assignment: Assignment, in filter: Filter, now: Date,
                          needsTimeIDs: Set<UUID>) -> Bool {
        switch filter {
        case .all: true
        case .dueSoon: assignment.deadline >= now
            && assignment.deadline <= (Calendar.current.date(byAdding: .day, value: 7, to: now) ?? now)
        case .overdue: assignment.deadline < now
        case .needsTime: needsTimeIDs.contains(assignment.id)
        case .done: false
        }
    }

    /// The block happening now, or the next one due. Nil once everything is done.
    /// `sessions` are in order. The time is checked first, because whether a
    /// block's step is done takes two more reads from the store.
    static func upNext(in sessions: [PlanSessionRecord], now: Date) -> PlanSessionRecord? {
        func isLive(_ record: PlanSessionRecord) -> Bool {
            record.subtask?.completedAt == nil && record.subtask?.assignment?.isArchived != true
        }
        return sessions.first { $0.startsAt <= now && $0.endsAt > now && isLive($0) }
            ?? sessions.first { $0.startsAt > now && isLive($0) }
    }

    /// "1 h 25", "40 min".
    static func duration(_ minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest)"
    }

    /// What the meter says under its count, in one sentence.
    static func meterSentence(here: Int, elsewhere: Int) -> String {
        guard elsewhere > 0 else { return "Finish one to add the next." }
        let origin = "made on another phone, or before Albus was reinstalled."
        if here == 0 {
            return (elsewhere == 1 ? "It isn't on this phone. It was " : "None of them are on this phone. They were ")
                + origin
        }
        return "Only \(here) of them \(here == 1 ? "is" : "are") on this phone. The other \(elsewhere) "
            + "\(elsewhere == 1 ? "was" : "were") " + origin
    }

    /// What an empty "Needs time" list says. An empty list proves nothing
    /// when the last re-flow failed — `weekFit` is nil then, not empty — so
    /// it must not say everything fits.
    static func needsTimeEmpty(lastRunSucceeded: Bool) -> (title: String, message: String?, isKnown: Bool) {
        lastRunSucceeded
            ? ("Everything fits", "All work due in the next 7 days has time in your plan.", true)
            // Why is in the window above: the week didn't update.
            : ("Albus can't tell yet", nil, false)
    }
}

/// What Home asks the store for.
enum HomeWork {
    /// Judged by the steps, as `Assignment.isComplete` is, not by the stored
    /// status alone.
    static var open: FetchDescriptor<Assignment> {
        let archived = AssignmentStatus.archived.rawValue
        return FetchDescriptor(
            predicate: #Predicate { assignment in
                assignment.status != archived
                    && (assignment.subtasks.isEmpty || assignment.subtasks.contains { $0.completedAt == nil })
            },
            sortBy: [SortDescriptor(\.deadline)])
    }

    /// Everything `open` leaves out.
    static var finished: FetchDescriptor<Assignment> {
        let archived = AssignmentStatus.archived.rawValue
        return FetchDescriptor(
            predicate: #Predicate { assignment in
                assignment.status == archived
                    || (!assignment.subtasks.isEmpty && !assignment.subtasks.contains { $0.completedAt == nil })
            },
            sortBy: [SortDescriptor(\.deadline)])
    }

    /// Nothing at all, for a list that is not on the screen. No assignment has
    /// an empty status.
    static var nothing: FetchDescriptor<Assignment> {
        FetchDescriptor(predicate: #Predicate { $0.status == "" }, sortBy: [SortDescriptor(\.deadline)])
    }

    static var anything: FetchDescriptor<Assignment> {
        var descriptor = FetchDescriptor<Assignment>()
        descriptor.fetchLimit = 1
        return descriptor
    }

    /// The blocks of this week and everything after it, and those of the week
    /// before: flying west on a Monday morning makes it Sunday again, in that
    /// week, on a Home that is already open. The eighth day is for the change
    /// of zone itself.
    static func blocks(for now: Date) -> FetchDescriptor<PlanSessionRecord> {
        let week = Calendar.current.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let start = week.addingTimeInterval(-8 * 86_400)
        return FetchDescriptor(
            predicate: #Predicate { $0.startsAt >= start || $0.endsAt > start },
            sortBy: [SortDescriptor(\.startsAt)])
    }

    static func assignment(_ id: UUID) -> FetchDescriptor<Assignment> {
        var descriptor = FetchDescriptor<Assignment>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return descriptor
    }
}

/// Home as the student sees it, from the lists `HomeScreen` hands it.
private struct HomePage: View {
    @Environment(\.modelContext) private var context
    @Environment(SessionService.self) private var session
    @Environment(PlanCoordinator.self) private var coordinator
    @Environment(Preferences.self) private var preferences
    @Environment(EntitlementService.self) private var entitlements
    @Environment(FocusSession.self) private var focusSession
    @Environment(NotificationRouter.self) private var router

    typealias Filter = HomeScreen.Filter

    @Binding private var filter: Filter
    /// By deadline, like `finished`.
    private let open: [Assignment]
    /// The open assignments' steps. Never read here, only held: the store
    /// lets go of a row nobody holds, so without this every render would read
    /// each step again, and a tick made on another screen could go unseen.
    private let steps: [Subtask]
    /// Whether there is any assignment at all, finished ones included.
    private let hasAssignments: Bool
    /// Last week's blocks, this week's and later ones, in order.
    private let sessions: [PlanSessionRecord]
    /// Empty unless Done is chosen.
    @Query private var finished: [Assignment]

    init(filter: Binding<Filter>, open: [Assignment], steps: [Subtask], hasAssignments: Bool,
         sessions: [PlanSessionRecord]) {
        _filter = filter
        self.open = open
        self.steps = steps
        self.hasAssignments = hasAssignments
        self.sessions = sessions
        _finished = Query(filter.wrappedValue == .done ? HomeWork.finished : HomeWork.nothing)
    }

    @State private var addingTask = false
    /// Where Home can push to, as one value.
    ///
    /// **Not three `navigationDestination(isPresented:)` modifiers.** Stacking
    /// them in a single scope does not give you three destinations — SwiftUI
    /// keeps one and silently routes every push through it. Adding the settings
    /// and notification-tap destinations beside the existing month one made
    /// "Month view" open the notification settings, with no warning and no
    /// crash. One modifier, one enum, no ambiguity.
    enum Destination: Hashable, Identifiable {
        case month
        case notificationSettings
        case assignment(Assignment)

        var id: String {
            switch self {
            case .month: "month"
            case .notificationSettings: "settings"
            case .assignment(let assignment): assignment.id.uuidString
            }
        }
    }

    @State private var destination: Destination?
    @State private var showingPaywall = false
    /// The assignment awaiting a yes. Held rather than a bool so the dialog can
    /// name the thing it is about to destroy.
    @State private var confirmingDelete: Assignment?
    @State private var confirmingRelease = false
    /// Why "Stop counting" did not go through, said under its button.
    @State private var releaseFailure: String?
    @State private var focusing: PlanSessionRecord?

    /// Grouping is by deadline; "done" is a filter rather than a group, because
    /// a finished assignment still belongs to the week it was due in.
    private enum Group: String, CaseIterable {
        case overdue = "Overdue"
        case today = "Due today"
        case thisWeek = "This week"
        case later = "Later"
        case done = "Done"

        var heading: String? {
            switch self {
            case .overdue, .today, .done: nil
            case .thisWeek, .later: rawValue
            }
        }
    }

    var body: some View {
        // Once a minute: the greeting, the countdown and "happening now" all go
        // stale on their own.
        TimelineView(.periodic(from: .now, by: 60)) { timeline in
            content(now: timeline.date)
        }
        .sheet(isPresented: $addingTask) {
            AddTaskSheet { draft in
                Task {
                    await coordinator.addAssignment(draft, context: context,
                                                    availability: preferences.availability,
                                                    taskLimit: entitlements.plan.tasks.limit,
                                                    useAI: preferences.mayUseAI)
                    // Refused, perhaps by a plan full of another phone's
                    // tasks: read the plan again, so Home can say so.
                    if case .failed = coordinator.status { await entitlements.refresh() }
                }
            }
        }
        .sheet(isPresented: $showingPaywall) { PaywallScreen() }
        .question("Delete this assignment?",
                  message: confirmingDelete.map {
                      "\($0.title) — its plan, scheduled time and saved marking go with it. A marking in progress may still appear in your history. This cannot be undone."
                  } ?? "",
                  isPresented: Binding(get: { confirmingDelete != nil },
                                       set: { if !$0 { confirmingDelete = nil } }),
                  choices: [
                      DialogChoice(title: "Delete", kind: .red) { [confirmingDelete] in
                          guard let assignment = confirmingDelete else { return }
                          coordinator.deleteAssignment(assignment, context: context,
                                                       focusSession: focusSession,
                                                       availability: preferences.availability)
                      },
                      .cancel("Keep it")
                  ])
        .question(uncountedOnPhone == 1 ? "Stop counting that task?"
                                        : "Stop counting those \(uncountedOnPhone) tasks?",
                  message: uncountedOnPhone == 1
                      ? "It was made on another phone, or before Albus was reinstalled. If you still use "
                        + "that phone, it stays there, but it won't count toward your plan any more."
                      : "They were made on another phone, or before Albus was reinstalled. If you still use "
                        + "that phone, they stay there, but they won't count toward your plan any more.",
                  isPresented: $confirmingRelease,
                  choices: [
                      DialogChoice(title: "Stop counting") { Task { await releaseUncounted() } },
                      .cancel()
                  ])
        .fullScreenCover(item: $focusing) { record in
            FocusModeScreen(record: record)
        }
        .navigationDestination(item: $destination) { destination in
            switch destination {
            case .month:
                Screen { MonthCalendarScreen() }
            case .notificationSettings:
                Screen { NotificationSettingsScreen() }
            case .assignment(let assignment):
                Screen { TaskDetailScreen(assignment: assignment) }
            }
        }
        .onChange(of: router.requestedAssignment) { _, requested in
            guard let requested,
                  // A finished one too, which Home may not be holding.
                  let match = try? context.fetch(HomeWork.assignment(requested)).first
            else { return }
            destination = .assignment(match)
            // Cleared immediately so tapping the same notification twice, or
            // returning to Home and tapping another, both route again.
            router.clearRoute()
        }
    }

    private func content(now: Date) -> some View {
        let fit = weekFit(now: now)
        let needsTimeIDs = fit?.assignmentIDs ?? []
        let next = HomeScreen.upNext(in: sessions, now: now)
        let visible = filter == .done ? finished : open.filter {
            HomeScreen.showsOpen($0, in: filter, now: now, needsTimeIDs: needsTimeIDs)
        }
        let grouped = filter == .done ? [.done: visible]
            : Dictionary(grouping: visible) { group(for: $0, now: now) }

        return WindowPage(window(now: now, next: next)) {
            IconTap(icon: .plus, size: 25, label: "Add assignment") { addTask() }
        } content: {
            taskMeter
            // The window says what went wrong, so what is happening now moves
            // into a box of its own.
            if problem != nil, let next {
                RowBox(UpNext(record: next, now: now).title,
                       line: UpNext(record: next, now: now).line,
                       trailing: {
                           AlbusButton(title: "Focus", kind: .soft, icon: .play, isSmall: true, hugs: true) {
                               focus(on: next)
                           }
                       })
            }

            WeekBox(sessions: sessions, now: now) { destination = .month }

            if let fit {
                weekFitNotice(fit)
            }

            ChoiceBar(options: Filter.allCases.filter { $0 != .needsTime || fit != nil || filter == .needsTime },
                      selection: $filter) { $0.title }

            if visible.isEmpty {
                emptyState
            } else {
                // Lazy, so a long list costs only the cards on the screen.
                LazyVStack(alignment: .leading, spacing: Tokens.Space.betweenBoxes) {
                    ForEach(Group.allCases, id: \.self) { section in
                        if let items = grouped[section], !items.isEmpty {
                            // A filter names its own list, and an overdue task says
                            // so itself: a heading would only repeat it.
                            if filter == .all, let heading = section.heading {
                                SectionTitle(heading)
                            }
                            ForEach(items) { assignment in
                                NavigationLink {
                                    Screen { TaskDetailScreen(assignment: assignment) }
                                } label: {
                                    AssignmentCard(assignment: assignment, now: now,
                                                   isRefining: coordinator.isRefining(assignment),
                                                   localPlan: coordinator.localPlanReason(for: assignment),
                                                   seePlus: { showingPaywall = true })
                                }
                                .buttonStyle(PressStyle())
                                // The window shows the same title, so "the element
                                // labelled <title>" is genuinely ambiguous on this
                                // screen — and the two do different things. A UI
                                // test that picks the wrong one lands in Focus Mode
                                // and reports that the plan is missing.
                                .accessibilityIdentifier("assignmentCard")
                                // Long-press rather than swipe: this is a stack of
                                // boxes, not a List, so there is no swipe
                                // affordance to hang it off.
                                .contentShape(.contextMenuPreview,
                                              RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))
                                .contextMenu {
                                    Button("Delete assignment", systemImage: "trash", role: .destructive) {
                                        confirmingDelete = assignment
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func focus(on record: PlanSessionRecord) {
        // The timer holds this step: it stays.
        coordinator.claim(record.subtask?.assignment)
        focusing = record
    }

    // MARK: - Selection

    /// The group of an open assignment.
    private func group(for assignment: Assignment, now: Date) -> Group {
        let cal = Calendar.current
        if assignment.deadline < now { return .overdue }
        if cal.isDateInToday(assignment.deadline) { return .today }
        if let week = cal.date(byAdding: .day, value: 7, to: now),
           assignment.deadline <= week { return .thisWeek }
        return .later
    }

    private func weekFit(now: Date) -> WeekFit? {
        guard coordinator.lastRunSucceeded else { return nil }
        return WeekFit(unplaceable: coordinator.unplacedItems,
                       workload: coordinator.workload, now: now)
    }

    /// Work the week cannot fit before its deadlines.
    private func weekFitNotice(_ fit: WeekFit) -> some View {
        let steps = fit.items.count
        return ProblemBox(
            title: "\(steps) \(steps == 1 ? "step doesn't" : "steps don't") fit before \(steps == 1 ? "its deadline" : "their deadlines")",
            message: "\(HomeScreen.duration(fit.minutesNeedingTime)) of work. Split a long step, "
                + "change an estimate, or talk to your teacher."
        ) {
            AlbusButton(title: "See which", kind: .soft, isSmall: true, hugs: true) { filter = .needsTime }
        }
        .accessibilityIdentifier("weekFitNotice")
    }

    // MARK: - The window

    /// What Home says first: a problem when there is one, then what is
    /// happening now or next, then that there is nothing to do.
    ///
    /// The one Albus on Home stands here, and his face follows the week. He is
    /// also the way into the notification settings, as he always was.
    private func window(now: Date, next: PlanSessionRecord?) -> WindowLook {
        let mood = AlbusCactus.Mood(coordinator.workload)
        var look = WindowLook(top: .greeting(greeting(at: now)))
        look.keepsTrailing = true
        look.foldedTitle = greeting(at: now)
        look.figure = .albus(mood: mood, isWorried: problem != nil)
        look.figureAction = ("Notification settings", { destination = .notificationSettings })

        if let problem {
            look.tone = .amber
            look.title = problem.title
            look.line = problem.line
            look.button = AlbusButton(title: problem.button, hugs: true, action: problem.fix)
        } else if let next {
            let next = UpNext(record: next, now: now)
            look.title = next.title
            look.line = next.line
            look.button = AlbusButton(title: "Focus", kind: .white, icon: .play, hugs: true) {
                focus(on: next.record)
            }
        } else if openHere > 0 {
            // Work, and nothing placed for it: the boxes below say why.
            look.top = .plain
            look.title = greeting(at: now)
        } else if filter == .dueSoon || filter == .overdue {
            // The window says it once; the list below stays empty.
            look.title = filter == .dueSoon ? "Nothing due in the next 7 days" : "Nothing's overdue"
        } else {
            let isFirst = !hasAssignments
            look.title = isFirst ? "Your week is open" : "All caught up"
            look.line = isFirst ? (showsTaskMeter ? nil : "Add the first thing that's due.")
                                : "Nothing open right now."
            look.button = AlbusButton(title: "Add an assignment", kind: .white, hugs: true) { addTask() }
        }
        return look
    }

    /// "Good afternoon, Maya", or only the greeting while there is no name.
    private func greeting(at now: Date) -> String {
        let words = switch Calendar.current.component(.hour, from: now) {
        case 0..<12: "Good morning"
        case 12..<18: "Good afternoon"
        default: "Good evening"
        }
        return preferences.firstName.isEmpty ? words : "\(words), \(preferences.firstName)"
    }

    /// The plan's open-task limit, when it is the thing stopping the student.
    private var taskLimitReached: Bool {
        guard let limit = entitlements.plan.tasks.limit, limit > 0 else { return false }
        return openHere >= limit
    }

    private var openHere: Int { open.count }

    /// Whether the meter is showing, which already says what a task-limit
    /// refusal would.
    private var showsTaskMeter: Bool {
        taskLimitReached || (uncountedOnPhone > 0 && !coordinator.serverCountSettling)
    }

    /// Something the student did that did not go through.
    ///
    /// The AI still writing steps, or the phone having planned without it, is
    /// not here: each is said on the assignment's own box. Neither is being
    /// signed out — `RootView` shows the sign-in screen for that, so a line
    /// about it here could never appear.
    private struct Problem {
        let title: String
        let line: String?
        let button: String
        let fix: () -> Void
    }

    private var problem: Problem? {
        // An unsaved change comes first: it is the one problem that loses work.
        if let unsaved = coordinator.unsaved {
            let again = unsaved == .failedAgain
            return Problem(
                title: again ? "It still won't save" : "Your last change didn't save",
                line: again
                    ? "This phone is refusing to store it. If it's nearly full, freeing some space usually fixes it."
                    : "If Albus closes now, it's lost.",
                button: "Save again") { coordinator.retrySave(context: context) }
        }
        switch coordinator.problem {
        case nil:
            return nil
        case .notRebuilt:
            return Problem(title: "Your week didn't update",
                           line: "The times below are from before your last change.",
                           button: "Rebuild now") {
                coordinator.reschedule(context: context, availability: preferences.availability)
            }
        case .refused(let why, let kept):
            // The title already says the general case; the line is for a reason.
            // So does the meter, when it is a full plan that refused.
            let advice = " Finish one, or move up a plan."
            let reason = why == PlanService.Failure.unexplained ? nil
                : showsTaskMeter && why.hasSuffix(advice) ? String(why.dropLast(advice.count)) : why
            let stays = kept ? "You've started on it, so it stays until Albus next opens, and what you do on it is kept." : nil
            let line = [reason, stays].compactMap { $0 }.joined(separator: " ")
            return Problem(title: "Albus can't plan that", line: line.isEmpty ? nil : line,
                           button: "Got it") { coordinator.dismissProblem() }
        case .taskLimit:
            // The meter already says what a task-limit refusal would.
            guard !showsTaskMeter else { return nil }
            return Problem(title: "That's as many tasks as your plan keeps open",
                           line: "Finish one, or move up a plan.",
                           button: "See plans") { showingPaywall = true }
        }
    }

    /// How full the plan is, as one box rather than two that said nearly the
    /// same thing. Guidance only — a trigger on `public.assignments` enforces
    /// it on every write path (migration 0036), so this being wrong costs a
    /// clearer message, never a bypassed limit.
    ///
    /// The number comes from the server's plan rather than a constant here.
    /// Three tiers means three caps, and a literal in this file is a literal
    /// that will eventually disagree with the one the database enforces.
    @ViewBuilder private var taskMeter: some View {
        if showsTaskMeter, let limit = entitlements.plan.tasks.limit, limit > 0 {
            let missing = coordinator.serverCountSettling ? 0 : uncountedOnPhone
            let counted = min(limit, max(openHere + missing, entitlements.plan.tasks.used))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("\(counted) of \(limit) open tasks")
                        .style(.boxTitle)
                        .foregroundStyle(Tokens.Palette.ink)
                    Spacer(minLength: 0)
                    TextLink("See plans") { showingPaywall = true }
                }
                .padding(.top, -11)
                .padding(.bottom, -9)

                Text(HomeScreen.meterSentence(here: openHere, elsewhere: missing))
                    .style(.line)
                    .foregroundStyle(Tokens.Palette.grey)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)

                if missing > 0 {
                    AlbusButton(title: openHere == 0
                                    ? (missing == 1 ? "Stop counting it" : "Stop counting them")
                                    : "Stop counting the other \(missing)",
                                kind: .soft, isSmall: true, hugs: true) { confirmingRelease = true }
                        .padding(.top, 14)
                    if let releaseFailure {
                        InnerProblem(message: releaseFailure)
                            .padding(.top, 12)
                    }
                }
            }
            .box()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("taskMeter")
        }
    }

    /// The add form, or the plans once this phone's open tasks fill the
    /// plan. The form could only end in a refusal then, after the student had
    /// filled it in, and the notice above already says why.
    private func addTask() {
        if entitlements.taskLimit(reachedBy: openHere) != nil {
            showingPaywall = true
        } else {
            addingTask = true
        }
    }

    /// Open tasks the server counts that are not on this phone: made on
    /// another phone, or before Albus was reinstalled. They can fill the plan
    /// with nothing open here, and only the student knows whether that other
    /// phone is still in use, so they choose whether those stop counting.
    private var uncountedOnPhone: Int {
        PlanCoordinator.uncountedOnPhone(
            used: entitlements.plan.tasks.used, limit: entitlements.plan.tasks.limit,
            openHere: open.count, openHereOnServer: open.count(where: { $0.remoteID != nil }))
    }

    private func releaseUncounted() async {
        releaseFailure = nil
        do {
            try await coordinator.releaseOthers(context: context) { await entitlements.refresh() }
        } catch {
            releaseFailure = (error as? URLError)?.code == .notConnectedToInternet
                ? "Didn't go through. You're offline."
                : "Didn't go through. Tap it again."
        }
    }

    /// Nothing to list. With nothing open at all the window has already said
    /// so; a filter with nothing in it gets one line, because it is usually
    /// good news.
    @ViewBuilder private var emptyState: some View {
        switch filter {
        case .all:
            // Unless the window is busy with a problem.
            if problem != nil {
                NothingHere(title: !hasAssignments ? "Your week is open" : "All caught up",
                            linkTitle: "Add an assignment", link: addTask)
            }
        case .dueSoon:
            if openHere > 0 || problem != nil {
                NothingHere(title: "Nothing due in the next 7 days", isGoodNews: true,
                            linkTitle: showAllTitle, link: showAll)
            }
        case .overdue:
            if openHere > 0 || problem != nil {
                NothingHere(title: "Nothing's overdue",
                            line: openHere == 0 ? nil
                                : "Your \(openHere) open \(openHere == 1 ? "assignment is" : "assignments are") on time.",
                            isGoodNews: true, linkTitle: showAllTitle, link: showAll)
            }
        case .needsTime:
            let empty = HomeScreen.needsTimeEmpty(lastRunSucceeded: coordinator.lastRunSucceeded)
            if empty.isKnown {
                NothingHere(title: empty.title, line: empty.message,
                            isGoodNews: true, linkTitle: showAllTitle, link: showAll)
            } else {
                NothingHere(title: empty.title, line: empty.message, linkTitle: "Rebuild now") {
                    coordinator.reschedule(context: context, availability: preferences.availability)
                }
            }
        case .done:
            NothingHere(title: "Finished assignments land here")
        }
    }

    private var showAllTitle: String? { openHere > 0 ? "Show all" : nil }
    private func showAll() { filter = .all }
}

/// One assignment in the list: its plant, its name, and when it is due.
///
/// No completion toggle. Ticking a whole assignment off from a list is how a
/// student banks six steps they did not do, and it is the same shortcut that
/// made the duration estimates worthless. Completion belongs where the steps
/// are visible.
private struct AssignmentCard: View {
    let assignment: Assignment
    let now: Date
    /// The phone's plan is in place and the AI is still writing the steps, so
    /// the step count is about to change: an empty pot, not a number of leaves.
    var isRefining = false
    /// Why the phone planned this rather than the AI, while that is news.
    var localPlan: PlanCoordinator.LocalPlanReason?
    var seePlus: () -> Void = {}

    private var isClosed: Bool { assignment.isComplete || assignment.isArchived }
    private var done: Int { assignment.subtasks.count(where: { $0.completedAt != nil }) }

    private var note: String? {
        if isRefining { return "Albus is writing the steps" }
        if assignment.subtasks.isEmpty { return "No plan yet" }
        guard let localPlan, !isClosed else { return nil }
        return Self.note(for: localPlan, sessions: assignment.subtasks.count)
    }

    var body: some View {
        HStack(alignment: note == nil ? .center : .top, spacing: 18) {
            Plant(subject: assignment.course?.subjectColor ?? .violet,
                  steps: isRefining ? 0 : assignment.subtasks.count, done: done)
            VStack(alignment: .leading, spacing: 0) {
                Text(assignment.title)
                    .style(.boxTitle)
                    .foregroundStyle(Tokens.Palette.ink)
                Text(detail)
                    .style(.line)
                    .foregroundStyle(Tokens.Palette.grey)
                    .padding(.top, 3)
                if let note {
                    Text(note)
                        .style(.line)
                        .foregroundStyle(Tokens.Palette.grey)
                        .padding(.top, 10)
                    if offersPlus {
                        TextLink("See Plus", action: seePlus)
                            .padding(.top, -6)
                            .padding(.bottom, -12)
                    }
                }
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            if isRefining {
                Spinner()
                    .foregroundStyle(Tokens.Palette.violetDeep)
                    .frame(maxHeight: .infinity)
            } else if isClosed {
                DoneTick()
            }
        }
        .padding(.vertical, -2)
        .box()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(assignment.title)
        .accessibilityValue(spokenProgress)
        .accessibilityHint("Opens the plan")
    }

    /// "HIST 204 · Due Fri, 15 Jan". What is late or due today is bold, since
    /// no heading above the box says it.
    private var detail: AttributedString {
        var parts = [AttributedString(assignment.course?.displayName ?? "General")]
        if assignment.isArchived {
            // A record of work, not work due: no deadline to chase.
            parts.append(AttributedString("Not in your plan"))
        } else {
            let day = DeadlineText.day(assignment.deadline)
            let isOpen = !assignment.isComplete
            if isOpen, assignment.deadline < now {
                parts.append(Self.strong("Overdue · \(day)"))
            } else if isOpen, Calendar.current.isDate(assignment.deadline, inSameDayAs: now) {
                parts.append(Self.strong("Due today"))
            } else {
                parts.append(AttributedString("Due \(day)"))
            }
            if assignment.priorityValue == .high, isOpen { parts.append(AttributedString("High")) }
        }
        return parts.dropFirst().reduce(into: parts[0]) { line, part in
            line.append(AttributedString(" · "))
            line.append(part)
        }
    }

    private static func strong(_ words: String) -> AttributedString {
        var text = AttributedString(words)
        text.font = Tokens.TextStyle.lineBold.font
        text.foregroundColor = Tokens.Palette.ink
        return text
    }

    /// The plant, in words.
    private var spokenProgress: String {
        assignment.subtasks.isEmpty || isRefining ? "" : "\(done) of \(assignment.subtasks.count) steps done"
    }

    private var offersPlus: Bool {
        !isRefining && (localPlan == .aiPlansUsed || localPlan == .aiPlansNotIncluded)
    }

    private static func note(for reason: PlanCoordinator.LocalPlanReason, sessions count: Int) -> String {
        let sessions = "\(count) study \(count == 1 ? "session" : "sessions")"
        return switch reason {
        case .offline: "Planned on this phone while you were offline, as \(sessions)."
        case .aiOff: "AI is off, so Albus split this into \(sessions). You can turn it on in Settings."
        case .aiPlansUsed: "This week's AI plans are used, so Albus split it into \(sessions)."
        case .aiPlansNotIncluded: "Step-by-step plans come with Plus."
        case .unavailable: "Albus couldn't write steps just now, so it split this into \(sessions)."
        }
    }
}
