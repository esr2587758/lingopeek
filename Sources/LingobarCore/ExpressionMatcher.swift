import Foundation

/// Return ranges in the original string. A split verb or sentence frame is a
/// single occurrence, but the learner's inserted words are never part of a blank.
public enum ExpressionMatcher {
    public static func ranges(in sentence: String, expression: String) -> [Range<String.Index>] {
        occurrences(in: sentence, expression: expression).flatMap { $0 }
    }

    public static func occurrences(in sentence: String, expression: String) -> [[Range<String.Index>]] {
        guard !sentence.isEmpty, !expression.isEmpty else { return [] }
        let body: String
        if let frame = Frame(expression) {
            body = frame.pattern
        } else if let family = families[phraseKey(expression)] {
            body = family.pattern
        } else {
            body = literal(expression)
        }

        // ICU's built-in word class keeps Unicode letters and combining marks
        // together without re-expanding several property sets for every lookup.
        let start = #"(?<!\w)(?<!\w['’-])"#
        let end = #"(?!\w)(?!['’-]\w)"#
        guard !body.isEmpty, let regex = try? NSRegularExpression(
            pattern: start + body + end, options: .caseInsensitive
        ) else { return [] }

        return regex.matches(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)).compactMap { hit in
            // Both split forms use (first anchor) (intervening text) (last anchor).
            if hit.numberOfRanges == 4, hit.range(at: 2).location != NSNotFound,
               let first = Range(hit.range(at: 1), in: sentence),
               let last = Range(hit.range(at: 3), in: sentence) {
                return [first, last]
            }
            guard let range = Range(hit.range, in: sentence) else { return nil }
            return [range]
        }
    }

    /// Only group known expressions. Never stem standalone words or arbitrary
    /// user text, e.g. "meeting room" and "meet room" are different entries.
    public static func canonicalExpression(_ expression: String) -> String {
        families[phraseKey(expression)]?.base ?? Frame(expression)?.canonical ?? expression
    }

    public static func isPattern(_ expression: String) -> Bool {
        Frame(expression) != nil
    }

    private static func phraseKey(_ expression: String) -> String {
        if expression.utf8.count > 100 { return "" }
        let folded = expression.lowercased()
        if folded.utf8.allSatisfy({ (32...126).contains($0) }),
           !folded.hasPrefix(" "), !folded.hasSuffix(" "), !folded.contains("  ") {
            return folded
        }
        return folded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func literal(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).map { word in
            NSRegularExpression.escapedPattern(for: String(word))
                .replacingOccurrences(of: "’", with: "'")
                .replacingOccurrences(of: "'", with: "['’]", options: .literal)
        }.joined(separator: #"\s+"#)
    }

    private struct Family {
        let base: String
        let separable: Bool
        let pattern: String
    }

    // Build the lookup once. An object may intervene only for a separable
    // phrasal verb, never for a prepositional verb such as "count on".
    private static let families: [String: Family] = {
        let objects = ["it", "them", "him", "her", "me", "us", "you"]
        let pronouns = objects.joined(separator: "|")
        var lookup: [String: Family] = [:]
        func add(_ forms: String, fixed: [String] = [], separable: [String] = []) {
            let verbs = forms.components(separatedBy: " ")
            let head = verbs.joined(separator: "|")
            for tail in fixed + separable {
                let split = separable.contains(tail)
                let pattern = split
                    ? #"(\#(head))\s+(?:(\#(pronouns))\s+)?(\#(literal(tail)))"#
                    : #"(?:\#(head))\s+\#(literal(tail))"#
                let family = Family(base: verbs[0] + " " + tail, separable: split, pattern: pattern)
                for verb in verbs {
                    lookup[verb + " " + tail] = family
                    if split {
                        for object in objects {
                            lookup[verb + " " + object + " " + tail] = family
                        }
                    }
                }
            }
        }
        add("count counts counted counting", fixed: ["on"])
        add("end ends ended ending", fixed: ["up"])
        add("get gets got gotten getting", fixed: ["around to", "back to", "ready", "rid of", "in touch with", "the hang of"])
        add("look looks looked looking", fixed: ["for", "forward to", "into"], separable: ["up"])
        add("run runs ran running", fixed: ["out of", "into"])
        add("come comes came coming", fixed: ["up with", "across", "in handy", "down to"])
        add("go goes went gone going", fixed: ["over", "through", "ahead with", "wrong"])
        add("keep keeps kept keeping", fixed: ["an eye on", "track of", "in mind", "up with"])
        add("call calls called calling", fixed: ["into question"], separable: ["off"])
        add("take takes took taken taking", fixed: ["a break", "care of", "place", "part in", "advantage of"], separable: ["off", "over"])
        add("set sets setting", separable: ["aside", "up"])
        add("put puts putting", fixed: ["up with"], separable: ["off", "away"])
        add("pick picks picked picking", separable: ["up"])
        add("figure figures figured figuring", separable: ["out"])
        add("work works worked working", separable: ["out"])
        add("turn turns turned turning", fixed: ["out"], separable: ["down", "off", "on"])
        add("bring brings brought bringing", separable: ["up"])
        add("write writes wrote written writing", separable: ["down"])
        add("point points pointed pointing", separable: ["out"])
        add("make makes made making", fixed: ["sense", "sure", "up for", "the most of"])
        add("find finds found finding", fixed: ["out"])
        add("catch catches caught catching", fixed: ["up with"])
        add("fall falls fell fallen falling", fixed: ["through", "behind"])
        add("lead leads led leading", fixed: ["to"])
        add("deal deals dealt dealing", fixed: ["with"])
        add("follow follows followed following", fixed: ["up on"])
        add("depend depends depended depending", fixed: ["on"])
        add("rely relies relied relying", fixed: ["on"])
        add("carry carries carried carrying", separable: ["out"])
        add("rule rules ruled ruling", separable: ["out"])
        add("break breaks broke broken breaking", separable: ["down"])
        add("sort sorts sorted sorting", separable: ["out"])
        add("leave leaves left leaving", separable: ["out"])
        add("push pushes pushed pushing", separable: ["back"])
        add("give gives gave given giving", separable: ["up"])
        return lookup
    }()

    /// Two literal anchors separated by an explicit ellipsis. A bounded gap
    /// avoids crossing sentences and skips the open slots in the highlight.
    private struct Frame {
        let first: String
        let last: String
        let openEnded: Bool
        let headPattern: String

        var canonical: String { first + " … " + last + (openEnded ? " …" : "") }

        var pattern: String {
            let gap = #"[ \t]+((?=\S)[^.!?;\r\n。！？；]{1,200}?)[ \t]+"#
            let continuation = openEnded ? #"(?=[ \t]+\w)"# : ""
            return "(" + headPattern + ")" + gap + "(" + literal(last) + ")" + continuation
        }

        init?(_ expression: String) {
            guard expression.contains("…") || expression.contains("...") else { return nil }
            let parts = expression.replacingOccurrences(of: "...", with: "…")
                .components(separatedBy: "…").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count == 2 || (parts.count == 3 && parts[2].isEmpty),
                  parts[0].contains(where: \.isLetter), parts[1].contains(where: \.isLetter) else { return nil }
            last = parts[1]
            openEnded = parts.count == 3
            let head = phraseKey(parts[0])
            if ["make", "made", "makes", "making"].contains(head),
               ["better", "worse"].contains(last.lowercased()) {
                first = "make"
                headPattern = "(?:make|makes|made|making)"
            } else if let family = families[head], !family.separable {
                first = family.base
                headPattern = family.pattern
            } else {
                first = parts[0]
                headPattern = literal(first)
            }
        }
    }
}
