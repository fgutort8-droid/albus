import SwiftData
import Testing
@testable import Albus

/// A rubric's total is asked for once, when the rubric is written, and the
/// Grader stops asking for the scale before every marking. Asked for by the
/// owner on 6 Dec 2026 after marking his own essay: the Grader asked for the
/// total again straight after he had pasted a rubric that said it.
@MainActor
@Suite("A rubric's total is asked for once")
struct RubricTotalTests {

    private func draft(name: String = "Essay rubric", body: String = "Marked holistically.",
                       total: String = "", items: [RubricDraft.Row] = []) -> RubricDraft {
        RubricDraft(id: .init(), name: name, body: body, marksText: total,
                    items: items, isExisting: false)
    }

    @Test("a rubric without a total cannot be saved")
    func totalIsRequired() {
        #expect(!draft().isSavable)
        #expect(draft(total: "32").isSavable)
    }

    @Test("only a total the server takes counts", arguments: ["0", "-4", "1001", "12.5", "thirty"])
    func outOfRangeIsNoTotal(typed: String) {
        let d = draft(total: typed)
        #expect(d.totalMarks == nil)
        #expect(!d.isSavable)
        #expect(d.totalHint == "A whole number from 1 to 1000.")
    }

    @Test("the edges of the range are fine")
    func rangeEdges() {
        #expect(draft(total: "1").totalMarks == 1)
        #expect(draft(total: " 1000 ").totalMarks == 1000)
    }

    @Test("a name and something to mark against are still required")
    func stillNeedsContent() {
        #expect(!draft(name: " ", total: "20").isSavable)
        #expect(!draft(body: "", total: "20").isSavable)
        #expect(draft(body: "", total: "20", items: [.init(name: "Argument")]).isSavable)
    }

    @Test("criteria marks fill in an empty total")
    func fillsAnEmptyTotal() {
        var d = draft()
        d.criteriaMarksChanged(from: 0, to: 5)
        #expect(d.marksText == "5")
    }

    @Test("the total follows the criteria while it still matches them")
    func followsWhileMatching() {
        var d = draft(total: "10")
        d.criteriaMarksChanged(from: 10, to: 15)
        #expect(d.marksText == "15")
    }

    @Test("a total typed by hand is left alone")
    func keepsATypedTotal() {
        var d = draft(total: "100")
        d.criteriaMarksChanged(from: 10, to: 15)
        #expect(d.marksText == "100")
    }

    @Test("a total that differs from the criteria says which one marks use")
    func saysWhichTotalWins() {
        let items: [RubricDraft.Row] = [.init(name: "Argument", marksText: "5"),
                                        .init(name: "Style", marksText: "5")]
        #expect(draft(total: "100", items: items).totalHint
                == "Your criteria add up to 10, so marks come back out of 10.")
        #expect(draft(total: "10", items: items).totalHint
                == "What the whole rubric is out of. Marks come back on this scale.")
    }

    @Test("a rubric saved before totals were required opens with its criteria's sum")
    func oldRubricOpensWithASum() throws {
        let context = ModelContext(try ModelContainer(
            for: AlbusSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        let rubric = Rubric(name: "Old rubric")
        context.insert(rubric)
        context.insert(RubricItem(name: "Argument", marks: 6, ordinal: 0, rubric: rubric))
        context.insert(RubricItem(name: "Style", marks: 4, ordinal: 1, rubric: rubric))
        try context.save()
        #expect(RubricDraft(rubric).marksText == "10")
        #expect(RubricDraft(Rubric(name: "Pasted", body: "Holistic.", totalMarks: 30)).marksText == "30")
        #expect(RubricDraft(Rubric(name: "Pasted", body: "Holistic.")).marksText == "")
    }

    @Test("with a total, the Grader goes straight from the rubric to marking")
    func noScaleQuestionWithATotal() {
        #expect(!GraderScreen.asksForScale(isBlind: false, rubricTotal: 32))
    }

    @Test("with no rubric, or one with no total, the scale is still asked")
    func scaleQuestionOtherwise() {
        #expect(GraderScreen.asksForScale(isBlind: true, rubricTotal: nil))
        #expect(GraderScreen.asksForScale(isBlind: false, rubricTotal: nil))
        // Blind is never given marks, so a total has nothing to say there.
        #expect(GraderScreen.asksForScale(isBlind: true, rubricTotal: 32))
    }
}
