package com.kimisyl.obsidianlite

/**
 * Auto-linking: mentions of other notes' titles/aliases become links, with no
 * `[[ ]]` syntax needed. Rules (same as the web version):
 *
 * - Longest match first, so "visible trade balance" beats "visible trade".
 * - First occurrence per concept per note only — linking every "GDP" is noise.
 * - Skips fenced code blocks and inline `code`.
 * - Skips the note's own title/aliases (a note never links to itself).
 * - Case-insensitive, but the match must not be glued to other letters/digits
 *   on either side, so "GDPs" and "xGDP" do not link.
 */

/** A run of text; [targetId] is non-null when this run is an auto-link. */
data class LinkSegment(val text: String, val targetId: String? = null)

private data class Term(val text: String, val lower: String, val noteId: String)

object AutoLink {

    /**
     * Stateful linker for one note render. Feed it plain-text chunks in
     * document order via [linkify]; it remembers which concepts already
     * linked so only the first occurrence links. Code chunks must simply not
     * be fed to it (the markdown renderer does that).
     */
    class Linker(current: Note, all: List<Note>) {
        private val ownTerms = current.terms().map { it.lowercase() }.toSet()
        private val linkedIds = HashSet<String>()

        // Longest first; alphabetical tie-break keeps behaviour deterministic.
        private val terms: List<Term> = all
            .filter { it.id != current.id }
            .flatMap { note -> note.terms().map { Term(it, it.lowercase(), note.id) } }
            .filter { it.lower !in ownTerms }
            .sortedWith(compareByDescending<Term> { it.text.length }.thenBy { it.lower })

        fun linkify(text: String): List<LinkSegment> {
            if (text.isEmpty() || terms.isEmpty()) {
                return if (text.isEmpty()) emptyList() else listOf(LinkSegment(text))
            }
            val lower = text.lowercase()
            val out = ArrayList<LinkSegment>()
            val plain = StringBuilder()
            var i = 0
            while (i < text.length) {
                val match = terms.firstOrNull { term ->
                    term.noteId !in linkedIds &&
                        lower.startsWith(term.lower, i) &&
                        isBoundary(text, i - 1) &&
                        isBoundary(text, i + term.text.length)
                }
                if (match == null) {
                    plain.append(text[i])
                    i++
                } else {
                    if (plain.isNotEmpty()) {
                        out += LinkSegment(plain.toString())
                        plain.clear()
                    }
                    out += LinkSegment(text.substring(i, i + match.text.length), match.noteId)
                    linkedIds += match.noteId
                    i += match.text.length
                }
            }
            if (plain.isNotEmpty()) out += LinkSegment(plain.toString())
            return out
        }

        /** True when [index] is outside the string or not a letter/digit. */
        private fun isBoundary(text: String, index: Int): Boolean =
            index < 0 || index >= text.length || !text[index].isLetterOrDigit()
    }

    /**
     * Segments for a whole note body, skipping fenced code blocks and inline
     * code. Used for links-out/backlink computation; the Compose renderer
     * uses [Linker] directly so it can interleave markdown styling.
     */
    fun segments(body: String, current: Note, all: List<Note>): List<LinkSegment> {
        val linker = Linker(current, all)
        val out = ArrayList<LinkSegment>()
        var inFence = false
        for (line in body.lines()) {
            if (line.trimStart().startsWith("```")) {
                inFence = !inFence
                out += LinkSegment(line + "\n")
                continue
            }
            if (inFence) {
                out += LinkSegment(line + "\n")
                continue
            }
            // Split inline `code` spans out; only linkify the parts between.
            var rest = line
            while (true) {
                val open = rest.indexOf('`')
                val close = if (open >= 0) rest.indexOf('`', open + 1) else -1
                if (open < 0 || close < 0) {
                    out += linker.linkify(rest)
                    break
                }
                out += linker.linkify(rest.substring(0, open))
                out += LinkSegment(rest.substring(open, close + 1))
                rest = rest.substring(close + 1)
            }
            out += LinkSegment("\n")
        }
        return out
    }

    /** Notes that [note] auto-links to, in first-mention order. */
    fun linksOut(note: Note, all: List<Note>): List<Note> {
        val byId = all.associateBy { it.id }
        return segments(note.body, note, all)
            .mapNotNull { it.targetId }
            .distinct()
            .mapNotNull { byId[it] }
    }

    /** Notes that auto-link to [note]. The reverse index of [linksOut]. */
    fun backlinks(note: Note, all: List<Note>): List<Note> =
        all.filter { other -> other.id != note.id && linksOut(other, all).any { it.id == note.id } }

    /**
     * Grounded tap-to-explain prompt: the model may only use the concept's own
     * note plus its linked/backlinked notes, must quote the line it used, and
     * must say so when the notes do not cover the question. That last rule is
     * what stops a small local model hallucinating homework.
     */
    fun explainPrompt(concept: Note, all: List<Note>): String {
        val context = (listOf(concept) + linksOut(concept, all) + backlinks(concept, all))
            .distinctBy { it.id }
        val notesText = context.joinToString("\n\n") { note ->
            "## Note: ${note.title}\n${note.body.trim()}"
        }
        return """
            Explain "${concept.title}" for a student, using only the notes below.
            Quote the exact line you used. If the notes don't cover it, say so.
            Do not use outside knowledge.

            $notesText
        """.trimIndent()
    }
}
