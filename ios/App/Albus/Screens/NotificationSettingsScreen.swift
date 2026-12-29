import SwiftUI
import SwiftData
import UserNotifications
import AlbusCore

/// When Albus is allowed to speak, and in what voice.
///
/// **This screen is also the second place permission is asked**, and that is
/// the reason it exists rather than being deferred. Before it, the only ask was
/// inside Focus Mode — so a student who never started a focus session could
/// never grant permission, and the entire feature was unreachable for them.
struct NotificationSettingsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Preferences.self) private var preferences
    @Environment(NotificationCoordinator.self) private var notifications
    @Environment(PlanCoordinator.self) private var coordinator
    @Environment(\.modelContext) private var context

    /// Opened over a task to change the study hours, it is a sheet with "Done".
    var isSheet = false

    /// Nil until iOS has answered, so the page never opens on a question that
    /// was already settled.
    @State private var status: UNAuthorizationStatus?
    @State private var isAsking = false

    private let weekdays = [(1, "Sun"), (2, "Mon"), (3, "Tue"), (4, "Wed"),
                            (5, "Thu"), (6, "Fri"), (7, "Sat")]

    private var isAllowed: Bool { status == .authorized || status == .provisional }

    var body: some View {
        Group {
            if isSheet {
                AlbusSheet("Notifications", close: .done { dismiss() }) {
                    permission
                    settings
                }
            } else {
                WindowPage(window) { settings }
            }
        }
        .task { status = await NotificationScheduler().authorizationStatus() }
        // One rebuild when the student leaves, rather than one per toggle.
        .onDisappear {
            // New study hours move the week now, not at the next launch.
            coordinator.reschedule(context: context, availability: preferences.availability)
            notifications.scheduleRebuild(context: context, preferences: preferences,
                                          coordinator: coordinator)
        }
    }

    @ViewBuilder private var settings: some View {
        @Bindable var preferences = preferences
        if isAllowed {
            voice($preferences)
            timing($preferences)
            warnings($preferences)
        }
        // Not a notification setting: it is when work is planned, so a
        // student who turned notifications off can still change it.
        studyWindow($preferences)
    }

    // MARK: - Permission

    private static let inviteTitle = "Let Albus speak first"
    private static let inviteLine = "Albus will tell you what's due, when a block starts, and when your plan stops fitting."
    private static let offTitle = "Notifications are off"
    private static let offLine = "Albus can't reach you until they're turned back on in iOS Settings."

    private var window: WindowLook {
        var look = WindowLook(top: .back(nil, label: "Back") { dismiss() }, title: "Notifications")
        switch status {
        case .notDetermined:
            look.title = Self.inviteTitle
            look.line = Self.inviteLine
            look.figure = .albus(mood: .calm)
            look.button = turnOn(.white)
        case .denied:
            look.tone = .amber
            look.title = Self.offTitle
            look.line = Self.offLine
            look.figure = .albus(mood: .calm, isWorried: true)
            look.button = openSettings()
        default:
            break
        }
        look.foldedTitle = "Notifications"
        return look
    }

    /// The same two questions as the window's, in a box: a sheet's own window
    /// is its title.
    @ViewBuilder private var permission: some View {
        switch status {
        case .notDetermined:
            VStack(alignment: .leading, spacing: 16) {
                BoxWords(title: Self.inviteTitle, line: Self.inviteLine)
                turnOn(.main)
            }
            .box()
        case .denied:
            ProblemBox(title: Self.offTitle, message: Self.offLine) {
                openSettings(isSmall: true)
            }
        default:
            EmptyView()
        }
    }

    private func turnOn(_ kind: AlbusButton.Kind) -> AlbusButton {
        AlbusButton(title: isAsking ? "Asking…" : "Turn on notifications", kind: kind, hugs: true,
                    isBusy: isAsking) {
            isAsking = true
            Task {
                await NotificationScheduler().requestPermission()
                status = await NotificationScheduler().authorizationStatus()
                isAsking = false
                notifications.scheduleRebuild(context: context, preferences: preferences,
                                              coordinator: coordinator)
            }
        }
    }

    /// Nothing in-app can undo a denial, so the only honest thing to offer is
    /// the way to the setting that can.
    private func openSettings(isSmall: Bool = false) -> AlbusButton {
        AlbusButton(title: "Open Settings", isSmall: isSmall, hugs: true) {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            UIApplication.shared.open(url)
        }
    }

    // MARK: - Sections

    @ViewBuilder private func voice(_ preferences: Bindable<Preferences>) -> some View {
        let isSerious = preferences.wrappedValue.seriousMode
        VStack(spacing: 0) {
            // Not "Notifications": that is this screen's title, one line up.
            // Said in the voice the rest of the screen uses — "When Albus
            // speaks" is how Settings names the way here.
            SwitchRow(title: "Let Albus speak", isOn: preferences.notificationsEnabled)
            SwitchRow(title: "Serious mode", line: isSerious ? "Plain and factual. No jokes." : nil,
                      isOn: preferences.seriousMode)
        }
        .box(isTight: true)
        if !isSerious {
            PageLine("Never about work you've already missed.").padding(.top, -4)
        }
    }

    @ViewBuilder private func timing(_ preferences: Bindable<Preferences>) -> some View {
        SectionTitle("When")
        VStack(spacing: 0) {
            hour("Morning brief", value: preferences.briefHour, range: 5...11)
            SwitchRow(title: "Nudge me at the first block each day", isOn: preferences.nudgeEnabled)
            hour("Quiet from", value: preferences.quietStartHour, range: 18...23)
            hour("Quiet until", value: preferences.quietEndHour, range: 4...11)
        }
        .box(isTight: true)

        // "Fewer", not "Quiet": two rows up, "Quiet from" and "Quiet
        // until" are the hours, and this is how many.
        ChoiceBar(options: [1, 2, 3], selection: preferences.maxPerDay) { most in
            most == 1 ? "Fewer" : most == 2 ? "Normal" : "More"
        }
        .accessibilityLabel("Most per day")

        // Said plainly, because the alternative is a student believing a
        // hand-in warning was suppressed to honour a slider.
        PageLine("Warnings about overdue work, work due today, or work that no longer fits are exempt "
                 + "from this daily cap. Quiet hours and iOS settings still apply.")
            .padding(.top, -4)
    }

    @ViewBuilder private func warnings(_ preferences: Bindable<Preferences>) -> some View {
        SectionTitle("Deadline warnings")
        VStack(spacing: 0) {
            SwitchRow(title: "Three days before", isOn: preferences.warnAt72h)
            SwitchRow(title: "The day before", isOn: preferences.warnAt24h)
            SwitchRow(title: "Three hours before", isOn: preferences.warnAt3h)
        }
        .box(isTight: true)
    }

    @ViewBuilder private func studyWindow(_ preferences: Bindable<Preferences>) -> some View {
        SectionTitle("Study window", isFirst: !isAllowed && (!isSheet || status == nil))
        PageLine("When Albus is allowed to place work.").padding(.top, -10)
        hours("School days", from: preferences.windowStartHour, until: preferences.windowEndHour)
        hours("Weekends", from: weekendHour(\.weekendStartHour, fallback: \.windowStartHour),
              until: weekendHour(\.weekendEndHour, fallback: \.windowEndHour))

        VStack(alignment: .leading, spacing: 10) {
            boxTitle("Days off")
            HStack(spacing: 3) {
                ForEach(weekdays, id: \.0) { number, label in
                    dayToggle(number: number, label: label, preferences: preferences)
                }
            }
            .padding(.horizontal, -10)
            .padding(.bottom, -10)
        }
        .box()
    }

    /// A weekend hour that shows the school-day one until it is set. Setting
    /// either end sets both, so the weekend then stops following school days.
    private func weekendHour(_ key: ReferenceWritableKeyPath<Preferences, Int?>,
                             fallback: KeyPath<Preferences, Int>) -> Binding<Int> {
        Binding(
            get: { preferences[keyPath: key] ?? preferences[keyPath: fallback] },
            set: { newValue in
                if preferences.weekendStartHour == nil { preferences.weekendStartHour = preferences.windowStartHour }
                if preferences.weekendEndHour == nil { preferences.weekendEndHour = preferences.windowEndHour }
                preferences[keyPath: key] = newValue
            })
    }

    private func dayToggle(number: Int, label: String,
                           preferences: Bindable<Preferences>) -> some View {
        let isOff = preferences.wrappedValue.daysOff.contains(number)
        // The last available day cannot be switched off: a week with no days in
        // it leaves the scheduler nowhere to place anything, and every step
        // reports unplaceable with no obvious way back.
        let isLastAvailable = !isOff && preferences.wrappedValue.daysOff.count >= 6

        return Button {
            var days = preferences.wrappedValue.daysOff
            if isOff { days.remove(number) } else if !isLastAvailable { days.insert(number) }
            preferences.wrappedValue.daysOff = days
        } label: {
            Text(label)
                .style(isOff ? .lineBold : .line)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(isOff ? Tokens.Palette.violetDeep : Tokens.Palette.ink)
                .frame(maxWidth: .infinity)
                .frame(height: Tokens.Space.touch)
                .background(isOff ? Tokens.Palette.wash : .clear,
                            in: RoundedRectangle(cornerRadius: Tokens.Radius.day, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(isLastAvailable)
        .accessibilityLabel("\(label), \(isOff ? "off" : "studying")")
    }

    // MARK: - Small pieces

    private func boxTitle(_ title: String) -> some View {
        Text(title)
            .style(.boxTitle)
            .foregroundStyle(Tokens.Palette.ink)
    }

    private func hours(_ title: String, from: Binding<Int>, until: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            boxTitle(title)
            HourRangePicker(from: from, until: until, isInBox: true)
        }
        .box()
    }

    private func hour(_ label: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        let words = String(format: "%02d:00", value.wrappedValue)
        return HStack(spacing: 12) {
            Text(label)
                .style(.bodyStrong)
                .foregroundStyle(Tokens.Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(words)
                .style(.bodyStrong.digits)
                .foregroundStyle(Tokens.Palette.ink)
        }
        // The buttons say both, so VoiceOver meets one control rather than
        // three things.
        .accessibilityHidden(true)
        .padding(.trailing, 100)
        .frame(minHeight: 46)
        .overlay(alignment: .trailing) {
            StepperPill(label: label, value: words,
                        canLower: value.wrappedValue > range.lowerBound,
                        canRaise: value.wrappedValue < range.upperBound,
                        lower: { value.wrappedValue -= 1 },
                        raise: { value.wrappedValue += 1 })
        }
    }
}
