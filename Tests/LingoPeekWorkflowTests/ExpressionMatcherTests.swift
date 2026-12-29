import Foundation
import Testing
@testable import LingobarCore
@testable import LingoPeekApp

struct ExpressionMatcherTests {
    private let update = "The update we were counting on to fix the issue ended up making it worse."

    private func prompt(_ phrase: String, _ source: String, note: String = "本句中的用法") -> ReviewPrompt {
        let material = ReviewMaterial(
            source: .init(kind: .collection, id: UUID()),
            expression: phrase, originalSentence: source, meaning: note
        )
        return ReviewPrompt(material: material, context: nil)
    }

    @Test
    func previouslyLostPhrasesReturnToSentencePractice() {
        let cases: [(String, String, [String])] = [
            ("count on", update, ["counting on"]),
            ("end up", update, ["ended up"]),
            ("make … worse", update, ["making", "worse"]),
            ("count on … to …", "We counted on the update to fix it.", ["counted on", "to"]),
            ("ended up", "We might end up paying more.", ["end up"]),
            ("get around to", "I never got around to replying.", ["got around to"]),
            ("get around to", "I haven't gotten around to it.", ["gotten around to"]),
            ("put off", "Can we put it off until Friday?", ["put", "off"]),
            ("pick up", "I'll pick them up after work.", ["pick", "up"]),
            ("figure out", "We figured it out later.", ["figured", "out"]),
            ("for what it's worth", "For what it’s worth, you were right.", ["For what it’s worth"]),
            ("It wasn't until … that …", "It wasn’t until I got home that I noticed it.", ["It wasn’t until", "that"]),
            ("not only ... but also ...", "Not only easy to learn but also fun to use.", ["Not only", "but also"])
        ]
        for (key, source, expected) in cases {
            let card = prompt(key, source)
            #expect(card.kind == .inContext, "\(key)")
            #expect(String(card.cue.characters) == source)
            #expect(card.passage.matches.map { String(source[$0]) } == expected)
        }
    }

    @Test
    func splitParticleAndSentenceFrameKeepTheLearnersOwnWords() {
        let sentence = "I picked them up and then picked up Sam."
        let groups = ExpressionMatcher.occurrences(in: sentence, expression: "pick up")
        #expect(groups.map { ranges in ranges.map { String(sentence[$0]) } } == [["picked", "up"], ["picked up"]])
        let card = prompt("pick up", sentence, note: "")
        #expect(card.kind == .fillGap)
        #expect(String(card.cue.characters) == "I ____ them ____ and then ____ Sam.")
        #expect(card.spellingHint == "提示 · 2 个词，首字母是 p、u")
        let frame = prompt("make … worse", "Did it make the issue worse?", note: "")
        #expect(String(frame.cue.characters) == "Did it ____ the issue ____?")
        #expect(frame.spellingHint == "提示 · 2 个词，首字母是 m、w")
    }

    @Test
    func separateMeaningsAndWordBoundariesStayIntact() {
        for (key, source) in [
            ("count on", "I was recounting one story."),
            ("count on", "A discount on travel."),
            ("count on", "Do not count it on the list."),
            ("end up", "The bookend up there."),
            ("pick up", "The pick-up point is here."),
            ("pick up", "I picked them up-front."),
            ("pick up", "The first pick. Up next is Sam."),
            ("pick up", "We pick a seat up front."),
            ("get around to", "She got around town."),
            ("get around to", "I got around. To be clear, that was hard."),
            ("make … worse", "Did we make worse?"),
            ("make … worse", "Make it happen. Worse things have happened."),
            ("make … worse", "Make the choice\nWorse still, wait."),
            ("It wasn't until … that …", "It wasn't until I got back that."),
            ("", "Anything."),
            ("art", "Part of the art-house genre."),
            ("won", "She won’t be there.")
        ] {
            #expect(ExpressionMatcher.ranges(in: source, expression: key).isEmpty, "\(key) in \(source)")
        }
        #expect(prompt("put off", "I put it off. 这事推迟了。").kind == .meaning)
    }

    @Test
    func onlyKnownPhrasesShareAFamily() {
        for (spelling, base) in [
            ("put it off", "put off"), ("PICKED THEM UP", "pick up"),
            ("finished work", "finished work"), ("counting\ton", "count on"),
            ("counting", "counting"), ("looks    forward to", "look forward to"),
            ("meeting room", "meeting room"), ("brought it up", "bring up"),
            ("count it on", "count it on"), ("C++", "C++")
        ] {
            #expect(ExpressionMatcher.canonicalExpression(spelling) == base)
        }
        #expect(ExpressionMatcher.isPattern("It wasn't until … that …"))
        #expect(ExpressionMatcher.isPattern("make ... worse"))
        #expect(ExpressionMatcher.canonicalExpression("making...worse") == "make … worse")
        #expect(ExpressionMatcher.canonicalExpression("counting on ... to ...") == "count on … to …")
        #expect(!ExpressionMatcher.isPattern("…"))
        #expect(!ExpressionMatcher.isPattern("Wait..."))
        #expect(!ExpressionMatcher.isPattern("Wait... ..."))
    }

    @Test
    func longExcerptKeepsBothAnchorsAndTheOriginal() {
        let middle = String(repeating: "really ", count: 19)
        let source = String(repeating: "Later, ", count: 34) +
            "it wasn't until I " + middle + "tried that I understood why."
        let card = prompt("It wasn't until … that …", source)
        #expect(card.kind == .inContext)
        #expect(card.isExcerpt)
        #expect(card.passage.matches.count == 2)
        #expect(card.sentence == source)
        #expect(String(card.cue.characters).contains("that I understood"))
    }
}
