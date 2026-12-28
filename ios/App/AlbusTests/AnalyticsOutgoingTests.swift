import Foundation
import Testing
import PostHog
@testable import Albus

// MARK: - A network that only listens

/// What PostHog's own SDK put on the wire, caught before it left the process.
final class SentLog: @unchecked Sendable {
    struct Request {
        let host: String
        let path: String
        let body: Data
    }

    static let shared = SentLog()
    private let lock = NSLock()
    private var requests: [Request] = []

    func add(_ request: Request) {
        lock.lock(); defer { lock.unlock() }
        requests.append(request)
    }

    func clear() {
        lock.lock(); defer { lock.unlock() }
        requests = []
    }

    var all: [Request] {
        lock.lock(); defer { lock.unlock() }
        return requests
    }

    /// Every event in every batch the SDK tried to send.
    var events: [[String: Any]] {
        all.flatMap { request -> [[String: Any]] in
            guard request.path.contains("batch"),
                  let object = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any],
                  let batch = object["batch"] as? [[String: Any]] else { return [] }
            return batch
        }
    }
}

final class CapturingURLProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                body.append(buffer, count: count)
            }
        }
        let url = request.url!
        SentLog.shared.add(.init(host: url.host ?? "", path: url.path, body: body))

        let reply = url.path.contains("batch") ? #"{"status":1}"# : "{}"
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - The test

/// Runs PostHog's real SDK, with `Analytics` and `PostHogSink` exactly as the
/// app builds them, and reads what it sends. `AnalyticsTests` uses a recording
/// stand-in for the SDK; these are the tests that would fail if the filter were
/// no longer installed, if `identify`-style data crept in, or if the Settings
/// switch stopped stopping.
@MainActor
@Suite("Analytics: what really leaves the phone", .serialized)
struct AnalyticsOutgoingTests {

