import Foundation
import Supabase
import Testing
@testable import Albus

/// The Grader checks the work's length before sending it, and must measure it
/// as the server does: after the server's normalising, in UTF-16 units. It
/// counted what the student sees until 6 December 2026, so emoji-heavy work
/// was sent to be refused, short-looking emoji work was refused on the phone,
/// and work with long runs of spaces was refused although the server takes it.
@Suite("The Grader measures work as the server does", .serialized)
struct GraderLengthTests {

    private let family = "👨‍👩‍👧‍👦"

    private func service() -> GradingService {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingServer.self]
        let storage = ResilientAuthStorage(fallback: UserDefaults(suiteName: "albus.tests.\(UUID().uuidString)")!,
                                           keychain: MemoryKeychain())
        let client = SupabaseClient(
            supabaseURL: URL(string: "https://grader-length.invalid")!, supabaseKey: "unit-placeholder",
            options: .init(auth: .init(storage: storage, autoRefreshToken: false),
                           global: .init(session: URLSession(configuration: config))))
        return GradingService(client: client)
    }

    /// Runs `grade` and returns the failure, if it was one of the length checks.
    private func lengthFailure(_ work: String) async -> GradingService.Failure? {
        do {
            _ = try await service().grade(work: work, rubricID: nil, assignmentID: nil, presentation: nil)
        } catch let failure as GradingService.Failure where failure == .tooShort
                    || failure == .tooLong(GradingService.maxWorkCharacters) {
            return failure
        } catch {}
        return nil
    }

    @Test("emoji work over the server's limit is refused on the phone, before it is sent")
    func emojiOverTheLimitIsRefusedHere() async {
        CountingServer.reset()
        // 3,800 characters to the eye, 22,800 to the server.
        let work = String(repeating: family + " ", count: 1_900)
        #expect(await lengthFailure(work) == .tooLong(GradingService.maxWorkCharacters))
        #expect(CountingServer.requests == 0)
    }

    @Test("emoji work long enough for the server is not refused as too short")
    func emojiLongEnoughIsSent() async {
        CountingServer.reset()
        // 30 characters to the eye, 330 to the server, whose minimum is 200.
        let work = String(repeating: family, count: 30)
        #expect(await lengthFailure(work) == nil)
        #expect(CountingServer.requests > 0)
    }

    @Test("work that is within the limit once its spaces are collapsed is sent")
    func spacesCollapsedBelowTheLimitIsSent() async {
        CountingServer.reset()
        // 28,000 characters as typed, 9,999 after the server's normalising.
        let work = String(repeating: "word" + String(repeating: " ", count: 10), count: 2_000)
        #expect(work.count > GradingService.maxWorkCharacters)
        #expect(await lengthFailure(work) == nil)
        #expect(CountingServer.requests > 0)
    }
}

/// Counts requests and answers every one with a server error, so a test can
/// tell whether `grade` sent the work at all.
private final class CountingServer: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var count = 0
    static var requests: Int { lock.lock(); defer { lock.unlock() }; return count }
    static func reset() { lock.lock(); count = 0; lock.unlock() }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock(); Self.count += 1; Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"error":"TEST"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
