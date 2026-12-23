package com.kimisyl.obsidianlite

/**
 * Dependency-free LaTeX -> styled Unicode conversion for preview rendering.
 *
 * This is deliberately not a TeX engine: it covers the maths a student note
 * actually contains (Greek letters, fractions, roots, sums/integrals,
 * super/subscripts, common relations) and degrades gracefully — unknown
 * commands lose their backslash instead of breaking the line.
 */
object Latex {

    private val commands: Map<String, String> = mapOf(
        // Greek, lower case
        "alpha" to "α", "beta" to "β", "gamma" to "γ", "delta" to "δ",
        "epsilon" to "ε", "varepsilon" to "ε", "zeta" to "ζ", "eta" to "η",
        "theta" to "θ", "vartheta" to "ϑ", "iota" to "ι", "kappa" to "κ",
        "lambda" to "λ", "mu" to "μ", "nu" to "ν", "xi" to "ξ",
        "pi" to "π", "rho" to "ρ", "sigma" to "σ", "tau" to "τ",
        "upsilon" to "υ", "phi" to "φ", "varphi" to "φ", "chi" to "χ",
        "psi" to "ψ", "omega" to "ω",
        // Greek, upper case
        "Gamma" to "Γ", "Delta" to "Δ", "Theta" to "Θ", "Lambda" to "Λ",
        "Xi" to "Ξ", "Pi" to "Π", "Sigma" to "Σ", "Upsilon" to "Υ",
        "Phi" to "Φ", "Psi" to "Ψ", "Omega" to "Ω",
        // Operators and relations
        "sum" to "∑", "prod" to "∏", "int" to "∫", "iint" to "∬",
        "oint" to "∮", "infty" to "∞", "partial" to "∂", "nabla" to "∇",
        "leq" to "≤", "le" to "≤", "geq" to "≥", "ge" to "≥",
        "neq" to "≠", "ne" to "≠", "approx" to "≈", "equiv" to "≡",
        "sim" to "∼", "propto" to "∝", "times" to "×", "div" to "÷",
        "cdot" to "·", "pm" to "±", "mp" to "∓", "ast" to "∗",
        "circ" to "∘", "degree" to "°", "prime" to "′",
        "to" to "→", "rightarrow" to "→", "leftarrow" to "←",
        "Rightarrow" to "⇒", "Leftarrow" to "⇐", "Leftrightarrow" to "⇔",
        "leftrightarrow" to "↔", "mapsto" to "↦", "implies" to "⟹",
        "in" to "∈", "notin" to "∉", "subset" to "⊂", "subseteq" to "⊆",
        "supset" to "⊃", "cup" to "∪", "cap" to "∩", "emptyset" to "∅",
        "forall" to "∀", "exists" to "∃", "neg" to "¬",
        "land" to "∧", "lor" to "∨", "angle" to "∠", "perp" to "⊥",
        "parallel" to "∥", "triangle" to "△", "therefore" to "∴",
        "because" to "∵", "ldots" to "…", "cdots" to "⋯", "dots" to "…",
        "ell" to "ℓ", "hbar" to "ℏ", "Re" to "ℜ", "Im" to "ℑ",
        "aleph" to "ℵ", "varnothing" to "∅",
        "lim" to "lim", "log" to "log", "ln" to "ln",
        "sin" to "sin", "cos" to "cos", "tan" to "tan", "exp" to "exp",
        "min" to "min", "max" to "max", "det" to "det",
        "left" to "", "right" to "", "big" to "", "Big" to "",
        "bigg" to "", "Bigg" to "", "displaystyle" to "",
        "quad" to "  ", "qquad" to "    ", "text" to "", "mathrm" to "",
        "mathbf" to "", "mathit" to "", "mathbb" to "", "mathcal" to "",
        "overline" to "", "underline" to "", "hat" to "", "vec" to "",
        "bar" to "", "tilde" to "", "dot" to "",
    )

