import ObjectiveC
import SwiftUI
import UIKit
import XCTest
@testable import Albus

/// Drawing a tool asks the network for nothing, so no company's logo arrives that
/// way (`StudyTool` says why there are none).
///
/// These draw the real views in a window and listen to the app's `URLSession`s,
/// other than background ones, until about a second passes with nothing new. XCTest,
/// not Swift Testing like the rest of this folder, because Swift Testing runs
/// suites side by side and another suite's requests would be heard too. A build
/// with no keys, like the one GitHub's checks make, starts no requests of its own;
/// any that is heard fails the test and is named.
@MainActor
final class ToolRequestTests: XCTestCase {

    func testTheToolsTabFetchesNothing() async throws {
        // Taller than the whole list. The list only builds the cards in view, so
        // on a phone-sized screen most tools would never be drawn.
        try await assertDrawingFetchesNothing(ToolsScreen(), height: 24_000) { window in
            let list = try XCTUnwrap(Self.scrollViews(in: window)
                .max { $0.contentSize.height < $1.contentSize.height })
            let rows = CGFloat(StudyTool.allCases.count / 2)
            XCTAssertGreaterThan(list.contentSize.height, rows * 72, "the tool cards were not drawn")
            XCTAssertLessThanOrEqual(list.contentSize.height, list.bounds.height,
                                     "some tools are off screen, so they were not drawn")
        }
    }

    func testTheLeavingSheetsFetchNothing() async throws {
        let sheets = ZStack {
            ForEach(StudyTool.allCases) { LeavingSheet(tool: $0, onOpen: {}, onCancel: {}) }
        }
        try await assertDrawingFetchesNothing(sheets)
    }

    func testTheToolsInAStepFetchNothing() async throws {
        let chips = VStack {
            ForEach(StudyTool.allCases) { tool in
                ToolChip(tool: tool, compact: true)
                ToolChip(tool: tool)
            }
        }
        try await assertDrawingFetchesNothing(chips, height: 24_000)
    }

    /// The other tests mean nothing if the listener is deaf to the usual ways of
    /// fetching a picture.
    func testTheListenerHearsTheUsualWaysOfFetching() async throws {
        let own = URLSession(configuration: .ephemeral)
        defer { own.invalidateAndCancel() }
        let listener = RequestListener()
        defer { listener.stop() }

        let window = try show(AsyncImage(url: Self.address("async-image")), height: 852)
        defer { window.isHidden = true }
        _ = try? await URLSession.shared.data(from: Self.address("shared"))
        _ = try? await own.data(from: Self.address("own-session"))
        _ = try? await own.download(from: Self.address("download"))

        let all = Set(["async-image", "shared", "own-session", "download"].map(Self.address))
        try await wait(for: "all four requests") { listener.heard.isSuperset(of: all) }
        XCTAssertEqual(listener.heard, all)
    }

    // MARK: Drawing and listening

    /// Draws `view` with one picture of the test's own beneath it. That picture's
    /// request must be heard, which shows the view reached the screen and the
    /// listener works, and it must be the only one.
    private func assertDrawingFetchesNothing(
        _ view: some View, height: CGFloat = 852,
        once drawn: (UIWindow) throws -> Void = { _ in }
    ) async throws {
        let marker = Self.address("marker")
        let listener = RequestListener()
        defer { listener.stop() }

        let window = try show(view.background { AsyncImage(url: marker) }, height: height)
        defer { window.isHidden = true }
        try await wait(for: "the view to be drawn") { listener.heard.contains(marker) }
        try await waitForQuiet(listener)

        try drawn(window)
        XCTAssertEqual(listener.heard, [marker], "drawing a tool started a request")
    }

    /// `.invalid` never resolves, so nothing here reaches a real server.
    private static func address(_ name: String) -> URL {
        URL(string: "https://\(name).invalid/logo.png")!
    }

    private func show(_ view: some View, height: CGFloat) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 393, height: height)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        return window
    }

    private func wait(for what: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(60)
        while !condition() {
            guard Date() < deadline else { return XCTFail("Timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Waits for twenty turns on the main thread, 50 ms or more apart, in a row with
    /// nothing new heard. Turns and not a fixed time, because on a busy machine a
    /// view's own work starts late, and the turns come late with it.
    private func waitForQuiet(_ listener: RequestListener) async throws {
        let deadline = Date().addingTimeInterval(60)
        var (heard, quietTurns) = (listener.heard.count, 0)
        while quietTurns < 20, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
            quietTurns = listener.heard.count == heard ? quietTurns + 1 : 0
            heard = listener.heard.count
        }
    }

    private static func scrollViews(in view: UIView) -> [UIScrollView] {
        ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrollViews)
    }
}

/// Hears every task the app's `URLSession`s start, by standing in front of
/// `URLSessionTask.resume()`. Background sessions, which hand their transfers to
/// the system, are not covered. A `URLProtocol` would not do: a session made with
/// its own configuration never asks the ones registered for the app.
private final class RequestListener: @unchecked Sendable {
    private typealias Resume = @convention(c) (AnyObject, Selector) -> Void

    private let lock = NSLock()
    private var addresses: Set<URL> = []
    private var originals: [(method: Method, resume: IMP)] = []

    var heard: Set<URL> { lock.withLock { addresses } }

    init() {
        let selector = #selector(URLSessionTask.resume)
        let url = URL(string: "https://never-started.invalid")!
        // The classes that do the work are private, so they are found from a task
        // of each kind.
        let kinds: [URLSessionTask] = [URLSession.shared.dataTask(with: url),
                                       URLSession.shared.downloadTask(with: url)]
        for task in kinds {
            guard let method = class_getInstanceMethod(object_getClass(task), selector),
                  !originals.contains(where: { $0.method == method }) else { continue }
            let resume = method_getImplementation(method)
            originals.append((method, resume))
            let listen: @convention(block) (URLSessionTask) -> Void = { [weak self] task in
                if let url = task.originalRequest?.url { self?.hear(url) }
                unsafeBitCast(resume, to: Resume.self)(task, selector)
            }
            method_setImplementation(method, imp_implementationWithBlock(listen))
        }
    }

    func stop() {
        for original in originals {
            // What comes back is the listening one, which holds its block until told.
            imp_removeBlock(method_setImplementation(original.method, original.resume))
        }
        originals = []
    }

    private func hear(_ url: URL) {
        lock.withLock { _ = addresses.insert(url) }
    }
}
