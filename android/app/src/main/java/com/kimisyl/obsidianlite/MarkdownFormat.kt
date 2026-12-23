package com.kimisyl.obsidianlite

/**
 * Auto-format for markdown notes: normalises heading spacing, list markers,
 * blank lines around headings / code fences / tables / rules, trailing
 * spaces, blockquote spacing, numbered-list sequence and table cell padding.
 *
 * The formatter is idempotent (format(format(x)) == format(x)), which matters
 * because auto-format-on-autosave feeds its own output back in. Fenced code
 * contents are left alone apart from trailing spaces.
 */
object MarkdownFormatter {

    private val heading = Regex("""^(#{1,6})[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*$""")
    private val headingNoSpace = Regex("""^(#{1,6})([A-Z].*)$""")
    private val bullet = Regex("""^([ \t]*)[-*+][ \t]+(.*)$""")
    private val numbered = Regex("""^([ \t]*)\d+[.)][ \t]+(.*)$""")
    private val quote = Regex("""^[ \t]*>[ \t]?(.*)$""")
    private val rule = Regex("""^[ \t]*(-{3,}|\*{3,}|_{3,})[ \t]*$""")
    private val separatorCell = Regex("""^:?-{1,}:?$""")

    fun format(input: String): String {
        val lines = input.replace("\r\n", "\n").replace('\r', '\n').lines()
        val out = ArrayList<String>()
        var inFence = false
        // Next expected number per indent level, for renumbering 1) 1) 1) etc.
        val counters = HashMap<Int, Int>()

        fun ensureBlank() {
            if (out.isNotEmpty() && out.last().isNotBlank()) out += ""
        }

        var i = 0
        while (i < lines.size) {
            val raw = lines[i]
            val line = raw.trimEnd()
            val trimmed = line.trim()

            if (trimmed.startsWith("```")) {
                if (!inFence) ensureBlank()
                out += trimmed
                if (inFence) out += ""
                inFence = !inFence
                counters.clear()
                i++
                continue
            }
            if (inFence) {
                out += line
                i++
                continue
            }
            if (trimmed.isEmpty()) {
                ensureBlank()
                i++
                continue
            }

            // Table block: contiguous pipe rows whose second row is a separator.
            if (isTableRow(trimmed) && i + 1 < lines.size && isSeparatorRow(lines[i + 1].trim())) {
                val rows = ArrayList<String>()
                var j = i
                while (j < lines.size && isTableRow(lines[j].trim())) {
                    rows += lines[j].trim()
                    j++
                }
                ensureBlank()
                out += formatTable(rows)
                out += ""
                counters.clear()
                i = j
                continue
            }

            val headingMatch = heading.matchEntire(trimmed)
                ?: headingNoSpace.matchEntire(trimmed)
            when {
                headingMatch != null -> {
                    ensureBlank()
                    val marks = headingMatch.groupValues[1]
                    val text = headingMatch.groupValues[2].replace(Regex("""[ \t]{2,}"""), " ").trim()
                    out += "$marks $text"
                    out += ""
                    counters.clear()
                }
                rule.matches(trimmed) -> {
                    ensureBlank()
                    out += "---"
                    out += ""
                    counters.clear()
                }
                bullet.matches(line) -> {
                    val match = bullet.matchEntire(line)!!
                    val indent = expandIndent(match.groupValues[1])
                    out += "$indent- ${match.groupValues[2].trim()}"
                }
                numbered.matches(line) -> {
                    val match = numbered.matchEntire(line)!!
                    val indent = expandIndent(match.groupValues[1])
                    val level = indent.length
                    // Deeper levels restart when a shallower item appears.
                    counters.keys.filter { it > level }.forEach { counters.remove(it) }
                    val number = counters[level] ?: 1
                    counters[level] = number + 1
                    out += "$indent$number. ${match.groupValues[2].trim()}"
                }
                quote.matches(line) -> {
                    val content = quote.matchEntire(line)!!.groupValues[1].trim()
                    out += if (content.isEmpty()) ">" else "> $content"
                    counters.clear()
                }
                else -> {
                    out += line
                    counters.clear()
                }
            }
            i++
        }

        // Collapse runs of blank lines, trim the ends, single trailing newline.
        val collapsed = ArrayList<String>()
        for (line in out) {
            if (line.isBlank()) {
                if (collapsed.isNotEmpty() && collapsed.last().isNotBlank()) collapsed += ""
            } else {
                collapsed += line
            }
        }
        while (collapsed.isNotEmpty() && collapsed.last().isBlank()) {
            collapsed.removeAt(collapsed.lastIndex)
        }
        return if (collapsed.isEmpty()) "" else collapsed.joinToString("\n") + "\n"
    }

    private fun expandIndent(indent: String): String =
        indent.replace("\t", "  ")

    private fun isTableRow(trimmed: String): Boolean =
        trimmed.startsWith("|") && trimmed.endsWith("|") && trimmed.length > 1

    private fun cellsOf(row: String): List<String> =
        row.trim().removePrefix("|").removeSuffix("|")
            .split("|").map { it.trim() }

    private fun isSeparatorRow(trimmed: String): Boolean {
        if (!isTableRow(trimmed)) return false
        val cells = cellsOf(trimmed)
        return cells.isNotEmpty() && cells.all { separatorCell.matches(it) }
    }

    /** Pads every cell to its column width so the raw table lines up. */
    private fun formatTable(rows: List<String>): List<String> {
        val parsed = rows.map { cellsOf(it) }
        val columns = parsed.maxOf { it.size }
        val widths = IntArray(columns) { 3 }
        for ((index, row) in parsed.withIndex()) {
            if (index == 1) continue // separator row does not set widths
            for (column in 0 until columns) {
                val cell = row.getOrElse(column) { "" }
                if (cell.length > widths[column]) widths[column] = cell.length
            }
        }
        return parsed.mapIndexed { index, row ->
            val cells = (0 until columns).map { column ->
                val cell = row.getOrElse(column) { "" }
                if (index == 1) {
                    val left = if (cell.startsWith(":")) ":" else ""
                    val right = if (cell.endsWith(":") && cell.length > 1) ":" else ""
                    val dashes = "-".repeat(maxOf(1, widths[column] - left.length - right.length))
                    left + dashes + right
                } else {
                    cell.padEnd(widths[column])
                }
            }
            "| " + cells.joinToString(" | ") + " |"
        }
    }
}