    private val superscript: Map<Char, Char> = mapOf(
        '0' to '⁰', '1' to '¹', '2' to '²', '3' to '³', '4' to '⁴',
        '5' to '⁵', '6' to '⁶', '7' to '⁷', '8' to '⁸', '9' to '⁹',
        '+' to '⁺', '-' to '⁻', '=' to '⁼', '(' to '⁽', ')' to '⁾',
        'a' to 'ᵃ', 'b' to 'ᵇ', 'c' to 'ᶜ', 'd' to 'ᵈ', 'e' to 'ᵉ',
        'f' to 'ᶠ', 'g' to 'ᵍ', 'h' to 'ʰ', 'i' to 'ⁱ', 'j' to 'ʲ',
        'k' to 'ᵏ', 'l' to 'ˡ', 'm' to 'ᵐ', 'n' to 'ⁿ', 'o' to 'ᵒ',
        'p' to 'ᵖ', 'r' to 'ʳ', 's' to 'ˢ', 't' to 'ᵗ', 'u' to 'ᵘ',
        'v' to 'ᵛ', 'w' to 'ʷ', 'x' to 'ˣ', 'y' to 'ʸ', 'z' to 'ᶻ',
        '\'' to '′',
    )

    private val subscript: Map<Char, Char> = mapOf(
        '0' to '₀', '1' to '₁', '2' to '₂', '3' to '₃', '4' to '₄',
        '5' to '₅', '6' to '₆', '7' to '₇', '8' to '₈', '9' to '₉',
        '+' to '₊', '-' to '₋', '=' to '₌', '(' to '₍', ')' to '₎',
        'a' to 'ₐ', 'e' to 'ₑ', 'h' to 'ₕ', 'i' to 'ᵢ', 'j' to 'ⱼ',
        'k' to 'ₖ', 'l' to 'ₗ', 'm' to 'ₘ', 'n' to 'ₙ', 'o' to 'ₒ',
        'p' to 'ₚ', 'r' to 'ᵣ', 's' to 'ₛ', 't' to 'ₜ', 'u' to 'ᵤ',
        'v' to 'ᵥ', 'x' to 'ₓ',
    )

    /** Converts one LaTeX fragment (without the surrounding $ signs). */
    fun toUnicode(input: String): String {
        var s = input.trim()
        // Environments: keep the contents, drop the wrapper and alignment marks.
        s = s.replace(Regex("""\\begin\{[^}]*}"""), " ")
        s = s.replace(Regex("""\\end\{[^}]*}"""), " ")
        s = s.replace("\\\\", "\n")
        s = s.replace("&", " ")
        s = expandFractionsAndRoots(s)
        s = replaceCommands(s)
        s = applyScripts(s)
        // Any braces left were grouping only.
        s = s.replace("{", "").replace("}", "")
        // Tidy spacing introduced by removed commands, keep line breaks.
        s = s.lines().joinToString("\n") { line ->
            line.replace(Regex("""[ \t]{2,}"""), " ").trim()
        }
        return s.trim()
    }

