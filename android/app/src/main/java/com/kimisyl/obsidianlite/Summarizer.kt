package com.kimisyl.obsidianlite

import kotlin.math.ln
import kotlin.math.sqrt

/**
 * Bundled on-device summariser: extractive TextRank + term-frequency scoring.
 *
 * No model file, no download, no network — the "model" is this scoring
 * engine, so Summarise always works offline. When a GGUF model is loaded the
 * UI may ask it for an abstractive summary first and falls back to this.
 */
object Summarizer {

    private val stopWords = setOf(
        "the", "a", "an", "and", "or", "but", "if", "then", "else", "of", "at",
        "by", "for", "with", "about", "into", "through", "after", "over",
        "between", "out", "against", "during", "without", "before", "under",
        "around", "among", "is", "are", "was", "were", "be", "been", "being",
        "have", "has", "had", "do", "does", "did", "will", "would", "can",
        "could", "should", "may", "might", "must", "shall", "to", "from",
        "in", "on", "as", "it", "its", "this", "that", "these", "those",
        "i", "you", "he", "she", "we", "they", "them", "his", "her", "our",
        "their", "my", "your", "me", "him", "us", "not", "no", "yes", "so",
        "than", "too", "very", "just", "also", "because", "when", "where",
        "which", "who", "whom", "what", "how", "all", "any", "each", "more",
        "most", "other", "some", "such", "only", "own", "same", "there",
        "here", "once", "again", "further", "while", "per", "via",
    )

    private val wordRegex = Regex("""[\p{L}\p{N}]+""")

    /**
     * Returns the summary section body (bullets for several sentences, a
     * paragraph for one), or a plain explanation when there is too little
     * text to summarise.
     */
    fun summarize(body: String, title: String, maxSentences: Int = 5): String {
        val sentences = extractSentences(removeSummarySection(body))
        if (sentences.isEmpty()) return "Not enough text to summarise yet."
        if (sentences.size == 1) return sentences.first()

        val tokenLists = sentences.map { tokens(it) }
        val termFrequency = HashMap<String, Int>()
        for (tokens in tokenLists) {
            for (token in tokens.toSet()) {
                termFrequency[token] = (termFrequency[token] ?: 0) + 1
            }
        }
        val titleTokens = tokens(title).toSet()

        // TextRank: sentences vote for similar sentences.
        val n = sentences.size
        val similarity = Array(n) { DoubleArray(n) }
        for (a in 0 until n) {
            for (b in 0 until n) {
                if (a != b) similarity[a][b] = overlap(tokenLists[a], tokenLists[b])
            }
        }
        var rank = DoubleArray(n) { 1.0 }
        repeat(25) {
            val next = DoubleArray(n)
            for (a in 0 until n) {
                var sum = 0.0
                for (b in 0 until n) {
                    if (a == b) continue
                    val outWeight = similarity[b].sum()
                    if (outWeight > 0.0) sum += similarity[b][a] / outWeight * rank[b]
                }
                next[a] = 0.15 + 0.85 * sum
            }
            rank = next
        }

        val tfScores = tokenLists.map { tokens ->
            if (tokens.isEmpty()) 0.0
            else tokens.sumOf { (termFrequency[it] ?: 0).toDouble() } / sqrt(tokens.size.toDouble())
        }
        val maxRank = rank.maxOrNull()?.takeIf { it > 0.0 } ?: 1.0
        val maxTf = tfScores.maxOrNull()?.takeIf { it > 0.0 } ?: 1.0

        val scored = sentences.indices.map { index ->
            val positionBonus = if (n > 1) (1.0 - index.toDouble() / n) * 0.15 else 0.0
            val titleBonus = if (tokenLists[index].any { it in titleTokens }) 0.2 else 0.0
            index to (rank[index] / maxRank + 0.5 * tfScores[index] / maxTf + positionBonus + titleBonus)
        }
        val chosen = scored
            .sortedByDescending { it.second }
            .take(minOf(maxSentences, n))
            .map { it.first }
            .sorted()
        return if (chosen.size == 1) {
            sentences[chosen.first()]
        } else {
            chosen.joinToString("\n") { "- ${sentences[it]}" }
        }
    }

