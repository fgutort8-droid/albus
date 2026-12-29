import SwiftUI
import SwiftData
import AlbusCore

/// After signing in: three questions, one deadline, a plan.
///
/// The account already exists by now: `SignInScreen` makes it.
struct OnboardingFlow: View {
    @Environment(\.modelContext) private var context
    @Environment(PlanCoordinator.self) private var coordinator
    @Environment(Preferences.self) private var preferences

    enum Step { case profile, freeTime, deadline, aiPermission, building, meetAlbus }

    @State private var step: Step = .profile

    /// Where onboarding opens. The first task is saved before the plan is
    /// built, while onboarding is marked finished only at "Show me". A task
    /// already on this phone means it was left in between: the answers are
    /// saved too, so it goes on from "Meet Albus" rather than starting again,
    /// which saved the same first task twice and spent a second AI plan (until
    /// 6 December 2026). A run in progress is never moved.
    static func resumeStep(_ step: Step, in context: ModelContext) -> Step {
        guard step == .profile else { return step }
        let saved = (try? context.fetchCount(FetchDescriptor<Assignment>())) ?? 0
        return saved > 0 ? .meetAlbus : .profile
    }

    // Screen 1
    @State private var name = ""
    @State private var program: Preferences.Program = .other
    @State private var load: Preferences.StudyLoad = .standard

    // Free time. School days start at the window every student had before
    // this was asked; weekends start from the morning.
    @State private var schoolFrom = Availability.default.windowStartHour
    @State private var schoolUntil = Availability.default.windowEndHour
    @State private var weekendFrom = 10
    @State private var weekendUntil = 20

    // Screen 2
    @State private var taskTitle = ""
    @State private var taskType = "essay"
    @State private var deadline = Calendar.current.date(byAdding: .day, value: 3, to: .now) ?? .now
    @State private var hours = 2.0

    // Building step: drives the line's slow pulse.
    @State private var pulsing = false
    // The plan is ready: how far Albus's bud has opened.
    @State private var bloom = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var pulses: Bool { pulsing && !reduceMotion }

    var body: some View {
        ZStack {
            Tokens.Palette.page.ignoresSafeArea()
            switch Self.resumeStep(step, in: context) {
            case .profile:    profileStep
            case .freeTime:   freeTimeStep
            case .deadline:   deadlineStep
            case .aiPermission:
                AIPermissionView(
                    onAllow: { preferences.aiAllowed = true; begin() },
                    onNotNow: { preferences.aiAllowed = false; begin() })
            case .building:   buildingStep
            case .meetAlbus:  meetAlbusStep
            }
        }
        .animation(Tokens.Motion.sheet, value: step)
    }

    // MARK: - 1. Profile

    /// Name and study hours, when they are free, then the first deadline.
    private static let stepCount = 3

    private func page<Content: View>(_ number: Int, title: String, line: String? = nil,
                                     button: AlbusButton,
                                     @ViewBuilder content: () -> Content) -> some View {
        WindowPage(WindowLook(progress: (number, Self.stepCount), title: title, line: line,
                              figure: .albus(), bottomSpace: 16), content: content)
            .footBar { button }
    }

    private var profileStep: some View {
        page(1, title: "A few things first",
             button: AlbusButton(title: "Next") { step = .freeTime }) {
            Field("Your name") {
                FieldInput(label: "Your name", prompt: "e.g. Felipe", text: $name)
                    .textInputAutocapitalization(.words)
                    .textContentType(.givenName)
            }

            // One programme is not a question, so the control hides itself
            // rather than presenting a list of length one.
            if Preferences.Program.offered.count > 1 {
                SectionTitle("Your program")
                ChoiceGrid(options: Preferences.Program.offered,
                           selection: Binding($program)) { $0.rawValue }
            }

            SectionTitle("Daily study hours")
            ChoiceGrid(options: Preferences.StudyLoad.allCases,
                       selection: Binding($load)) { $0.title }
        }
    }

    // MARK: - 2. Free time

    /// When study sessions may go. Without it Albus planned 4pm to 10pm every
    /// day, and a student still at school at 4pm got sessions during lessons.
    private var freeTimeStep: some View {
        page(2, title: "When are you free to study?",
             line: "Albus only plans sessions inside these hours.",
             button: AlbusButton(title: "Next") { step = .deadline }) {
            SectionTitle("School days", isFirst: true)
            HourRangePicker(from: $schoolFrom, until: $schoolUntil)
            SectionTitle("Weekends")
            HourRangePicker(from: $weekendFrom, until: $weekendUntil)
        }
    }

    // MARK: - 3. First deadline

