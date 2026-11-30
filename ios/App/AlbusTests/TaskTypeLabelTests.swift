import Foundation
import Testing
@testable import Albus

/// A task's kind of work is stored as a wire value (`problem_set`) and must be
/// shown as a name ("Problem set"). Cards showed the stored value until
/// 30 November 2026: "MATHS • PROBLEM_SET", "BIOLOGY • LAB_REPORT".
@MainActor
struct TaskTypeLabelTests {

    private func assignment(_ type: String) -> Assignment {
        Assignment(title: "Task", taskType: type, deadline: .now.addingTimeInterval(86_400),
                   estimatedMinutes: 60)
    }

    @Test("every kind of work reads as the name the picker shows")
    func everyKindReadsAsItsName() {
        for type in TaskType.allCases {
            #expect(assignment(type.rawValue).typeTitle == type.title)
            #expect(!assignment(type.rawValue).typeTitle.contains("_"))
        }
        #expect(assignment("problem_set").typeTitle == "Problem set")
        #expect(assignment("lab_report").typeTitle == "Lab report")
        #expect(assignment("revision").typeTitle == "Exam or test")
    }

    @Test("a kind this build does not know reads as Other, never as its stored value")
    func unknownKindReadsAsOther() {
        // The IB types a task saved before September 2026 can still hold.
        #expect(assignment("internal_assessment").typeTitle == "Other")
        #expect(assignment("").typeTitle == "Other")
    }

    /// The three screens that put a kind of work on a card pass the name, not the
    /// stored value. Reading the source is crude, but it is what stops the next
    /// card from going back to `assignment.taskType`.
    @Test("no card passes the stored task type to the label")
    func cardsPassTheName() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Albus")
        for file in ["Screens/HomeScreen.swift", "Screens/TaskDetailScreen.swift",
                     "Components/ScheduleViews.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
            for (number, line) in source.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            where line.contains("CourseTag(") || line.contains("kind: assignment.") || line.contains("?? assignment.") {
                #expect(!line.contains("assignment.taskType"),
                        "\(file):\(number + 1) shows the stored task type")
            }
        }
    }
}
