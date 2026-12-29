import SwiftData
import Testing
@testable import Albus

/// A rubric's total is asked for once, when the rubric is written, and the
/// Grader never asks for the scale. Asked for by the owner on 6 Dec 2026 after
/// marking his own essay: the Grader asked for the total again straight after
/// he had pasted a rubric that said it. Later that day he had the scale
/// question taken out altogether.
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

    @Test("a rubric that only lacks its total says what the total is for")
    func saysWhyItCannotBeSaved() {
        #expect(draft().totalHint == "What the whole rubric is out of. Marks come back on this scale.")
        #expect(draft(name: "", body: "").totalHint == nil, "nothing is asked of an empty form")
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
        #expect(draft(total: "10", items: items).totalHint == nil, "nothing to say when they agree")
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
    func marksWithATotal() {
        #expect(!GraderScreen.needsTotal(isBlind: false, markingTotal: 32))
    }

    @Test("blind marking never waits for a total: it is given no marks")
    func blindNeverNeedsATotal() {
        #expect(!GraderScreen.needsTotal(isBlind: true, markingTotal: nil))
        #expect(!GraderScreen.needsTotal(isBlind: true, markingTotal: 32))
    }

    @Test("a rubric saved before totals were required is sent to its editor")
    func oldRubricNeedsItsTotal() {
        let total = GraderScreen.markingTotal(rubricTotal: nil, criterionMarks: [nil, nil], narrowed: false)
        #expect(total == nil)
        #expect(GraderScreen.needsTotal(isBlind: false, markingTotal: total))
    }

    @Test("a pasted rubric is marked out of its total")
    func pastedRubricUsesItsTotal() {
        #expect(GraderScreen.markingTotal(rubricTotal: 30, criterionMarks: [], narrowed: false) == 30)
        #expect(GraderScreen.markingTotal(rubricTotal: 30, criterionMarks: [nil, nil], narrowed: false) == 30)
    }

    @Test("criteria with marks set the scale, as the server's sum does")
    func criteriaMarksWin() {
        #expect(GraderScreen.markingTotal(rubricTotal: 100, criterionMarks: [5, 5, nil], narrowed: false) == 10)
        #expect(GraderScreen.markingTotal(rubricTotal: nil, criterionMarks: [8, 8], narrowed: true) == 16)
    }

    /// Greptile on PR #77: ticking only criteria that carry no marks left the
    /// scale unknown to the server, which drops the whole sheet's total for a
    /// narrowed marking. With no scale question to fall back on, criteria can
    /// be ticked only when every one of them carries marks.
    @Test("criteria can be ticked only when every one carries marks")
    func narrowingNeedsMarksOnEveryCriterion() {
        #expect(GraderScreen.canNarrow(criterionMarks: [4, 4, 8]))
        #expect(!GraderScreen.canNarrow(criterionMarks: [4, nil, 8]))
        #expect(!GraderScreen.canNarrow(criterionMarks: [nil, nil]))
        #expect(!GraderScreen.canNarrow(criterionMarks: [4, 0]))
        #expect(!GraderScreen.canNarrow(criterionMarks: [4, 5000]))
        // One criterion is the whole rubric: nothing to tick.
        #expect(!GraderScreen.canNarrow(criterionMarks: [10]))
    }

    @Test("any criteria a student can tick still leave a scale")
    func narrowedMarkingAlwaysHasAScale() {
        let marks: [Int?] = [4, 6, 10]
        #expect(GraderScreen.canNarrow(criterionMarks: marks))
        for ticked in [[0], [1, 2], [0, 2]] {
            let total = GraderScreen.markingTotal(rubricTotal: 20,
                                                  criterionMarks: ticked.map { marks[$0] }, narrowed: true)
            #expect(total == ticked.map { marks[$0]! }.reduce(0, +))
        }
        // Without marks on the ticked ones there would be none.
        #expect(GraderScreen.markingTotal(rubricTotal: 30, criterionMarks: [nil, nil], narrowed: true) == nil)
    }

    /// Greptile on PR #78: the guard that drops a ticked selection once the
    /// list is hidden was not exercised. This is what the request sends.
    @Test("a selection made before a criterion lost its marks is not sent")
    func hiddenSelectionIsNotSent() {
        let leftOut: Set<Int> = [1]
        // Every criterion carries marks: the student's choice goes through.
        #expect(GraderScreen.criteriaToMark(criterionMarks: [4, 6, 10], leftOut: leftOut) == [0, 2])
        // The same choice after the editor cleared one criterion's marks: the
        // list is no longer shown, so the whole rubric is marked.
        #expect(GraderScreen.criteriaToMark(criterionMarks: [4, nil, 10], leftOut: leftOut) == nil)
        #expect(GraderScreen.criteriaToMark(criterionMarks: [4, 6, 0], leftOut: leftOut) == nil)
        // One criterion has nothing to tick; no rubric at all sends nothing.
        #expect(GraderScreen.criteriaToMark(criterionMarks: [10], leftOut: [0]) == nil)
        #expect(GraderScreen.criteriaToMark(criterionMarks: [], leftOut: leftOut) == nil)
        // Nothing left out marks everything.
        #expect(GraderScreen.criteriaToMark(criterionMarks: [4, 6, 10], leftOut: []) == nil)
    }

    /// The Grader's list showed each rubric's raw `source`, "custom", under its
    /// name. It shows what the rubric holds and what it is marked out of.
    @Test("a listed rubric says what it holds and what it is out of")
    func rubricSummary() throws {
        let context = ModelContext(try ModelContainer(
            for: AlbusSchema.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)))
        #expect(Rubric(name: "Essay", body: "Holistic.", totalMarks: 30).summary == "Pasted · 30 marks")
        #expect(Rubric(name: "Essay", body: "Holistic.", totalMarks: 1).summary == "Pasted · 1 mark")
        #expect(Rubric(name: "Old", body: "Holistic.").summary == "Pasted rubric")

        let split = Rubric(name: "Lab", totalMarks: 100)
        context.insert(split)
        context.insert(RubricItem(name: "Method", marks: 6, ordinal: 0, rubric: split))
        context.insert(RubricItem(name: "Analysis", marks: 4, ordinal: 1, rubric: split))
        let one = Rubric(name: "Reflection", totalMarks: 12)
        context.insert(one)
        context.insert(RubricItem(name: "Insight", ordinal: 0, rubric: one))
        try context.save()
        // Criteria with marks set the scale, as marking does.
        #expect(split.summary == "2 criteria · 10 marks")
        #expect(one.summary == "1 criterion · 12 marks")
        #expect(!split.summary.contains("custom"))
    }

    @Test("a total the server would not hold says nothing")
    func outOfRangeTotalIsIgnored() {
        #expect(GraderScreen.markingTotal(rubricTotal: 0, criterionMarks: [], narrowed: false) == nil)
        #expect(GraderScreen.markingTotal(rubricTotal: 5000, criterionMarks: [], narrowed: false) == nil)
    }

    /// Greptile on PR #77: the running sum of criteria marks trapped on
    /// overflow when two huge numbers were pasted into marks boxes.
    @Test("huge numbers in marks boxes neither crash the sum nor save")
    func hugeCriterionMarks() {
        let huge = String(Int.max)
        var d = draft(total: "20", items: [.init(name: "Argument", marksText: huge),
                                           .init(name: "Style", marksText: huge)])
        #expect(d.criteriaMarks == 0)
        #expect(!d.criteriaMarksAreValid)
        #expect(!d.isSavable)
        d.items[0].marksText = "1001"
        #expect(!d.isSavable)
        d.items[0].marksText = "10"
        d.items[1].marksText = ""
        #expect(d.isSavable)
        #expect(d.criteriaMarks == 10)
    }
}