    /// Long for a Mac that has just started a simulator and is busy with it. A
    /// test that passes stops waiting at once.
    private func waitUntil(_ what: String, timeout: Double = 60,
                           _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { Issue.record("Timed out waiting for \(what)"); return }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Its own for each test. The SDK keeps its queue and its ids on disk by
    /// token, so the last count of one test could be sent again in the next.
    private let token = "phc_\(UUID().uuidString)"

    private func names(_ events: [[String: Any]]) -> [String] {
        events.compactMap { $0["event"] as? String }
    }

    private func listeningSink() -> PostHogSink {
        PostHogSink(isolated: true) { config in
            let session = URLSessionConfiguration.ephemeral
            session.protocolClasses = [CapturingURLProtocol.self]
            config.urlSessionConfiguration = session
            // Readable bodies and no waiting; neither touches a privacy setting.
            config.compression = .none
            config.flushAt = 1
            config.flushIntervalSeconds = 1
        }
    }

    @Test("only listed events and listed properties are sent, to the EU host, and the switch stops them")
    func realSDKSendsOnlyWhatIsListed() async throws {
        SentLog.shared.clear()

        let sink = listeningSink()
        let defaults = UserDefaults(suiteName: "albus.tests.outgoing.\(UUID().uuidString)")!
        defaults.set(true, forKey: Analytics.noticeSeenKey)
        let analytics = Analytics(sink: sink, token: token, allowed: true,
                                  defaults: defaults)
        analytics.setSignedIn(true)
        #expect(analytics.isRunning)

        // Two real events...
        analytics.record(.taskAdded(type: .essay, aiAllowed: true))
        analytics.record(.purchaseStarted(tier: .plus, period: .monthly))
        // ...and what a careless change would send through the same door: a
        // listed event carrying a student's text and the device's name, and an
        // event that is not on the list at all.
        sink.capture("task_added", properties: ["title": "My secret essay on Hamlet",
                                                "$device_name": "Sam's iPhone",
                                                "$locale": "en_GB"])
        sink.capture("essay_text_typed", properties: ["text": "Dear diary"])
        sink.flush()

        try await waitUntil("three events") { SentLog.shared.events.count >= 3 }
        // Long enough for a fourth, had the unlisted one been let through.
        try await Task.sleep(for: .seconds(1.5))

        let sent = SentLog.shared.events
        #expect(names(sent).sorted() == ["purchase_started", "task_added", "task_added"],
                "sent: \(names(sent))")

        let allowedKeys = AnalyticsFilter.keptByPostHog.union(AnalyticsFilter.ownProperties)
        let neverSent = ["title", "text", "$device_name", "$device_model", "$device_manufacturer",
                         "$locale", "$timezone", "$screen_width", "$screen_height",
                         "$network_wifi", "$network_cellular", "$app_namespace",
                         "$set", "$set_once", "$groups"]
        for event in sent {
            let properties = event["properties"] as? [String: Any] ?? [:]
            for key in properties.keys {
                #expect(allowedKeys.contains(key), "\(event["event"] ?? "?") sent \(key)")
            }
            for key in neverSent {
                #expect(properties[key] == nil, "\(event["event"] ?? "?") sent \(key)")
            }
            // Anonymous: the SDK is told to build no profile and look up no place.
            #expect(properties["$process_person_profile"] as? Bool == false)
            #expect(properties["$geoip_disable"] as? Bool == true)
        }

        // Only to PostHog's EU hosts, and under the project's token. Events
        // go to one host. The SDK also downloads its own settings from
        // PostHog's EU assets host (it has no switch for that in 3.98.2): a
        // GET with the token in the address and nothing in the body.
        let all = SentLog.shared.all
        #expect(all.isEmpty == false)
        let destinations = all.map { "\($0.host)\($0.path)" }
        let batches = all.filter { $0.path.contains("batch") }
        let others = all.filter { !$0.path.contains("batch") }
        #expect(batches.isEmpty == false)
        #expect(batches.allSatisfy { $0.host == "eu.i.posthog.com" }, "events sent to: \(destinations)")
        #expect(others.allSatisfy {
            $0.host == "eu-assets.i.posthog.com" && $0.path == "/array/\(token)/config" && $0.body.isEmpty
        }, "other requests: \(destinations)")
        let body = batches.first.flatMap { try? JSONSerialization.jsonObject(with: $0.body) as? [String: Any] }
        #expect(body?["api_key"] as? String == token)

        // The Settings switch: off, and nothing more is sent, even by a call
        // that goes straight to the SDK.
        analytics.setAllowed(false)
        let before = SentLog.shared.events.count
        analytics.record(.paywallViewed)
        sink.capture("paywall_viewed", properties: [:])
        sink.flush()
        try await Task.sleep(for: .seconds(1.5))
        #expect(SentLog.shared.events.count == before, "events were sent while counting was off")

        // On again, and it resumes.
        analytics.setAllowed(true)
        analytics.record(.paywallViewed)
        sink.flush()
        try await waitUntil("counting to resume") { SentLog.shared.events.count > before }
        #expect(names(SentLog.shared.events).last == "paywall_viewed")
    }

    /// Three counts, and one thing between each two: a sign-out, with counting
    /// on or switched off, and then the reset that follows a deleted account.
    @Test("signing out gives the next student a new id, and tells PostHog nothing", arguments: [true, false])
    func signingOutSendsNothing(whileCounting: Bool) async throws {
        SentLog.shared.clear()

        let sink = listeningSink()
        let defaults = UserDefaults(suiteName: "albus.tests.outgoing.\(UUID().uuidString)")!
        defaults.set(true, forKey: Analytics.noticeSeenKey)
        let analytics = Analytics(sink: sink, token: token, allowed: true, defaults: defaults)

        analytics.setSignedIn(true)
        analytics.record(.paywallViewed)
        sink.flush()
        try await waitUntil("the first student's count") { SentLog.shared.events.count == 1 }

        analytics.setAllowed(whileCounting)
        analytics.setSignedIn(false)
        // Long enough for a request, had one been started.
        try await Task.sleep(for: .seconds(1.5))
        #expect(SentLog.shared.events.count == 1)

        analytics.setAllowed(true)
        analytics.setSignedIn(true)
        analytics.record(.paywallViewed)
        sink.flush()
        try await waitUntil("the next student's count") { SentLog.shared.events.count == 2 }

        analytics.reset()
        try await Task.sleep(for: .seconds(1.5))
        #expect(SentLog.shared.events.count == 2)
        analytics.record(.paywallViewed)
        sink.flush()
        try await waitUntil("the count after a reset") { SentLog.shared.events.count == 3 }

        let sent = SentLog.shared.events
        let ids = sent.compactMap { $0["distinct_id"] as? String }
        let sessions = sent.compactMap { ($0["properties"] as? [String: Any])?["$session_id"] as? String }
        #expect(ids.count == 3 && Set(ids).count == 3, "three students were counted under \(ids)")
        #expect(sessions.count == 3 && Set(sessions).count == 3, "three students shared the sessions \(sessions)")

        // Counts, and the SDK's own settings file: nothing else, and above all
        // not the feature-flag request that PostHog's own reset sends.
        let paths = SentLog.shared.all.map(\.path)
        #expect(paths.allSatisfy { $0.contains("batch") || $0 == "/array/\(token)/config" },
                "requests: \(paths)")
    }
}
