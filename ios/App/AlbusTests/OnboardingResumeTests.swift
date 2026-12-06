import Foundation
import Testing
@testable import Albus

/// Onboarding saves the first task before it builds the plan, and is marked
/// finished only at "Show me". Left in between (closed, or the phone died), it
/// started again from the first screen until 6 December 2026: the student typed
/// everything again, and the same first task was saved twice with a second AI
/// plan spent on it.
struct OnboardingResumeTests {

    @Test("with no task saved, onboarding starts at the first screen")
    func freshStart() {
        #expect(OnboardingFlow.resumeStep(.profile, hasSavedTask: false) == .profile)
    }

    @Test("with the first task already saved, onboarding goes on from Meet Albus")
    func resumesAfterTheFirstTask() {
        #expect(OnboardingFlow.resumeStep(.profile, hasSavedTask: true) == .meetAlbus)
    }

    @Test("a run in progress is never moved, even once its task is saved")
    func runInProgressStays() {
        for step: OnboardingFlow.Step in [.freeTime, .deadline, .aiPermission, .building, .meetAlbus] {
            #expect(OnboardingFlow.resumeStep(step, hasSavedTask: true) == step)
            #expect(OnboardingFlow.resumeStep(step, hasSavedTask: false) == step)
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
        #expect(source.contains("switch Self.resumeStep(step, hasSavedTask: !savedTasks.isEmpty)"))
        #expect(!source.contains("switch step {"))
    }
}
