import Foundation
import PostHog

// MARK: - What is counted

/// Everything Albus counts, and nothing else.
///
/// Analytics here answers "which parts of Albus get used, and where do
/// students stop", never "what did this student write". So an event is a name
/// and a few properties, and every property is one of our own enum cases or a
/// yes/no. There is no case that takes a string a student typed: a task's
/// title, notes, the text of a rubric or of a piece of work, a name or an email
/// cannot be put in an event, because the type has nowhere to put them.
///
/// Adding an event means adding a case here and listing it in the privacy
/// policy (`website/privacy/index.html`) and `docs/app-store/app-privacy.md`.
/// `AnalyticsFilter` drops anything that is not in this list on the way out,
/// so an event added anywhere else never leaves the phone.
enum AnalyticsEvent: Equatable, Sendable {
    /// Albus came to the front for a signed-in student.
    case appOpened
    /// Onboarding finished and the first plan is on screen.
    case onboardingDone
    /// A task was added, of this kind, with the AI allowed or not.
    case taskAdded(type: TaskType, aiAllowed: Bool)
    /// A task got a plan, written by the AI or made on the phone.
    case planMade(source: PlanSource)
    /// The plans screen opened.
    case paywallViewed
    /// The student tapped to buy a plan, and Apple's sheet opened.
    case purchaseStarted(tier: EntitlementService.Tier, period: PurchaseService.Period)
    /// The server reported the plan the student bought.
    case purchaseCompleted(tier: EntitlementService.Tier, period: PurchaseService.Period)
    /// A marking ended, and whether it was against a rubric.
    case markingFinished(succeeded: Bool, withRubric: Bool)
    /// A focus timer ended, and whether the student ticked the step off.
    case focusSessionFinished(stepDone: Bool)

    enum PlanSource: String, Sendable {
        case ai, phone
    }

    /// The name that goes on the wire. Stable: renaming one splits its history.
    var name: String {
        switch self {
        case .appOpened: "app_opened"
        case .onboardingDone: "onboarding_done"
        case .taskAdded: "task_added"
        case .planMade: "plan_made"
        case .paywallViewed: "paywall_viewed"
        case .purchaseStarted: "purchase_started"
        case .purchaseCompleted: "purchase_completed"
        case .markingFinished: "marking_finished"
        case .focusSessionFinished: "focus_session_finished"
        }
    }

    var properties: [String: AnalyticsValue] {
        switch self {
        case .appOpened, .onboardingDone, .paywallViewed:
            [:]
        case .taskAdded(let type, let aiAllowed):
            ["task_type": .word(type.rawValue), "ai_allowed": .flag(aiAllowed)]
        case .planMade(let source):
            ["source": .word(source.rawValue)]
        case .purchaseStarted(let tier, let period), .purchaseCompleted(let tier, let period):
            ["tier": .word(tier.rawValue), "period": .word(period.rawValue)]
        case .markingFinished(let succeeded, let withRubric):
            ["succeeded": .flag(succeeded), "with_rubric": .flag(withRubric)]
        case .focusSessionFinished(let stepDone):
            ["step_done": .flag(stepDone)]
        }
    }

    /// Every name an event can have. `AnalyticsFilter` lets only these through.
    static let allNames: Set<String> = [
        "app_opened", "onboarding_done", "task_added", "plan_made", "paywall_viewed",
        "purchase_started", "purchase_completed", "marking_finished", "focus_session_finished",
    ]
}

/// A property value: one of our own words, or a yes/no. Never free text.
enum AnalyticsValue: Equatable, Sendable {
    case word(String)
    case flag(Bool)

    var wire: Any {
        switch self {
        case .word(let text): text
        case .flag(let on): on
        }
    }
}

// MARK: - What may leave the phone

/// The last check before anything is sent.
///
/// PostHog adds properties of its own to every event, among them the device's
/// name, which people often set to their own ("Sam's iPhone"), the screen
/// size, the language and whether the phone is on wifi. None of those answers a
/// question Albus asks, so only a short list survives: the version of Albus and
/// of iOS, the kind of device, and the markers PostHog itself needs to treat
/// the event as anonymous.
enum AnalyticsFilter {

