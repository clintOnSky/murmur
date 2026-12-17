import Foundation

/// Rule-based cleanup: instant, needs no model or extra memory, and never
/// rewords anything. It only removes things, including the mistaken part of a
/// spoken correction ("Tuesday, no, I mean Wednesday" -> "Wednesday").
enum RuleCleaner {
    static func clean(_ input: String, style: String) -> String {
        var t = input.replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)

        // 1. "scratch that" / "strike that": drop it and what came before it in the same sentence.
        t = sub(t, #"[^.!?\n]*?\b(?:scratch|strike) that\b[,.!]?\s*"#, " ")

        // 2. Filler sounds: um, uh, uhm, erm, er, hmm, mm, mhm (any number of repeated letters).
        t = removeFillers(t, #"(?:u+m+|u+h+m*|e+r+m+|e+r+|h+m+|m{2,}|mhm)"#, needsCommas: false)

        // 3. "like" and "you know" as fillers. Only when Whisper set them off with commas
        //    ("are you, like, coming"), so "I like it" and "you know what" are untouched.
        t = removeFillers(t, #"(?:like|you know)"#, needsCommas: true)

        // 3b. Spoken corrections: "on Tuesday, no, I mean on Wednesday" -> "on Wednesday".
        t = applyCorrections(t)

        // 4. Stutters: "I I think", "the, the plan" -> keep one. Some doubles are real English.
        t = removeStutters(t)

        // 5. Tidy punctuation and spacing left behind.
        t = sub(t, #"\s+([,.!?;:])"#, "$1")         // "word ," -> "word,"
        t = sub(t, #",(?:\s*,)+"#, ",")              // ", ," -> ","
        t = sub(t, #",\s*([.!?])"#, "$1")            // ", ." -> "."
        t = sub(t, #"([.!?])\s*,"#, "$1")            // ". ," -> "."
        t = sub(t, #"^[\s,.;:]+"#, "")               // nothing but punctuation at the start
        t = sub(t, #" {2,}"#, " ")
        t = t.trimmingCharacters(in: .whitespacesAndNewlines)

        // 6. Capital letters at the start of each sentence, and "i" -> "I".
        t = capitalizeSentences(t)
        t = sub(t, #"(?<![\w'’])i(?=(?:'|’|\s|$))"#, "I", caseInsensitive: false)

        // 7. Casual apps: a single short sentence doesn't need its final period.
        if style == "casual", t.hasSuffix("."), !t.dropLast().contains(where: { ".!?\n".contains($0) }) {
            t.removeLast()
        }
        return t
    }

    /// After these words a comma never belongs, so "and, um, coffee" becomes "and coffee"
    /// while "milk, um, bread" keeps its list comma.
    private static let joiningWords: Set<String> = [
        "and", "or", "but", "nor", "the", "a", "an", "to", "of", "in", "on", "at", "for", "with", "from", "by", "about",
        "is", "are", "was", "were", "be", "am", "i", "you", "we", "they", "he", "she", "it", "my", "your", "our", "their",
        "that", "this", "if", "because", "than", "will", "would", "can", "could", "should", "have", "has", "do", "does", "did", "not", "just",
    ]

    private static func removeFillers(_ text: String, _ filler: String, needsCommas: Bool) -> String {
        let pattern = needsCommas
            ? #"(,)\s*\b"# + filler + #"\b\s*(,)"# + "|" + #"(^|[.!?]\s+)"# + filler + #",\s*"#
            : #"(,)?\s*(?<![\w'’-])"# + filler + #"(?![\w'’-])\s*(,|…|\.\.\.)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return text }
        var out = text
        for m in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(m.range, in: out) else { continue }
            if needsCommas, m.range(at: 3).location != NSNotFound {
                // Sentence-initial "Like, ..." / "You know, ...": keep the sentence break before it.
                out.replaceSubrange(whole, with: Range(m.range(at: 3), in: out).map { String(out[$0]) } ?? "")
                continue
            }
            let leadingComma = m.range(at: 1).location != NSNotFound
            let trailingComma = m.range(at: 2).location != NSNotFound
            let before = out[..<whole.lowerBound]
            let previousWord = before.split(whereSeparator: { !$0.isLetter && $0 != "'" }).last.map { $0.lowercased() } ?? ""
            let keepComma = leadingComma && trailingComma && !joiningWords.contains(previousWord)
            out.replaceSubrange(whole, with: keepComma ? ", " : " ")
        }
        return out
    }

    // MARK: - Spoken corrections

    /// Phrases that announce a correction. `strong` ones are unambiguous ("no, I mean"),
    /// so they may replace the word right before them. Weak ones ("actually", "sorry",
    /// a sentence-initial "No,") are often ordinary speech, so they only act when the
    /// correction clearly lines up with what came before.
    private struct Cue { let words: [String]; let needsCommaBefore: Bool; let strong: Bool }
    private static let cues: [Cue] = [
        Cue(words: ["no", "sorry", "i", "mean"], needsCommaBefore: false, strong: true),
        Cue(words: ["no", "i", "mean"], needsCommaBefore: false, strong: true),
        Cue(words: ["sorry", "i", "mean"], needsCommaBefore: false, strong: true),
        Cue(words: ["no", "sorry"], needsCommaBefore: false, strong: true),
        Cue(words: ["no", "wait"], needsCommaBefore: false, strong: true),
        Cue(words: ["actually", "make", "that"], needsCommaBefore: false, strong: true),
        Cue(words: ["actually", "make", "it"], needsCommaBefore: false, strong: true),
        Cue(words: ["wait", "make", "that"], needsCommaBefore: false, strong: true),
        Cue(words: ["no", "make", "that"], needsCommaBefore: false, strong: true),
        Cue(words: ["make", "that"], needsCommaBefore: true, strong: true),
        Cue(words: ["or", "rather"], needsCommaBefore: false, strong: true),
        Cue(words: ["i", "meant"], needsCommaBefore: true, strong: true),
        Cue(words: ["i", "mean"], needsCommaBefore: true, strong: true),
        Cue(words: ["no", "actually"], needsCommaBefore: true, strong: true),
        Cue(words: ["no"], needsCommaBefore: true, strong: true),
        Cue(words: ["actually"], needsCommaBefore: true, strong: false),
        Cue(words: ["sorry"], needsCommaBefore: true, strong: false),
    ]

    private static func norm(_ piece: Substring) -> String {
        piece.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined()
    }

    /// Days, months and numbers: swapping one for another of the same kind is a sure sign of a correction.
    private static func kind(_ w: String) -> Int? {
        let days: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "tonight", "yesterday"]
        let months: Set<String> = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
        let numbers: Set<String> = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve",
                                    "fifteen", "twenty", "thirty", "forty", "fifty", "hundred", "thousand", "million",
                                    "first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth"]
        if days.contains(w) { return 1 }
        if months.contains(w) { return 2 }
        if numbers.contains(w) || w.contains(where: \.isNumber) { return 3 }
        return nil
    }

    static func applyCorrections(_ text: String) -> String {
        var pieces = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var i = 1
        scan: while i < pieces.count {
            let words = pieces.map { norm(Substring($0)) }
            for cue in cues {
                let n = cue.words.count
                guard i + n <= pieces.count, Array(words[i..<(i + n)]) == cue.words else { continue }
                // Inside the cue only commas are allowed ("no, I mean,"), and something must follow it.
                guard pieces[i..<(i + n - 1)].allSatisfy({ !$0.contains(where: { ".?!".contains($0) }) }),
                      i + n < pieces.count else { continue }
                let before = pieces[i - 1]
                if before.hasSuffix("?") || before.hasSuffix("!") { continue }
                let sentenceBreak = before.hasSuffix(".")
                if cue.needsCommaBefore, !(before.hasSuffix(",") || before.hasSuffix(".")) { continue }
                if cue.words == ["i", "mean"], words[i + n] == "it" { continue } // "I mean it"
                if cue.words == ["no"], words[i + n] == "no" || words[i - 1] == "no" { continue } // "no no no"
                // A full stop before the cue ("Tuesday. No, Wednesday") makes it weaker.
                let strong = cue.strong && !(sentenceBreak && n == 1)

                let after = Array(words[(i + n)...])
                let pre = Array(words[..<i])
                // The deleted stretch may reach back at most 12 words and not past another sentence.
                var earliest = max(0, i - 12)
                for k in stride(from: i - 2, through: earliest, by: -1) where pieces[k].contains(where: { ".?!".contains($0) }) {
                    earliest = k + 1; break
                }
                var start: Int? = nil

                // 1. Restart: the correction repeats the start of the mistaken phrase
                //    ("you are working properly, no, I mean you are working correctly").
                let needed = strong ? 1 : 3
                if after.count >= needed {
                    for s in stride(from: i - 1, through: earliest, by: -1)
                    where s + needed <= i && Array(pre[s..<(s + needed)]) == Array(after[0..<needed]) {
                        start = s; break
                    }
                }
                // 2. Swap with the same ending ("2500 dollars, no sorry, 3500 dollars").
                if start == nil, after.count >= 2 {
                    var k = 1
                    while k < after.count, i - k >= earliest, pre[i - k] == after[k] && k <= 4 { k += 1 }
                    // after[1..<k] matched the k-1 words before the cue; the word before those is the mistake.
                    if k >= 2, i - k >= earliest {
                        let sameKind = kind(pre[i - k]) != nil && kind(pre[i - k]) == kind(after[0])
                        if strong || sameKind || k >= 4 { start = i - k }
                    }
                }
                // 2b. Same phrase with one word swapped in the middle ("the red one, sorry, the blue one").
                if start == nil {
                    for m in stride(from: 5, through: 3, by: -1) where after.count >= m && i - m >= earliest {
                        let diffs = (0..<m).filter { pre[i - m + $0] != after[$0] }
                        if diffs.count == 1, diffs[0] > 0, diffs[0] < m - 1 { start = i - m; break }
                    }
                }
                // 3. Swap one word ("Tuesday, no, Wednesday"): only for clear cues or same kind of word.
                if start == nil, i - 1 >= earliest {
                    let sameKind = kind(pre[i - 1]) != nil && kind(pre[i - 1]) == kind(after[0])
                    if strong || sameKind { start = i - 1 }
                }
                guard let s = start else { continue }
                pieces.removeSubrange(s..<(i + n))
                i = max(1, s)
                continue scan
            }
            i += 1
        }
        return pieces.joined(separator: " ")
    }

    /// Words that are commonly doubled on purpose.
    private static let realDoubles: Set<String> = ["that", "had", "is", "very", "really", "no", "so", "bye", "ha", "haha", "yeah", "knock", "chop", "tsk", "go", "well"]

    private static func removeStutters(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\b(\w+)(?:,?\s+\1\b)+"#, options: .caseInsensitive) else { return text }
        var out = text
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
            guard let whole = Range(match.range, in: out), let first = Range(match.range(at: 1), in: out) else { continue }
            let word = String(out[first])
            if realDoubles.contains(word.lowercased()) || word.allSatisfy(\.isNumber) { continue }
            out.replaceSubrange(whole, with: word)
        }
        return out
    }

    private static func capitalizeSentences(_ text: String) -> String {
        var chars = Array(text)
        var startOfSentence = true
        for i in chars.indices {
            let c = chars[i]
            if startOfSentence, c.isLetter {
                chars[i] = Character(c.uppercased())
                startOfSentence = false
            } else if ".!?\n".contains(c) {
                // Not after decimals ("3.5") or abbreviations ("e.g.", "Dr.").
                let next = i + 1 < chars.count ? chars[i + 1] : " "
                var j = i - 1
                while j >= 0, !chars[j].isWhitespace { j -= 1 }
                let token = String(chars[(j + 1)..<i]).lowercased()
                let abbreviation = c == "." && (token.contains(".") || abbreviations.contains(token))
                startOfSentence = (next == " " || next == "\n") && !abbreviation
            } else if !c.isWhitespace, !"\"'“‘(".contains(c) {
                startOfSentence = false
            }
        }
        return String(chars)
    }

    private static let abbreviations: Set<String> = ["mr", "mrs", "ms", "dr", "prof", "st", "vs", "etc", "approx", "inc", "ltd", "jr", "sr"]

    private static func sub(_ text: String, _ pattern: String, _ template: String, caseInsensitive: Bool = true) -> String {
        text.replacingOccurrences(of: pattern, with: template,
                                  options: caseInsensitive ? [.regularExpression, .caseInsensitive] : .regularExpression)
    }
}