    /** Handles \frac{a}{b}, \sqrt{x}, \sqrt[n]{x} and \text{...} recursively. */
    private fun expandFractionsAndRoots(s: String): String {
        val out = StringBuilder()
        var i = 0
        while (i < s.length) {
            val command = listOf("\\dfrac", "\\tfrac", "\\frac", "\\sqrt", "\\text", "\\mathrm", "\\mathbf", "\\mathit", "\\mathbb", "\\mathcal", "\\overline", "\\underline", "\\hat", "\\vec", "\\bar", "\\tilde")
                .firstOrNull { s.startsWith(it, i) }
            if (command == null) {
                out.append(s[i])
                i++
                continue
            }
            var j = i + command.length
            // Optional root index: \sqrt[3]{x}
            var rootIndex: String? = null
            if (command == "\\sqrt" && j < s.length && s[j] == '[') {
                val close = s.indexOf(']', j)
                if (close > j) {
                    rootIndex = s.substring(j + 1, close)
                    j = close + 1
                }
            }
            while (j < s.length && s[j] == ' ') j++
            if (j >= s.length || s[j] != '{') {
                // Not actually a braced command; emit it for the command pass.
                out.append(command)
                i += command.length
                continue
            }
            val (first, afterFirst) = readGroup(s, j)
            when {
                command.endsWith("frac") -> {
                    var k = afterFirst
                    while (k < s.length && s[k] == ' ') k++
                    if (k < s.length && s[k] == '{') {
                        val (second, afterSecond) = readGroup(s, k)
                        val numerator = toUnicode(first)
                        val denominator = toUnicode(second)
                        out.append(
                            if (numerator.length <= 2 && denominator.length <= 2) {
                                "$numerator⁄$denominator"
                            } else {
                                "($numerator)⁄($denominator)"
                            },
                        )
                        i = afterSecond
                    } else {
                        out.append(toUnicode(first))
                        i = afterFirst
                    }
                }
                command == "\\sqrt" -> {
                    val index = rootIndex?.let { toUnicode(it) }
                    val prefix = if (index.isNullOrBlank() || index == "2") {
                        "√"
                    } else {
                        index.map { superscript[it] ?: it }.joinToString("") + "√"
                    }
                    out.append(prefix).append("(").append(toUnicode(first)).append(")")
                    i = afterFirst
                }
                else -> {
                    // \text{...} and friends: keep the words as they are.
                    out.append(first)
                    i = afterFirst
                }
            }
        }
        return out.toString()
    }

    /** Reads a balanced {...} group starting at [start]; returns content + index past '}'. */
    private fun readGroup(s: String, start: Int): Pair<String, Int> {
        var depth = 0
        var i = start
        while (i < s.length) {
            when (s[i]) {
                '{' -> depth++
                '}' -> {
                    depth--
                    if (depth == 0) return s.substring(start + 1, i) to (i + 1)
                }
            }
            i++
        }
        return s.substring(start + 1) to s.length
    }

    private fun replaceCommands(s: String): String {
        val out = StringBuilder()
        var i = 0
        while (i < s.length) {
            val c = s[i]
            if (c != '\\') {
                out.append(c)
                i++
                continue
            }
            // Spacing / escaped punctuation commands.
            if (i + 1 < s.length && s[i + 1] in ",;:! %$#&_") {
                if (s[i + 1] in ",;:") out.append(' ')
                else if (s[i + 1] != '!') out.append(s[i + 1])
                i += 2
                continue
            }
            var j = i + 1
            while (j < s.length && s[j].isLetter()) j++
            if (j == i + 1) {
                i++
                continue
            }
            val name = s.substring(i + 1, j)
            out.append(commands[name] ?: name)
            i = j
            // TeX eats one space after a command word.
            if (i < s.length && s[i] == ' ' && commands[name]?.isNotEmpty() == true) i++
        }
        return out.toString()
    }

    /** Turns x^2, x^{10}, a_i, a_{n+1} into Unicode super/subscripts. */
    private fun applyScripts(s: String): String {
        val out = StringBuilder()
        var i = 0
        while (i < s.length) {
            val c = s[i]
            if ((c == '^' || c == '_') && i + 1 < s.length) {
                val table = if (c == '^') superscript else subscript
                if (s[i + 1] == '{') {
                    val (group, after) = readGroup(s, i + 1)
                    val converted = toUnicode(group)
                    if (converted.isNotEmpty() && converted.all { it in table || it == ' ' }) {
                        out.append(converted.map { table[it] ?: it }.joinToString(""))
                    } else if (converted.isNotEmpty()) {
                        out.append(c).append("(").append(converted).append(")")
                    }
                    i = after
                    continue
                }
                val next = s[i + 1]
                val mapped = table[next]
                if (mapped != null) {
                    out.append(mapped)
                    i += 2
                    continue
                }
            }
            out.append(c)
            i++
        }
        return out.toString()
    }
}