    /// PostHog's own properties that are kept.
    ///
    /// - `$process_person_profile` and `$geoip_disable` are what tell the
    ///   server not to build a profile or look up a location. Dropping them
    ///   would switch both back on, so they must stay.
    /// - `$session_id` and `$window_id` are random per launch.
    static let keptByPostHog: Set<String> = [
        "$process_person_profile", "$geoip_disable", "$session_id", "$window_id",
        "$app_version", "$app_build", "$os_name", "$os_version", "$device_type",
        "$is_testflight", "$lib", "$lib_version",
    ]

    static let ownProperties: Set<String> = [
        "task_type", "ai_allowed", "source", "tier", "period",
        "succeeded", "with_rubric", "step_done",
    ]

    /// Nil when the event is not one of ours, so it is not sent at all.
    static func allowed(name: String, properties: [String: Any]) -> [String: Any]? {
        guard AnalyticsEvent.allNames.contains(name) else { return nil }
        return properties.filter {
            keptByPostHog.contains($0.key) || ownProperties.contains($0.key)
        }
    }
}

// MARK: - Whether it runs at all

enum AnalyticsConfig {
    /// PostHog's EU Cloud ingestion host. The data is stored in Frankfurt.
    static let host = "https://eu.i.posthog.com"

    /// The project token, or nil for a build that sends nothing.
    static func token(_ bundle: Bundle = .main) -> String? {
#if DEBUG
        let isDebug = true
#else
        let isDebug = false
#endif
        return token(info: { bundle.object(forInfoDictionaryKey: $0) },
                     arguments: ProcessInfo.processInfo.arguments,
                     isDebug: isDebug)
    }

    static func token(info: (String) -> Any?, arguments: [String], isDebug: Bool) -> String? {
        // A debug build is a developer's phone or a UI test, never a student,
        // and its taps would be counted as if they were one's.
        if isDebug && !arguments.contains("-albus.debug.analytics") { return nil }
        guard let raw = info("POSTHOG_PROJECT_TOKEN") as? String else { return nil }
        // An unset build setting arrives empty, or unexpanded.
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value.hasPrefix("$(") { return nil }
        // Project tokens start with `phc_`. A personal API key (`phx_`) can
        // read and change the whole account, so one pasted here by mistake
        // must never be put inside an app.
        return value.hasPrefix("phc_") ? value : nil
    }
}

// MARK: - The switchboard

/// Where PostHog is set up, switched on and off, and where events go.
@MainActor
protocol AnalyticsSink: AnyObject {
    func start(token: String, host: String)
    func capture(_ name: String, properties: [String: Any])
    func setOptedOut(_ optedOut: Bool)
    func reset()
}

/// Counts what `AnalyticsEvent` lists, when and only when all of these hold:
///
/// 1. the build has a project token (`AnalyticsConfig`),
/// 2. the student has not switched it off in Settings (`Preferences`), and
/// 3. the student is signed in, and
/// 4. the sign-in screen has shown them the line that says Albus counts which
///    features get used (`noticeWasShown`).
///
/// Until all four hold, PostHog is not even started: nothing is stored on the
/// phone for it and nothing is sent. Signed in is not proof of the fourth: a
/// student whose session is restored when Albus updates never meets the
/// sign-in screen, so they are not counted until they next do.
///
/// The counts are never tied to an account. `identify` is never called, no
/// person profile is made, and the random id PostHog keeps on the phone is
/// replaced whenever the account changes (`reset`).
@MainActor
final class Analytics {
    static let shared = Analytics()

    /// Remembers that the sign-in screen has shown its notice on this phone.
    static let noticeSeenKey = "albus.analytics.noticeSeen"

    private let sink: AnalyticsSink
    private let token: String?
    private let defaults: UserDefaults
    private let now: () -> Date

    private(set) var isAllowed: Bool
    private(set) var isSignedIn = false
    private(set) var hasSeenNotice: Bool
    private var started = false
    private var lastOpened: Date?

    init(sink: AnalyticsSink = PostHogSink(),
         token: String? = AnalyticsConfig.token(),
         allowed: Bool = Preferences.storedAnalyticsAllowed(),
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = { .now }) {
        self.sink = sink
        self.token = token
        self.isAllowed = allowed
        self.defaults = defaults
        self.hasSeenNotice = defaults.bool(forKey: Self.noticeSeenKey)
        self.now = now
    }

