import Foundation

/// Small self-contained LaTeX-to-Unicode converter for inline `$…$` and
/// block `$$…$$` math. No dependency and no web view: Greek letters and
/// common symbols become their Unicode characters, `^{…}` / `_{…}` become
/// real super/subscripts where Unicode has them, and `\frac`, `\sqrt`,
/// `\sum`, `\int` etc. render in a readable linear form, e.g.
/// `\frac{-b \pm \sqrt{b^2-4ac}}{2a}` → `(-b ± √(b²-4ac))/(2a)`.
enum LatexConverter {

    static func convert(_ latex: String) -> String {
        var parser = Parser(chars: Array(latex))
        let result = parser.parse(until: nil)
        // Collapse the runs of spaces that `\,`/`\;`/removed commands leave.
        var collapsed = ""
        var lastWasSpace = false
        for character in result {
            if character == " " {
                if lastWasSpace { continue }
                lastWasSpace = true
            } else if character != "\n" {
                lastWasSpace = false
            }
            collapsed.append(character)
        }
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Symbol tables

    private static let symbols: [String: String] = [
        // Greek, lower case
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ",
        "epsilon": "ε", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ", "pi": "π",
        "rho": "ρ", "sigma": "σ", "tau": "τ", "upsilon": "υ",
        "phi": "φ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        // Greek, upper case
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ",
        "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ",
        "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // Operators and relations
        "infty": "∞", "leq": "≤", "le": "≤", "geq": "≥", "ge": "≥",
        "neq": "≠", "ne": "≠", "pm": "±", "mp": "∓", "times": "×",
        "div": "÷", "cdot": "·", "ast": "∗", "star": "⋆",
        "approx": "≈", "equiv": "≡", "cong": "≅", "sim": "∼",
        "simeq": "≃", "propto": "∝", "ll": "≪", "gg": "≫",
        "subset": "⊂", "supset": "⊃", "subseteq": "⊆", "supseteq": "⊇",
        "in": "∈", "notin": "∉", "ni": "∋", "cup": "∪", "cap": "∩",
        "emptyset": "∅", "varnothing": "∅", "forall": "∀", "exists": "∃",
        "nexists": "∄", "neg": "¬", "land": "∧", "lor": "∨",
        "oplus": "⊕", "otimes": "⊗", "odot": "⊙", "perp": "⊥",
        "parallel": "∥", "angle": "∠", "triangle": "△",
        "partial": "∂", "nabla": "∇", "sum": "∑", "prod": "∏",
        "coprod": "∐", "int": "∫", "iint": "∬", "oint": "∮",
        "lim": "lim", "to": "→", "rightarrow": "→", "leftarrow": "←",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔",
        "leftrightarrow": "↔", "mapsto": "↦", "uparrow": "↑",
        "downarrow": "↓", "ldots": "…", "cdots": "⋯", "dots": "…",
        "prime": "′", "degree": "°", "circ": "∘", "bullet": "•",
        "hbar": "ℏ", "ell": "ℓ", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ",
        "mathbb{R}": "ℝ", "mathbb{Z}": "ℤ", "mathbb{N}": "ℕ",
        "mathbb{Q}": "ℚ", "mathbb{C}": "ℂ",
        // Named functions stay as words.
        "sin": "sin", "cos": "cos", "tan": "tan", "sec": "sec",
        "csc": "csc", "cot": "cot", "arcsin": "arcsin", "arccos": "arccos",
        "arctan": "arctan", "sinh": "sinh", "cosh": "cosh", "tanh": "tanh",
        "log": "log", "ln": "ln", "exp": "exp", "min": "min",
        "max": "max", "sup": "sup", "inf": "inf", "det": "det",
        "gcd": "gcd", "mod": "mod",
    ]

    /// Commands whose `{…}` argument is kept as plain text.
    private static let unwrapCommands: Set<String> = [
        "text", "textbf", "textit", "textrm", "textsf", "texttt",
        "mathrm", "mathbf", "mathit", "mathsf", "mathtt", "mathcal",
        "boldsymbol", "operatorname", "boxed", "overline", "underline",
        "hat", "bar", "vec", "dot", "ddot", "tilde", "check", "breve",
        "acute", "grave", "mathring", "widehat", "widetilde",
    ]

    private static let superscriptMap: [Character: Character] = [
        "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵",
        "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹", "+": "⁺", "-": "⁻",
        "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ", "i": "ⁱ", "x": "ˣ",
        "y": "ʸ", "a": "ᵃ", "b": "ᵇ", "c": "ᶜ", "d": "ᵈ", "e": "ᵉ",
        "f": "ᶠ", "g": "ᵍ", "h": "ʰ", "j": "ʲ", "k": "ᵏ", "l": "ˡ",
        "m": "ᵐ", "o": "ᵒ", "p": "ᵖ", "r": "ʳ", "s": "ˢ", "t": "ᵗ",
        "u": "ᵘ", "v": "ᵛ", "w": "ʷ", " ": " ",
    ]

    private static let subscriptMap: [Character: Character] = [
        "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄", "5": "₅",
        "6": "₆", "7": "₇", "8": "₈", "9": "₉", "+": "₊", "-": "₋",
        "=": "₌", "(": "₍", ")": "₎", "a": "ₐ", "e": "ₑ", "h": "ₕ",
        "i": "ᵢ", "j": "ⱼ", "k": "ₖ", "l": "ₗ", "m": "ₘ", "n": "ₙ",
        "o": "ₒ", "p": "ₚ", "r": "ᵣ", "s": "ₛ", "t": "ₜ", "u": "ᵤ",
        "v": "ᵥ", "x": "ₓ", " ": " ",
    ]

    // MARK: - Parser

    private struct Parser {
        let chars: [Character]
        var index = 0

        /// Parses until `terminator` (consumed) or the end of input.
        mutating func parse(until terminator: Character?) -> String {
            var output = ""
            while index < chars.count {
                let character = chars[index]
                if let terminator, character == terminator {
                    index += 1
                    return output
                }
                switch character {
                case "\\":
                    output += parseCommand()
                case "^":
                    index += 1
                    output += script(map: superscriptMap, fallbackPrefix: "^")
                case "_":
                    index += 1
                    output += script(map: subscriptMap, fallbackPrefix: "_")
                case "{":
                    index += 1
                    output += parse(until: "}")
                case "}":
                    index += 1 // stray close brace: drop it
                case "~":
                    index += 1
                    output += " "
                case "&":
                    index += 1
                    output += " "
                default:
                    output.append(character)
                    index += 1
                }
            }
            return output
        }

        /// The argument after `^`/`_`: a `{group}` or a single token,
        /// converted to super/subscript characters when possible.
        private mutating func script(map: [Character: Character],
                                     fallbackPrefix: String) -> String {
            skipSpaces()
            let raw: String
            if index < chars.count, chars[index] == "{" {
                index += 1
                raw = parse(until: "}")
            } else if index < chars.count, chars[index] == "\\" {
                raw = parseCommand()
            } else if index < chars.count {
                raw = String(chars[index])
                index += 1
            } else {
                return fallbackPrefix
            }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            var converted = ""
            for character in trimmed {
                guard let mapped = map[character] else {
                    // No Unicode form for this script: keep it readable.
                    return "\(fallbackPrefix)(\(trimmed))"
                }
                converted.append(mapped)
            }
            return converted
        }

        /// A required `{…}` argument (or a single token) as converted text.
        private mutating func argument() -> String {
            skipSpaces()
            guard index < chars.count else { return "" }
            if chars[index] == "{" {
                index += 1
                return parse(until: "}")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if chars[index] == "\\" { return parseCommand() }
            let single = String(chars[index])
            index += 1
            return single
        }

        private mutating func optionalArgument() -> String? {
            skipSpaces()
            guard index < chars.count, chars[index] == "[" else { return nil }
            index += 1
            return parse(until: "]")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private mutating func skipSpaces() {
            while index < chars.count, chars[index] == " " { index += 1 }
        }

        private mutating func parseCommand() -> String {
            // chars[index] is the backslash.
            index += 1
            guard index < chars.count else { return "" }
            let first = chars[index]

            // Single-character commands: \, \; \: \  \\ \{ \} \% \$ \& \# \_
            if !first.isLetter {
                index += 1
                switch first {
                case ",", ";", ":", " ": return " "
                case "\\": return "\n"
                case "!", "/": return ""
                default: return String(first)
                }
            }

            var name = ""
            while index < chars.count, chars[index].isLetter {
                name.append(chars[index])
                index += 1
            }
            // A star suffix (\section*) is not part of the name.
            if index < chars.count, chars[index] == "*" { index += 1 }

            switch name {
            case "frac", "dfrac", "tfrac", "cfrac":
                let numerator = argument()
                let denominator = argument()
                return "(\(numerator))/(\(denominator))"
            case "binom":
                let top = argument()
                let bottom = argument()
                return "C(\(top), \(bottom))"
            case "sqrt":
                if let degree = optionalArgument(), !degree.isEmpty {
                    var prefix = ""
                    for character in degree {
                        prefix.append(superscriptMap[character] ?? character)
                    }
                    return "\(prefix)√(\(argument()))"
                }
                return "√(\(argument()))"
            case "begin", "end":
                _ = argument() // environment name, e.g. {cases}
                return ""
            case "left", "right", "big", "Big", "bigg", "Bigg",
                 "bigl", "bigr", "Bigl", "Bigr", "displaystyle",
                 "textstyle", "limits", "nolimits", "quad", "qquad",
                 "hline", "cr", "nonumber", "label", "tag":
                if name == "quad" || name == "qquad" { return " " }
                if name == "label" || name == "tag" { _ = argument() }
                // \left( keeps the delimiter that follows.
                return ""
            case "mathbb", "mathfrak", "mathscr":
                let inner = argument()
                if let known = symbols["\(name){\(inner)}"] { return known }
                return inner
            default:
                if unwrapCommands.contains(name) {
                    return argument()
                }
                if let symbol = symbols[name] {
                    // Word-like symbols (sin, lim…) read better spaced.
                    if symbol.allSatisfy({ $0.isLetter }), symbol.count > 1 {
                        return " \(symbol) "
                    }
                    return symbol
                }
                // Unknown command: drop the name, keep any {argument}.
                skipSpaces()
                if index < chars.count, chars[index] == "{" {
                    return argument()
                }
                return ""
            }
        }
    }
}
