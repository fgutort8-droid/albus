import Foundation
import SwiftData
import Testing
@testable import Albus

/// Onboarding saves the first task before it builds the plan, and is marked
/// finished only at "Show me". Left in between (closed, or the phone died), it
/// started again from the first screen until 6 December 2026: the student typed
/// everything again, and the same first task was saved twice with a second AI
/// plan spent on it.
@MainActor
@Suite("Onboarding goes on after the first task", .serialized)
struct OnboardingResumeTests {

    private func store() throws -> ModelContext {
        ModelContext(try ModelContainer(
            for: AlbusSchema.schema,
            configurations: ModelConfiguration(schema: AlbusSchema.schema, isStoredInMemoryOnly: true)))
    }

    /// The first task, saved the way onboarding's `begin()` saves it. AI off,
    /// so nothing is sent anywhere.
    private func saveFirstTask(in context: ModelContext) async {
        await PlanCoordinator().addAssignment(
            NewAssignment(title: "History term paper", taskType: "essay",
                          deadline: .now.addingTimeInterval(3 * 86_400), estimatedMinutes: 120),
            context: context, useAI: false)
    }

    private func taskCount(_ context: ModelContext) throws -> Int {
        try context.fetchCount(FetchDescriptor<Assignment>())
    }

    @Test("with no task saved, onboarding starts at the first screen")
    func freshStart() throws {
        let context = try store()
        #expect(OnboardingFlow.resumeStep(.profile, in: context) == .profile)
    }

    @Test("reopened after the first task was saved, it goes on from Meet Albus with one task")
    func resumesAfterTheFirstTask() async throws {
        let context = try store()
        await saveFirstTask(in: context)
        #expect(try taskCount(context) == 1)

        // The app is closed and opened again: onboarding starts at `.profile`.
        #expect(OnboardingFlow.resumeStep(.profile, in: context) == .meetAlbus)
        // Meet Albus saves nothing, so the phone still holds the one task.
        #expect(try taskCount(context) == 1)
    }

    @Test("a run in progress is never moved, even once its task is saved")
    func runInProgressStays() async throws {
        let context = try store()
        await saveFirstTask(in: context)
        for step: OnboardingFlow.Step in [.freeTime, .deadline, .aiPermission, .building, .meetAlbus] {
            #expect(OnboardingFlow.resumeStep(step, in: context) == step)
        }
    }

    /// The screen must choose through `resumeStep`. Crude, but it is what
    /// fails if the switch goes back to the bare `step`.
    @Test("the onboarding screen opens where resumeStep says")
    func screenUsesResumeStep() throws {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Albus/Screens/OnboardingFlow.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        #expect(source.contains("switch Self.resumeStep(step, in: context) {"))
        #expect(!source.contains("switch step {"))
    }
}