    /// Whether events are being counted right now.
    var isRunning: Bool { token != nil && isAllowed && isSignedIn && hasSeenNotice }

    /// The sign-in screen is on screen, with the line that says what is
    /// counted. Remembered, so it is asked once.
    func noticeWasShown() {
        guard !hasSeenNotice else { return }
        hasSeenNotice = true
        defaults.set(true, forKey: Self.noticeSeenKey)
        apply()
    }

    func setAllowed(_ allowed: Bool) {
        isAllowed = allowed
        apply()
    }

    func setSignedIn(_ signedIn: Bool) {
        let wasSignedIn = isSignedIn
        isSignedIn = signedIn
        // Whoever signs in next is a different student, so the random id goes
        // with the one who left.
        if wasSignedIn && !signedIn { reset() }
        apply()
    }

    func record(_ event: AnalyticsEvent) {
        guard isRunning, started else { return }
        // Foreground and launch can both report the same opening.
        if case .appOpened = event {
            if let last = lastOpened, now().timeIntervalSince(last) < 60 { return }
            lastOpened = now()
        }
        sink.capture(event.name, properties: event.properties.mapValues(\.wire))
    }

    /// A new random id, as after an account was deleted or changed.
    func reset() {
        guard started else { return }
        sink.reset()
    }

    private func apply() {
        if isRunning {
            if !started {
                guard let token else { return }
                sink.start(token: token, host: AnalyticsConfig.host)
                started = true
            }
            // PostHog remembers an earlier opt-out across launches.
            sink.setOptedOut(false)
        } else if started {
            sink.setOptedOut(true)
        }
    }
}

// MARK: - PostHog

@MainActor
final class PostHogSink: AnalyticsSink {
    private var sdk: PostHogSDK = .shared
    private var config: PostHogConfig?
    private let isolated: Bool
    private let tune: (PostHogConfig) -> Void

    /// - Parameters:
    ///   - isolated: for tests, which then run the real SDK on a private
    ///     instance, so the shared one is never touched.
    ///   - tune: for tests only, which change where the SDK sends (an
    ///     intercepted session) and how quickly. It runs after every privacy
    ///     setting below, so it can't be what keeps them in place.
    init(isolated: Bool = false, tune: @escaping (PostHogConfig) -> Void = { _ in }) {
        self.isolated = isolated
        self.tune = tune
    }

    func start(token: String, host: String) {
        let config = PostHogConfig(projectToken: token, host: host)

        // No profile per person, and no location from the IP address.
        config.personProfiles = .never
        config.disableGeoIp = true
        config.setDefaultPersonProperties = false

        // Only the events in `AnalyticsEvent`: nothing recorded by itself.
        config.captureApplicationLifecycleEvents = false
        config.captureScreenViews = false
        config.captureElementInteractions = false
        config.enableSwizzling = false
        config.sendFeatureFlagEvent = false
        config.preloadFeatureFlags = false
        config.sessionReplay = false
        config.surveys = false
        config.errorTrackingConfig.autoCapture = false

        // The last check: unnamed events and unlisted properties are dropped.
        config.setBeforeSend { event in
            guard let kept = AnalyticsFilter.allowed(name: event.event,
                                                     properties: event.properties) else { return nil }
            event.properties = kept
            return event
        }

        tune(config)
        if isolated {
            sdk = PostHogSDK.with(config)
        } else {
            sdk.setup(config)
        }
        self.config = config
    }

    func capture(_ name: String, properties: [String: Any]) {
        sdk.capture(name, properties: properties)
    }

    func setOptedOut(_ optedOut: Bool) {
        if optedOut {
            sdk.optOut()
        } else {
            sdk.optIn()
        }
    }

    /// A new random id and a new session, made on the phone and told to nobody.
    ///
    /// Not `sdk.reset()`. In 3.98.2 that also asks PostHog for feature flags,
    /// which Albus doesn't use, in a request that carries the time zone and a
    /// device id no reset replaces, and it asks even when counting is off.
    func reset() {
        config?.storageManager?.setAnonymousId(UUID().uuidString.lowercased())
        sdk.startSession()
    }

    /// For tests: sends what is queued now.
    func flush() {
        sdk.flush()
    }
}