    private var deadlineStep: some View {
        page(3, title: "Give me your most urgent deadline",
             button: AlbusButton(
                title: "Build my plan",
                isEnabled: taskTitle.trimmingCharacters(in: .whitespaces).count >= 2,
                // The first plan is the first thing that could go to the AI, so
                // permission is asked here, once, and not again on a later visit.
                action: { if preferences.aiAllowed == nil { step = .aiPermission } else { begin() } })) {
            Field("Task name") {
                FieldInput(label: "Task name", prompt: "e.g. History term paper", text: $taskTitle)
                    .textInputAutocapitalization(.sentences)
                    .onChange(of: taskTitle) {
                        if taskTitle.serverLength > NewAssignment.maxTitleCharacters {
                            taskTitle = taskTitle.cappedForServer(NewAssignment.maxTitleCharacters)
                        }
                    }
            }

            SectionTitle("What kind of work")
            ChoiceGrid(options: TaskType.offered,
                       selection: Binding(
                        get: { TaskType(storedValue: taskType) },
                        set: { if let chosen = $0 { taskType = chosen.rawValue } })) { $0.title }

            HStack(spacing: 8) {
                Text("Deadline")
                    .style(.label)
                    .foregroundStyle(Tokens.Palette.grey)
                Spacer(minLength: 0)
                DateTimePills(date: $deadline, earliest: .now, height: 44)
            }
            .padding(.leading, 18)
            .padding([.vertical, .trailing], 10)
            .background(Tokens.Palette.box,
                        in: RoundedRectangle(cornerRadius: Tokens.Radius.box, style: .continuous))

            HoursField(hours: $hours, range: 0.5...20)
        }
    }

    // `TaskKind` used to be declared here with six cases, while AddTaskSheet
    // had its own eight-entry list — so a student could pick a type when adding
    // a task that onboarding would not offer them. Both now read `TaskType`.

    // MARK: - 3. Building

    private var buildingStep: some View {
        // Albus, not a generic symbol: the mascot is the first thing a student
        // meets. `.calm` because there is no workload to reflect yet.
        VioletPage(window: BigWindow(title: "Building your plan", line: "Give me a moment.", figure: 248)) {
            // It never says how far along it is, because nobody knows; it only
            // breathes, slowly, so the page is not mistaken for a stuck one.
            Capsule()
                .fill(.white.opacity(0.28))
                .overlay(alignment: .leading) {
                    GeometryReader { track in
                        Capsule().fill(.white)
                            .frame(width: track.size.width * (pulses ? 0.72 : 0.6))
                            // Still for a student who asked the system for less
                            // motion, including one who asks while this is
                            // open: turned off, a plain animation takes over
                            // from the repeat, which is what ends it.
                            .animation(pulses ? .easeInOut(duration: 1.6).repeatForever(autoreverses: true)
                                              : .default, value: pulses)
                    }
                }
                .frame(height: 6)
                .padding(.bottom, 23)
                .onAppear { pulsing = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Building your plan")
    }

    // MARK: - 4. Meet Albus

    private var meetAlbusStep: some View {
        // A pasted name can be any length, and this title has a fixed window.
        let greets = !preferences.firstName.isEmpty && preferences.firstName.count <= 20
        return VioletPage(window: BigWindow(
            title: greets ? "Hey \(preferences.firstName),\nyour plan is ready" : "Your plan is ready",
            line: "Add anything else you need to plan with the + button.",
            figure: 248, bloom: bloom)) {
            AlbusButton(title: "Show me", kind: .white) {
                // The permission ask, at the only moment it is obviously
                // reasonable: a plan now exists, so there is something to be
                // notified *about*.
                //
                // It used to be asked only when a focus session started, which
                // meant a student who never ran one could never grant it and
                // Albus could never speak. Asked here it follows a screen that
                // has just explained what Albus does, and a refusal costs
                // nothing — the settings screen can ask again later.
                Task {
                    await NotificationScheduler().requestPermission()
                    preferences.markOnboarded()
                    Analytics.shared.record(.onboardingDone)
                }
            }
        }
        // The first plan is something to be glad about: his bud opens.
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.9).delay(0.35)) { bloom = 1 }
        }
    }

    // MARK: - First plan

    /// Saves the answers, then builds the first plan.
    private func begin() {
        preferences.name = name
        preferences.program = program
        preferences.load = load
        preferences.windowStartHour = schoolFrom
        preferences.windowEndHour = schoolUntil
        preferences.weekendStartHour = weekendFrom
        preferences.weekendEndHour = weekendUntil

        step = .building
        Task {
            // The student names their own subjects once they are in the app;
            // the first assignment does not need one.
            await coordinator.addAssignment(
                NewAssignment(
                    title: taskTitle.trimmingCharacters(in: .whitespaces),
                    taskType: taskType,
                    deadline: deadline,
                    estimatedMinutes: Int(hours * 60),
                    course: nil
                ),
                context: context,
                availability: preferences.availability,
                useAI: preferences.mayUseAI
            )
            // A failed generation must not trap the student in onboarding: the
            // assignment is saved either way, and Task detail explains the gap.
            step = .meetAlbus
        }
    }
}
