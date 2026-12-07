import Foundation
import Testing
@testable import Albus

/// Anonymous usage counts (`Analytics`): when they run, and what they may carry.
///
/// Albus told students on 7 Dec 2026, in its privacy policy and in the App
/// Store listing, that it counts which features get used and nothing about who
/// they are or what they write. These tests hold the code to that sentence.
@MainActor
@Suite("Analytics")
struct AnalyticsTests {

    // MARK: - A sink that records instead of sending

    @MainActor
    final class RecordingSink: AnalyticsSink {
        var starts: [(token: String, host: String)] = []
        var captured: [(name: String, properties: [String: Any])] = []
        var optedOut: Bool?
        var resets = 0

        func start(token: String, host: String) { starts.append((token, host)) }
        func capture(_ name: String, properties: [String: Any]) {
            captured.append((name, properties))
        }
        func setOptedOut(_ optedOut: Bool) { self.optedOut = optedOut }
        func reset() { resets += 1 }
    }

    private static let token = "phc_testtoken"

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "albus.tests.analytics.\(UUID().uuidString)")!
    }

    /// `noticeSeen` is true unless a test is about the notice: the sign-in
    /// screen has shown its line.
    private func make(token: String? = Self.token, allowed: Bool = true, noticeSeen: Bool = true,
                      now: @escaping () -> Date = { .now }) -> (Analytics, RecordingSink) {
        let sink = RecordingSink()
        let defaults = freshDefaults()
        defaults.set(noticeSeen, forKey: Analytics.noticeSeenKey)
        return (Analytics(sink: sink, token: token, allowed: allowed, defaults: defaults, now: now), sink)
    }

    // MARK: - Whether a build counts at all

    @Test("a release build with a project token counts")
    func releaseWithToken() {
        let token = AnalyticsConfig.token(info: { _ in "phc_abc123" }, arguments: [], isDebug: false)
        #expect(token == "phc_abc123")
    }

    @Test("a debug build counts nothing, even with a token")
    func debugCountsNothing() {
        let info: (String) -> Any? = { _ in "phc_abc123" }
        #expect(AnalyticsConfig.token(info: info, arguments: [], isDebug: true) == nil)
        // A UI test or a developer's own phone is not a student, so a debug
        // build counts only when asked to, to try the wiring.
        #expect(AnalyticsConfig.token(info: info, arguments: ["-albus.debug.analytics"], isDebug: true) == "phc_abc123")
    }

    @Test("an empty or unexpanded setting means no counting")
    func unsetMeansOff() {
        for raw in ["", "   ", "$(POSTHOG_PROJECT_TOKEN)"] {
            #expect(AnalyticsConfig.token(info: { _ in raw }, arguments: [], isDebug: false) == nil)
        }
        #expect(AnalyticsConfig.token(info: { _ in nil }, arguments: [], isDebug: false) == nil)
    }

    @Test("a personal API key pasted by mistake is never put in the app")
    func personalKeyIsRefused() {
        // `phx_` keys can read and change the whole PostHog account.
        #expect(AnalyticsConfig.token(info: { _ in "phx_secret" }, arguments: [], isDebug: false) == nil)
        #expect(AnalyticsConfig.token(info: { _ in "sk-anything" }, arguments: [], isDebug: false) == nil)
    }

    @Test("it sends to PostHog's EU host")
    func euHost() {
        #expect(AnalyticsConfig.host == "https://eu.i.posthog.com")
    }

    // MARK: - When it runs

    @Test("nothing starts, or is sent, before the student is signed in")
    func silentBeforeSignIn() {
        let (analytics, sink) = make()
        analytics.record(.onboardingDone)
        #expect(sink.starts.isEmpty)
        #expect(sink.captured.isEmpty)
        #expect(analytics.isRunning == false)
    }

    @Test("signed in, allowed and with a token, it starts once and counts")
    func countsWhenAllThreeHold() {
        let (analytics, sink) = make()
        analytics.setSignedIn(true)
        #expect(sink.starts.count == 1)
        #expect(sink.starts.first?.token == Self.token)
        #expect(sink.starts.first?.host == "https://eu.i.posthog.com")
        #expect(sink.optedOut == false)

        analytics.record(.paywallViewed)
        #expect(sink.captured.map(\.name) == ["paywall_viewed"])

        // Signing in again does not set PostHog up a second time.
        analytics.setSignedIn(true)
        #expect(sink.starts.count == 1)
    }

    @Test("a student who never saw the sign-in notice is not counted, even signed in")
    func silentUntilTheNoticeIsShown() {
        // A session restored when Albus updates goes straight to Home, so
        // being signed in does not prove the notice was seen.
        let (analytics, sink) = make(noticeSeen: false)
        analytics.setSignedIn(true)
        analytics.record(.onboardingDone)
        #expect(sink.starts.isEmpty)
        #expect(sink.captured.isEmpty)
        #expect(analytics.isRunning == false)

        analytics.noticeWasShown()
        #expect(sink.starts.count == 1)
        analytics.record(.onboardingDone)
        #expect(sink.captured.map(\.name) == ["onboarding_done"])
    }

    @Test("the notice is remembered, so it is asked once")
    func noticeIsRemembered() {
        let defaults = freshDefaults()
        let first = Analytics(sink: RecordingSink(), token: Self.token, allowed: true, defaults: defaults)
        #expect(first.hasSeenNotice == false)
        first.noticeWasShown()
        let second = Analytics(sink: RecordingSink(), token: Self.token, allowed: true, defaults: defaults)
        #expect(second.hasSeenNotice == true)
    }

    @Test("a student who switched it off is never counted, and PostHog never starts")
    func offMeansNeverStarted() {
        let (analytics, sink) = make(allowed: false)
        analytics.setSignedIn(true)
        analytics.record(.onboardingDone)
        #expect(sink.starts.isEmpty)
        #expect(sink.captured.isEmpty)
    }

    @Test("switching it off stops the counting, and on resumes it")
    func switchTakesEffectAtOnce() {
        let (analytics, sink) = make()
        analytics.setSignedIn(true)
        analytics.record(.onboardingDone)
        #expect(sink.captured.count == 1)

        analytics.setAllowed(false)
        #expect(sink.optedOut == true)
        analytics.record(.paywallViewed)
        #expect(sink.captured.count == 1)

        analytics.setAllowed(true)
        #expect(sink.optedOut == false)
        #expect(sink.starts.count == 1)
        analytics.record(.paywallViewed)
        #expect(sink.captured.count == 2)
    }

    @Test("a build with no token never starts PostHog")
    func noTokenNeverStarts() {
        let (analytics, sink) = make(token: nil)
        analytics.setSignedIn(true)
        analytics.record(.onboardingDone)
        #expect(sink.starts.isEmpty)
        #expect(sink.captured.isEmpty)
    }

    @Test("signing out stops the counting and gives the phone a new random id")
    func signOutResets() {
        let (analytics, sink) = make()
        analytics.setSignedIn(true)
        analytics.setSignedIn(false)
        #expect(sink.resets == 1)
        #expect(sink.optedOut == true)
        analytics.record(.paywallViewed)
        #expect(sink.captured.isEmpty)
    }

    @Test("an account change resets the id only once PostHog has started")
    func resetNeedsAStart() {
        let (analytics, sink) = make()
        analytics.reset()
        #expect(sink.resets == 0)
        analytics.setSignedIn(true)
        analytics.reset()
        #expect(sink.resets == 1)
    }

    @Test("the same opening reported twice within a minute counts once")
    func openingsAreNotDoubled() {
        var clock = Date(timeIntervalSince1970: 1_000_000)
        let (analytics, sink) = make(now: { clock })
        analytics.setSignedIn(true)

        analytics.record(.appOpened)
        clock.addTimeInterval(5)
        analytics.record(.appOpened)
        #expect(sink.captured.count == 1)

        clock.addTimeInterval(120)
        analytics.record(.appOpened)
        #expect(sink.captured.count == 2)
    }

    // MARK: - What an event can carry

    /// One of every event, with every task type and plan.
    private static var everyEvent: [AnalyticsEvent] {
        var events: [AnalyticsEvent] = [.appOpened, .onboardingDone, .paywallViewed]
        for type in TaskType.allCases {
            events.append(.taskAdded(type: type, aiAllowed: true))
            events.append(.taskAdded(type: type, aiAllowed: false))
        }
        events.append(.planMade(source: .ai))
        events.append(.planMade(source: .phone))
        for tier in EntitlementService.Tier.allCases {
            for period in PurchaseService.Period.allCases {
                events.append(.purchaseStarted(tier: tier, period: period))
                events.append(.purchaseCompleted(tier: tier, period: period))
            }
        }
        for ok in [true, false] {
            for rubric in [true, false] {
                events.append(.markingFinished(succeeded: ok, withRubric: rubric))
            }
            events.append(.focusSessionFinished(stepDone: ok))
        }
        return events
    }

    @Test("every event has a listed name, and the list has no name unused")
    func namesMatchTheList() {
        let used = Set(Self.everyEvent.map(\.name))
        #expect(used == AnalyticsEvent.allNames)
    }

    @Test("an event carries only listed properties, each a yes/no or one of our own words")
    func propertiesAreFromOurVocabulary() {
        // Every word an event can carry is the raw value of one of these.
        let vocabulary: Set<String> =
            Set(TaskType.allCases.map(\.rawValue))
            .union(["ai", "phone"])
            .union(EntitlementService.Tier.allCases.map(\.rawValue))
            .union(PurchaseService.Period.allCases.map(\.rawValue))

        for event in Self.everyEvent {
            for (key, value) in event.properties {
                #expect(AnalyticsFilter.ownProperties.contains(key), "\(event.name) carries \(key)")
                if case .word(let word) = value {
                    #expect(vocabulary.contains(word), "\(event.name).\(key) = \(word)")
                }
            }
        }
    }

    // MARK: - What may leave the phone

    @Test("PostHog's device name, language, screen and network are dropped")
    func filterStripsWhatAlbusDoesNotAsk() {
        let sent: [String: Any] = [
            "task_type": "essay", "ai_allowed": true,
            "$process_person_profile": false, "$geoip_disable": true,
            "$session_id": "abc", "$app_version": "1.0", "$os_version": "26.0",
            "$device_name": "Sam's iPhone", "$device_model": "iPhone17,2",
            "$locale": "en_GB", "$timezone": "Europe/Madrid",
            "$screen_width": 440, "$network_wifi": true,
            "title": "My secret essay",
        ]
        let listed = AnalyticsFilter.allowed(name: "task_added", properties: sent)
        #expect(listed != nil)
        let keys = Set(listed?.keys.map { $0 } ?? [])
        #expect(keys == ["task_type", "ai_allowed", "$process_person_profile", "$geoip_disable",
                         "$session_id", "$app_version", "$os_version"])
    }

    @Test("the markers that keep an event anonymous are never dropped")
    func anonymityMarkersStay() {
        // Dropping either would let PostHog build a profile or look up a
        // location again.
        #expect(AnalyticsFilter.keptByPostHog.contains("$process_person_profile"))
        #expect(AnalyticsFilter.keptByPostHog.contains("$geoip_disable"))
    }

    @Test("events PostHog makes on its own are not sent")
    func unlistedEventsAreDropped() {
        for name in ["Application Opened", "Application Installed", "$screen", "$autocapture",
                     "$feature_flag_called", "$snapshot", "$identify", "$set", "$exception"] {
            #expect(AnalyticsFilter.allowed(name: name, properties: [:]) == nil, "\(name) got through")
        }
    }

    @Test("the device-identifying keys are not on the kept list")
    func noDeviceIdentity() {
        for key in ["$device_name", "$device_id", "$device_model", "$device_manufacturer",
                    "$locale", "$timezone", "$ip", "$app_namespace"] {
            #expect(AnalyticsFilter.keptByPostHog.contains(key) == false, "\(key) is kept")
        }
    }

    // MARK: - The student's switch

    @Test("analytics is on until the student switches it off")
    func onByDefault() {
        let defaults = UserDefaults(suiteName: "albus.tests.analytics.\(UUID().uuidString)")!
        #expect(Preferences.storedAnalyticsAllowed(defaults) == true)
        #expect(Preferences(defaults: defaults).analyticsAllowed == true)
    }

    @Test("the switch is kept, and survives deleting the account")
    func switchIsKept() {
        let defaults = UserDefaults(suiteName: "albus.tests.analytics.\(UUID().uuidString)")!
        let prefs = Preferences(defaults: defaults)
        prefs.analyticsAllowed = false
        #expect(Preferences.storedAnalyticsAllowed(defaults) == false)
        #expect(Preferences(defaults: defaults).analyticsAllowed == false)

        // A device setting, like the notification ones: whoever signs in next
        // on this phone has not asked to be counted.
        prefs.resetAfterAccountDeletion()
        #expect(Preferences(defaults: defaults).analyticsAllowed == false)
    }

    @Test("the sign-in screen says what is counted and where to stop it")
    func signInSaysSo() {
        #expect(SignInScreen.analyticsNotice.contains("Settings"))
        #expect(SignInScreen.analyticsNotice.contains("never your name"))
    }
}