    /**
     * Inserts (or replaces) a `## Summary` section. It goes right after the
     * first H1 when the note has one, otherwise at the very top.
     */
    fun insertSummary(body: String, summary: String): String {
        val withoutOld = removeSummarySection(body).trim()
        val section = "## Summary\n\n${summary.trim()}"
        if (withoutOld.isEmpty()) return "$section\n"
        val lines = withoutOld.lines()
        val firstContent = lines.indexOfFirst { it.isNotBlank() }
        return if (firstContent >= 0 && lines[firstContent].trimStart().startsWith("# ")) {
            val head = lines.subList(0, firstContent + 1).joinToString("\n")
            val rest = lines.subList(firstContent + 1, lines.size)
                .joinToString("\n").trim()
            if (rest.isEmpty()) "$head\n\n$section\n" else "$head\n\n$section\n\n$rest\n"
        } else {
            "$section\n\n$withoutOld\n"
        }
    }

    /** Removes an existing `## Summary` section so it is never re-summarised. */
    fun removeSummarySection(body: String): String {
        val out = ArrayList<String>()
        var skipping = false
        for (line in body.lines()) {
            val trimmed = line.trim()
            val headingLevel = trimmed.takeWhile { it == '#' }.length
            val isHeading = headingLevel in 1..6 &&
                trimmed.getOrNull(headingLevel)?.isWhitespace() == true
            if (isHeading && headingLevel <= 2) {
                skipping = headingLevel == 2 &&
                    trimmed.drop(headingLevel).trim().equals("Summary", ignoreCase = true)
                if (skipping) continue
            }
            if (!skipping) out += line
        }
        return out.joinToString("\n")
    }

    /** Plain-text sentences from markdown, with code/images/tables dropped. */
    private fun extractSentences(body: String): List<String> {
        val text = StringBuilder()
        var inFence = false
        for (rawLine in body.lines()) {
            val line = rawLine.trim()
            when {
                line.startsWith("```") -> inFence = !inFence
                inFence -> Unit
                line.isEmpty() -> text.append('\n')
                line.startsWith("|") -> Unit // table rows are not prose
                line.startsWith("$$") -> Unit
                line.startsWith("# ") -> Unit // the title is not a sentence
                else -> {
                    val cleaned = line
                        .replace(Regex("""^#{1,6}\s+"""), "")
                        .replace(Regex("""^>\s?"""), "")
                        .replace(Regex("""^[-*+]\s+(\[[ xX]\]\s+)?"""), "")
                        .replace(Regex("""^\d+[.)]\s+"""), "")
                        .replace(Regex("""!\[[^]]*]\([^)]*\)"""), "")
                        .replace(Regex("""\[([^]]*)]\([^)]*\)"""), "$1")
                        .replace(Regex("""\$[^$]*\$"""), "")
                        .replace("**", "").replace("__", "")
                        .replace("`", "")
                        .trim()
                    if (cleaned.isNotEmpty()) {
                        text.append(cleaned)
                        // Headings and bullets often lack final punctuation.
                        if (cleaned.last() !in ".!?。！？:;") text.append('.')
                        text.append(' ')
                    }
                }
            }
        }
        val seen = HashSet<String>()
        return text.toString()
            .split(Regex("""(?<=[.!?。！？])\s+"""))
            .map { it.replace(Regex("""\s+"""), " ").trim() }
            .filter { sentence ->
                sentence.length >= 25 &&
                    tokens(sentence).size >= 4 &&
                    seen.add(sentence.lowercase())
            }
    }

    private fun tokens(text: String): List<String> =
        wordRegex.findAll(text.lowercase())
            .map { it.value }
            .filter { it.length > 2 && it !in stopWords }
            .toList()

    private fun overlap(a: List<String>, b: List<String>): Double {
        if (a.isEmpty() || b.isEmpty()) return 0.0
        val setA = a.toSet()
        val setB = b.toSet()
        val common = setA.count { it in setB }
        if (common == 0) return 0.0
        val denominator = ln(setA.size.toDouble() + 1.0) + ln(setB.size.toDouble() + 1.0)
        return if (denominator <= 0.0) 0.0 else common / denominator
    }
}
