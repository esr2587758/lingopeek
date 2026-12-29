import LingobarCore
import SwiftUI

/// Keep reading highlights and practice blanks on the same word boundaries.
struct HighlightedExpression {
    let sentence: String
    let matches: [Range<String.Index>]
    let firstOccurrence: [Range<String.Index>]

    init(_ sentence: String, expression: String) {
        self.sentence = sentence
        let groups = ExpressionMatcher.occurrences(in: sentence, expression: expression)
        firstOccurrence = groups.first ?? []
        matches = groups.flatMap { $0 }
    }

    var attributed: AttributedString {
        var text = AttributedString(sentence)
        for range in matches {
            guard let attributedRange = Range(range, in: text) else { continue }
            text[attributedRange].foregroundColor = HubColor.accentText
            text[attributedRange].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }

    var withBlanks: String {
        var result = sentence
        for range in matches.reversed() {
            result.replaceSubrange(range, with: "____")
        }
        return result
    }
}
