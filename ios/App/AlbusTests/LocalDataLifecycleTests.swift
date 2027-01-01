import Foundation
import SwiftData
import SQLite3
import Testing
@testable import Albus

/// Every test that calls `AccountLocalData.erase` is here. It clears the one
/// cache the whole app shares, and these run one at a time, so none can clear
/// what another is watching.
@MainActor
@Suite("Local data lifecycle", .serialized)
struct LocalDataLifecycleTests {
    @Test("rubric deletion records a durable remote retry")
    func rubricDeletionHasReceipt() async throws {
        let key = "albus.pendingRubricDeletions"
        let name = "albus.rubric.receipt.test.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let context = ModelContext(try ModelContainer(for: AlbusSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let rubric = Rubric(name: "Synthetic deletion fixture")
        let id = rubric.id
        context.insert(rubric)
        try context.save()
        let retry = RubricWriter.delete(rubric, context: context, defaults: defaults,
            deleteRemote: { _ in throw URLError(.notConnectedToInternet) })
        await retry?.value
        #expect((defaults.stringArray(forKey: key) ?? []).contains(id.uuidString))
        #expect(try context.fetchCount(FetchDescriptor<Rubric>()) == 0)
    }

    @Test("confirmed account cleanup includes its quarantined store copies")
    func quarantineCleanup() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("albus-recovery-test-\(UUID())")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let url = dir.appendingPathComponent("fixture.store")
        let config = ModelConfiguration(schema: AlbusSchema.schema, url: url)
        let context = ModelContext(try ModelContainer(for: AlbusSchema.schema, configurations: config))
        let copies = ["", "-wal", "-shm"].map {
            URL(fileURLWithPath: url.path + ".corrupt-2026-09-25T10-00-00Z" + $0)
        }
        for copy in copies { try Data("Synthetic private data".utf8).write(to: copy) }
        let unrelated = dir.appendingPathComponent("unrelated.store.corrupt-2026-09-25T10-00-00Z")
        try Data("Unrelated fixture".utf8).write(to: unrelated)
        let defaults = UserDefaults(suiteName: "albus.recovery.test.\(UUID())")!
        // The app's session clears this cache once, when it is first used.
        _ = Backend.patientSession
        // What the system's cache file can hold: the answer to a request.
        let answer = "Synthetic private data \(UUID().uuidString)"
        let request = URLRequest(url: URL(string: "https://unit.invalid/answer")!)
        URLCache.shared.storeCachedResponse(
            CachedURLResponse(response: HTTPURLResponse(url: request.url!, statusCode: 200,
                                                        httpVersion: "HTTP/1.1", headerFields: nil)!,
                              data: Data(answer.utf8)),
            for: request)
        #expect(try await cachesFolder(comesToHold: answer, true),
                "nothing was stored, so nothing can be shown to go")
        try await AccountLocalData.erase(context: context, preferences: Preferences(defaults: defaults), defaults: defaults)
        #expect(copies.allSatisfy { !fm.fileExists(atPath: $0.path) })
        #expect(fm.fileExists(atPath: unrelated.path))
        #expect(try await cachesFolder(comesToHold: answer, false))
    }

    /// Waits for the app's caches folder to hold `text`, or to stop holding it.
    /// The files are read rather than the cache asked: the system stores and
    /// clears a moment later, and asking can put back what is being cleared.
    private func cachesFolder(comesToHold text: String, _ expected: Bool) async throws -> Bool {
        for _ in 0..<100 {
            if cachesFolderHolds(text) == expected { return true }
            try await Task.sleep(for: .milliseconds(100))
        }
        return false
    }

    private func cachesFolderHolds(_ text: String) -> Bool {
        let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL]
        return (files ?? []).contains { (try? Data(contentsOf: $0))?.range(of: Data(text.utf8)) != nil }
    }

    @Test("offline receipt retries without dropping a concurrently recorded deletion")
    func retryReceipt() async throws {
        let name = "albus.outbox.test.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let context = ModelContext(try ModelContainer(for: AlbusSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let id = UUID()
        PendingRubricDeletions.record(id, defaults: defaults)
        await PendingRubricDeletions.flush(context: context, defaults: defaults) { _ in
            throw URLError(.notConnectedToInternet)
        }
        #expect(PendingRubricDeletions.all(defaults: defaults) == [id])
        let second = UUID()
        await PendingRubricDeletions.flush(context: context, defaults: defaults) { _ in
            PendingRubricDeletions.record(second, defaults: defaults)
        }
        #expect(PendingRubricDeletions.all(defaults: defaults) == [second])
        await PendingRubricDeletions.flush(context: context, defaults: defaults) { _ in }
        #expect(PendingRubricDeletions.all(defaults: defaults).isEmpty)
    }

    @Test("an old completion cannot clear a newer receipt or account generation")
    func receiptGeneration() {
        let name = "albus.outbox.test.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let id = UUID()
        let old = PendingRubricDeletions.record(id, defaults: defaults)
        let newer = PendingRubricDeletions.record(id, defaults: defaults)
        PendingRubricDeletions.acknowledge(old, defaults: defaults)
        #expect(PendingRubricDeletions.contains(newer, defaults: defaults))
        PendingRubricDeletions.clear(defaults: defaults)
        let current = PendingRubricDeletions.record(id, defaults: defaults)
        PendingRubricDeletions.acknowledge(newer, defaults: defaults)
        #expect(PendingRubricDeletions.contains(current, defaults: defaults))
        PendingRubricDeletions.cancel(id, defaults: defaults)
    }

    @Test("queued deletion waits for the preceding remote save")
    func orderedWrites() async {
        let id = UUID()
        var events: [Int] = []
        RubricRemoteWrites.enqueue(id: id) {
            events.append(1)
            await Task.yield()
            events.append(2)
        }
        let final = RubricRemoteWrites.enqueue(id: id) { events.append(3) }
        await final.value
        #expect(events == [1, 2, 3])
    }

    @Test("an in-flight rubric failure cannot notify a cleared account")
    func clearedWriteCompletion() async {
        let defaults = UserDefaults(suiteName: "albus.write-generation.\(UUID())")!
        var continuation: CheckedContinuation<Void, Never>?
        var notified = false
        let task = RubricWriter.sync(Rubric(name: "Synthetic"), defaults: defaults, saveRemote: { _ in
            await withCheckedContinuation { continuation = $0 }
            throw URLError(.notConnectedToInternet)
        }, onFailure: { _ in notified = true })
        while continuation == nil { await Task.yield() }
        PendingRubricDeletions.clear(defaults: defaults)
        continuation?.resume()
        await task.value
        #expect(!notified)
        // Ordinary failures in the current account must still reach its UI.
        let current = RubricWriter.sync(Rubric(name: "Synthetic current"), defaults: defaults,
            saveRemote: { _ in throw URLError(.notConnectedToInternet) }, onFailure: { _ in notified = true })
        await current.value
        #expect(notified)
    }

    @Test("interrupted local deletion is completed before its remote retry")
    func interruptedDeletion() async throws {
        let name = "albus.outbox.test.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let context = ModelContext(try ModelContainer(for: AlbusSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let rubric = Rubric(name: "Synthetic interrupted deletion")
        context.insert(rubric)
        try context.save()
        // Simulate a persisted receipt loaded after restarting the app.
        defaults.set([rubric.id.uuidString], forKey: PendingRubricDeletions.key)
        var attempted = false
        await PendingRubricDeletions.flush(context: context, defaults: defaults) { _ in
            attempted = true
            let remaining = try context.fetchCount(FetchDescriptor<Rubric>())
            #expect(remaining == 0)
        }
        #expect(attempted)
        #expect(PendingRubricDeletions.all(defaults: defaults).isEmpty)
    }

    @Test("quarantine cleanup fails closed for an unexpected directory")
    func quarantineDirectory() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("albus-quarantine-test-\(UUID())")
        let store = dir.appendingPathComponent("fixture.store")
        let unexpected = URL(fileURLWithPath: store.path + ".corrupt-2026-09-25T10-00-00Z")
        try fm.createDirectory(at: unexpected, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let child = unexpected.appendingPathComponent("keep.txt")
        try Data("Synthetic retained fixture".utf8).write(to: child)
        #expect(throws: (any Error).self) { try AccountLocalData.removeQuarantinedStores(at: store) }
        #expect(fm.fileExists(atPath: child.path))
    }


    @Test("memory fallback cleanup includes original files left by an interrupted quarantine")
    func fallbackOriginalFiles() async throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("albus-fallback-test-\(UUID())")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: directory) }
        let url = directory.appendingPathComponent("fixture.store")
        let originals = ["", "-wal", "-shm"].map { URL(fileURLWithPath: url.path + $0) }
        for file in originals { try Data("Synthetic retained store".utf8).write(to: file) }
        // These are the paths a failed rename leaves behind.
        let previous = AccountLocalData.recoveryStoreURL
        AccountLocalData.recoveryStoreURL = url
        defer { AccountLocalData.recoveryStoreURL = previous }
        let context = ModelContext(try ModelContainer(for: AlbusSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let name = "albus.fallback.cleanup.test.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        try await AccountLocalData.erase(context: context, preferences: Preferences(defaults: defaults), defaults: defaults)
        #expect(originals.allSatisfy { !fm.fileExists(atPath: $0.path) })
    }

    @Test("local cleanup removes saved and unsaved work and restarts onboarding")
    func localCleanup() async throws {
        let container = try ModelContainer(for: AlbusSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        SeedData.populate(context)
        let rubric = Rubric(name: "Private rubric", body: "Student instructions")
        context.insert(rubric)
        context.insert(RubricItem(name: "Evidence", ordinal: 0, rubric: rubric))
        context.insert(Grading(model: "test", inputChars: 100, feedback: "Student feedback"))
        context.insert(CompletionRecord(subjectCode: nil, taskType: "essay", estimatedMinutes: 30, actualMinutes: 25))
        try context.save()
        context.insert(Rubric(name: "Unsaved private rubric"))
        let name = "albus.cleanup.test.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let preferences = Preferences(defaults: defaults)
        preferences.name = "A student"
        preferences.markOnboarded()
        #expect(try context.fetchCount(FetchDescriptor<Assignment>()) > 0)
        try await AccountLocalData.erase(context: context, preferences: preferences, defaults: defaults)
        #expect(try context.fetchCount(FetchDescriptor<Assignment>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Course>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Subtask>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<PlanSessionRecord>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<CompletionRecord>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Rubric>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RubricItem>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Grading>()) == 0)
        #expect(!preferences.hasOnboarded && preferences.name.isEmpty)
    }

    /// The link that matters is a task's rubric: the system refuses to clear
    /// tasks in bulk while one has a rubric, and that refusal left a student who
    /// had deleted their account unable to finish clearing the phone.
    @Test("cleanup removes work whose tasks, rubrics and marks are linked to each other")
    func linkedCleanup() async throws {
        let store = try LinkedStore()
        defer { store.remove() }
        let context = store.container.mainContext
        #expect(try store.rows() == ["Course": 2, "Assignment": 3, "Subtask": 6, "PlanSessionRecord": 6,
                                     "CompletionRecord": 1, "Rubric": 2, "RubricItem": 4, "Grading": 3])

        try await AccountLocalData.erase(context: context, preferences: Preferences(defaults: store.defaults),
                                   defaults: store.defaults)

        let left = try store.rows().filter { $0.value > 0 }
        #expect(left.isEmpty, "still on the phone")
        // The screens read this context, which must not go on showing any of it.
        #expect(try context.fetch(FetchDescriptor<Assignment>()).isEmpty)
        #expect(!context.hasChanges)
    }

    /// Someone switching accounts can go back after a failure, to tasks that must
    /// be as they were. The database itself refuses here, while it is deleting:
    /// whatever order it goes in, two of these three are not the first to go.
    @Test("cleanup the database refuses removes nothing, and trying again finishes it",
          arguments: ["ZCOURSE", "ZSUBTASK", "ZGRADING"])
    func failedCleanup(table: String) async throws {
        let store = try LinkedStore()
        defer { store.remove() }
        let context = store.container.mainContext
        let preferences = Preferences(defaults: store.defaults)
        preferences.markOnboarded()
        let before = try store.rows()

        // A sum too large to work out: an error from the database, as a full or
        // broken disk gives. RAISE would pass for an edit made elsewhere.
        try store.run("""
            CREATE TRIGGER refuse BEFORE DELETE ON \(table)
            BEGIN SELECT abs(-9223372036854775807 - 1); END
            """)
        await #expect(throws: (any Error).self) {
            try await AccountLocalData.erase(context: context, preferences: preferences, defaults: store.defaults)
        }

        // Saved as the app would save later, whatever it was doing.
        try context.save()
        #expect(try store.rows() == before)
        let tasks = try ModelContext(store.container).fetch(FetchDescriptor<Assignment>())
        #expect(tasks.count == 3)
        #expect(tasks.allSatisfy { $0.rubric?.items.count == 2 && $0.course != nil && $0.gradings.count == 1 })
        #expect(tasks.allSatisfy { $0.subtasks.count == 2 && $0.subtasks.allSatisfy { $0.sessions.count == 1 } })
        #expect(preferences.hasOnboarded)

        try store.run("DROP TRIGGER refuse")
        try await AccountLocalData.erase(context: context, preferences: preferences, defaults: store.defaults)
        #expect(try store.rows().allSatisfy { $0.value == 0 })
        #expect(!preferences.hasOnboarded)
    }

    /// A store on disk, as on a phone, where everything that can be linked is:
    /// two tasks share a rubric with criteria, and one has a rubric of its own.
    @MainActor
    private struct LinkedStore {
        let folder: URL
        let container: ModelContainer
        let defaults: UserDefaults
        private let name = "albus.linked.cleanup.test.\(UUID())"

        init() throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("albus-linked-test-\(UUID())")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defaults = UserDefaults(suiteName: name)!
            let url = folder.appendingPathComponent("fixture.store")
            func open() throws -> ModelContainer {
                try ModelContainer(for: AlbusSchema.schema,
                                   configurations: ModelConfiguration(schema: AlbusSchema.schema, url: url))
            }
            let filling = ModelContext(try open())
            Self.fill(filling)
            try filling.save()
            // Opened again: what is erased was read back from the disk.
            container = try open()
        }

        private static func fill(_ context: ModelContext) {
            let courses = ["History", "Biology"].map { Course(displayName: $0) }
            let rubrics = ["Essay", "Lab report"].map { Rubric(name: $0, body: "Synthetic") }
            for course in courses { context.insert(course) }
            for rubric in rubrics {
                context.insert(rubric)
                for i in 0..<2 { context.insert(RubricItem(name: "Criterion \(i)", ordinal: i, rubric: rubric)) }
            }
            for i in 0..<3 {
                let task = Assignment(title: "Synthetic \(i)", deadline: .now, estimatedMinutes: 60,
                                      course: courses[i % 2], rubric: rubrics[i / 2])
                context.insert(task)
                context.insert(Grading(model: "test", inputChars: 100, feedback: "Synthetic", assignment: task))
                for ordinal in 0..<2 {
                    let step = Subtask(title: "Step \(ordinal)", ordinal: ordinal, estimatedMinutes: 30,
                                       assignment: task)
                    context.insert(step)
                    context.insert(PlanSessionRecord(startsAt: .now, endsAt: .now + 1_800, subtask: step))
                }
            }
            context.insert(CompletionRecord(subjectCode: nil, taskType: "essay",
                                            estimatedMinutes: 30, actualMinutes: 25))
        }

        /// Runs a statement on the database file itself, beside the app's own use of it.
        func run(_ statement: String) throws {
            var database: OpaquePointer?
            defer { sqlite3_close(database) }
            try #require(sqlite3_open(folder.appendingPathComponent("fixture.store").path, &database) == SQLITE_OK)
            sqlite3_busy_timeout(database, 2_000)
            try #require(sqlite3_exec(database, statement, nil, nil, nil) == SQLITE_OK)
        }

        /// How many of each are on the disk, asked by a context of its own.
        func rows() throws -> [String: Int] {
            let reading = ModelContext(container)
            func count<Model: PersistentModel>(_ model: Model.Type) throws -> Int {
                try reading.fetchCount(FetchDescriptor<Model>())
            }
            var rows: [String: Int] = [:]
            for model in AlbusSchema.models { rows["\(model)"] = try count(model) }
            return rows
        }

        func remove() {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
    }
}
