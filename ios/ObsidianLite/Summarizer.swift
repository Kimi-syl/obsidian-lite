import Foundation

/// The bundled on-device summariser: extractive TF-IDF + TextRank over the
/// note's own sentences. It needs no model download and always works;
/// when a GGUF model is loaded the UI prefers an abstractive summary from
/// `LlamaEngine` and falls back to this on any failure.
///
/// Sentences are scored by TF-IDF (terms that are frequent in a sentence
/// but rare across the note), by TextRank (sentences similar to many other
/// sentences are central), and a small early-position bonus. The best
/// sentences are returned in their original order.
enum Summarizer {

    /// Extractive summary of a Markdown body, or nil when there is not
    /// enough prose to summarise.
    static func summarize(markdown: String, maxSentences: Int = 4) -> String? {
        let sentences = splitSentences(plainText(fromMarkdown: markdown))
        guard sentences.count >= 2 else {
            return sentences.first
        }
        let tokenLists = sentences.map { tokens(in: $0) }
        guard tokenLists.contains(where: { !$0.isEmpty }) else { return nil }

        let tfidf = tfidfScores(tokenLists)
        let textRank = textRankScores(tokenLists)
        let maxTFIDF = max(tfidf.max() ?? 0, 0.0001)
        let maxRank = max(textRank.max() ?? 0, 0.0001)

        var scored: [(index: Int, score: Double)] = []
        for index in sentences.indices {
            let positionBonus = 1.0 / (1.0 + Double(index) * 0.15)
            let score = 0.55 * (tfidf[index] / maxTFIDF)
                + 0.35 * (textRank[index] / maxRank)
                + 0.10 * positionBonus
            scored.append((index, score))
        }

        let wanted = min(maxSentences,
                         max(2, Int((Double(sentences.count) / 3.0).rounded())))
        let chosen = scored
            .sorted { $0.score > $1.score }
            .prefix(wanted)
            .map { $0.index }
            .sorted()
        let summary = chosen.map { sentences[$0] }.joined(separator: " ")
        return summary.isEmpty ? nil : summary
    }

    /// Inserts `## Summary` after the first heading (or at the top), or
    /// replaces the existing Summary section in place.
    static func insertOrReplaceSummary(in body: String,
                                       summary: String) -> String {
        let section = "## Summary\n\n\(summary.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        var lines = body.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        if let start = lines.firstIndex(where: { isSummaryHeading($0) }) {
            var end = start + 1
            while end < lines.count, !isHeading(lines[end], maxLevel: 2) {
                end += 1
            }
            var replacement = section.components(separatedBy: "\n")
            if end < lines.count { replacement.append("") }
            lines.replaceSubrange(start..<end, with: replacement)
            return lines.joined(separator: "\n")
        }

