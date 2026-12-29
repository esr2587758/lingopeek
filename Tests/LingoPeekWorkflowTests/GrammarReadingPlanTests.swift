import Foundation
import LingobarCore
import Testing

struct GrammarReadingPlanTests {
    @Test
    func restoresVerbatimAndHighlightsOnlyTheNewLayer() throws {
        for fixture in GrammarResult.grammarUITestFixtures + [.mockupFixture, .updateReadingFixture] {
            let plan = try #require(GrammarReadingPlan(fixture))
            #expect(plan.layers.count == fixture.trunk.dropped.count)
            for step in 1...plan.layers.count {
                let parts = plan.parts(through: step)
                #expect(parts.filter(\.isNew).map(\.text) == [plan.layers[step - 1].text])
                #expect(!plan.layers[step - 1].explanation.isEmpty)
            }
            #expect(plan.parts(through: plan.layers.count).map(\.text).joined() == fixture.sourceSentence)
        }
    }

    @Test
    func handlesDifferentTeachingOrderAndPreservesOriginalPunctuation() throws {
        var fixture = GrammarResult.mockupFixture
        fixture.trunk.dropped.reverse()
        fixture.sourceSentence = fixture.sourceSentence.replacingOccurrences(of: "published last", with: "published\nlast")
        let plan = try #require(GrammarReadingPlan(fixture))
        #expect(plan.parts(through: 1).map(\.text).joined() == "The findings … call into question … assumptions that memory is consolidated while we sleep.")
        #expect(plan.parts(through: 3).map(\.text).joined() == fixture.sourceSentence)
        #expect(plan.parts(through: 3).first(where: \.isNew)?.text == "published\nlast year")
    }

    @Test
    func relativeClauseLinksBackToTheUpdate() throws {
        let plan = try #require(GrammarReadingPlan(.updateReadingFixture))
        #expect(plan.layers.count == 1)
        #expect(plan.layers.first?.explanation.contains("counting on the update") == true)
        #expect(plan.parts(through: 0).map(\.text).joined() == "The update … ended up making it worse.")
    }

    @Test
    func neverStripsANegationOrConditionFromTheMainClaim() {
        var fixture = GrammarResult.updateReadingFixture
        fixture.trunk.core = [.init(w: "We", role: .subject), .init(w: "agreed", role: .predicate)]
        fixture.sourceSentence = "We never agreed."
        fixture.trunk.dropped = ["never"]
        #expect(GrammarReadingPlan(fixture) == nil)
        fixture.sourceSentence = "We agreed only if the price stayed the same."
        fixture.trunk.dropped = ["only if the price stayed the same"]
        #expect(GrammarReadingPlan(fixture) == nil)
    }

    @Test
    func ambiguousOrIncompleteAlignmentDoesNotMakeUpASentence() {
        var fixture = GrammarResult.updateReadingFixture
        fixture.trunk.dropped = []
        #expect(GrammarReadingPlan(fixture) == nil)
        fixture.trunk.dropped = ["we were counting", "counting on to fix the issue"]
        #expect(GrammarReadingPlan(fixture) == nil)
        fixture.trunk.dropped = ["the"]
        #expect(GrammarReadingPlan(fixture) == nil)
        fixture.trunk.dropped = ["we were counting on to fix"]
        #expect(GrammarReadingPlan(fixture) == nil)
        fixture = .mockupFixture
        fixture.trunk.core = []
        #expect(GrammarReadingPlan(fixture) == nil)
    }
}