        if let headingIndex = lines.firstIndex(where: { isHeading($0, maxLevel: 1) }) {
            var insertAt = headingIndex + 1
            if insertAt < lines.count,
               lines[insertAt].trimmingCharacters(in: .whitespaces).isEmpty {
                insertAt += 1
            }
            lines.insert(contentsOf: section.components(separatedBy: "\n") + [""],
                         at: insertAt)
            return lines.joined(separator: "\n")
        }
        return section + "\n" + body
    }

    // MARK: - Text preparation

    /// Strips Markdown syntax, keeping the words. Code fences, images,
    /// tables and any previous Summary section are dropped so the summary
    /// never summarises itself.
    static func plainText(fromMarkdown markdown: String) -> String {
        var lines: [String] = []
        var inFence = false
        var inSummary = false
        for rawLine in markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            if inFence { continue }
            if isSummaryHeading(trimmed) { inSummary = true; continue }
            if inSummary {
                if isHeading(trimmed, maxLevel: 2) { inSummary = false } else { continue }
            }
            if trimmed.hasPrefix("![") { continue }        // image
            if trimmed.contains("|") { continue }           // table row
            if trimmed == "---" || trimmed == "***" { continue }
            var line = trimmed
            while line.hasPrefix("#") { line.removeFirst() }
            if line.hasPrefix(">") { line.removeFirst() }
            if let first = line.first, "-*+".contains(first),
               line.dropFirst().first == " " {
                line = String(line.dropFirst(2))
            }
            line = line.replacingOccurrences(
                of: "\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1",
                options: .regularExpression)
            line = line.replacingOccurrences(
                of: "[*_`$]", with: "", options: .regularExpression)
            let cleaned = line.trimmingCharacters(in: .whitespaces)
            if !cleaned.isEmpty { lines.append(cleaned) }
        }
        return lines.joined(separator: " ")
    }

    /// Splits on sentence punctuation, including CJK 。！？, and keeps
    /// reasonably-sized fragments only.
    static func splitSentences(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        let terminators: Set<Character> = [".", "!", "?", "。", "！", "？", ";", "；"]
        for character in text {
            current.append(character)
            if terminators.contains(character) {
                let sentence = current.trimmingCharacters(in: .whitespaces)
                if sentence.count >= 12 { sentences.append(sentence) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if tail.count >= 12 { sentences.append(tail) }
        return sentences
    }

    private static let stopwords: Set<String> = [
        "the", "a", "an", "and", "or", "but", "if", "then", "else", "of",
        "at", "by", "for", "with", "about", "into", "through", "after",
        "over", "between", "out", "against", "during", "without", "before",
        "under", "around", "among", "is", "are", "was", "were", "be",
        "been", "being", "have", "has", "had", "do", "does", "did", "will",
        "would", "shall", "should", "can", "could", "may", "might", "must",
        "i", "you", "he", "she", "it", "we", "they", "this", "that",
        "these", "those", "am", "an", "as", "in", "on", "to", "from",
        "not", "no", "so", "than", "too", "very", "just", "also",
    ]

    /// Lower-cased word tokens; CJK text contributes character bigrams so
    /// Chinese notes summarise too, not only English ones.
    static func tokens(in sentence: String) -> [String] {
        var result: [String] = []
        var word = ""
        var cjkRun: [Character] = []

        func flushWord() {
            if word.count > 2, !stopwords.contains(word) {
                result.append(word)
            }
            word = ""
        }
        func flushCJK() {
            if cjkRun.count == 1 {
                result.append(String(cjkRun[0]))
            } else {
                for index in 0..<(cjkRun.count - 1) {
                    result.append(String([cjkRun[index], cjkRun[index + 1]]))
                }
            }
            cjkRun = []
        }

        for character in sentence.lowercased() {
            if character.unicodeScalars.contains(where: { scalar in
                (0x4E00...0x9FFF).contains(Int(scalar.value))
                    || (0x3400...0x4DBF).contains(Int(scalar.value))
            }) {
                flushWord()
                cjkRun.append(character)
            } else if character.isLetter || character.isNumber {
                flushCJK()
                word.append(character)
            } else {
                flushWord()
                flushCJK()
            }
        }
        flushWord()
        flushCJK()
        return result
    }

    // MARK: - Scoring

    private static func tfidfScores(_ tokenLists: [[String]]) -> [Double] {
        let count = tokenLists.count
        var documentFrequency: [String: Int] = [:]
        for tokens in tokenLists {
            for term in Set(tokens) {
                documentFrequency[term, default: 0] += 1
            }
        }
        return tokenLists.map { tokens in
            guard !tokens.isEmpty else { return 0 }
            var termFrequency: [String: Int] = [:]
            for term in tokens { termFrequency[term, default: 0] += 1 }
            var score = 0.0
            for (term, frequency) in termFrequency {
                let idf = log((Double(count) + 1.0)
                              / (Double(documentFrequency[term] ?? 1) + 1.0)) + 1.0
                score += Double(frequency) * idf
            }
            return score / sqrt(Double(tokens.count))
        }
    }

    private static func textRankScores(_ tokenLists: [[String]]) -> [Double] {
        let count = tokenLists.count
        guard count > 1 else { return [Double](repeating: 1, count: count) }
        let sets = tokenLists.map { Set($0) }
        var similarity = [[Double]](
            repeating: [Double](repeating: 0, count: count), count: count)
        for i in 0..<count {
            for j in 0..<count where i != j {
                let shared = sets[i].intersection(sets[j]).count
                guard shared > 0 else { continue }
                let denominator = log(Double(max(sets[i].count, 2)))
                    + log(Double(max(sets[j].count, 2)))
                similarity[i][j] = denominator > 0
                    ? Double(shared) / denominator : 0
            }
        }
        var rank = [Double](repeating: 1.0 / Double(count), count: count)
        let damping = 0.85
        for _ in 0..<30 {
            var next = [Double](repeating: (1.0 - damping) / Double(count),
                                count: count)
            for i in 0..<count {
                var incoming = 0.0
                for j in 0..<count where i != j {
                    let outgoing = similarity[j].reduce(0, +)
                    if outgoing > 0 {
                        incoming += similarity[j][i] / outgoing * rank[j]
                    }
                }
                next[i] += damping * incoming
            }
            rank = next
        }
        return rank
    }

    // MARK: - Heading helpers

    private static func headingLevel(_ line: String) -> Int? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        var level = 0
        for character in trimmed {
            if character == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level),
              trimmed.dropFirst(level).first == " " else { return nil }
        return level
    }

    private static func isHeading(_ line: String, maxLevel: Int) -> Bool {
        guard let level = headingLevel(line) else { return false }
        return level <= maxLevel
    }

    private static func isSummaryHeading(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard headingLevel(trimmed) == 2 else { return false }
        let text = trimmed.dropFirst(2)
            .trimmingCharacters(in: .whitespaces)
            .lowercased()
        return text == "summary" || text == "摘要" || text == "總結"
    }
}
