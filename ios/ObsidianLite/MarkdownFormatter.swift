import Foundation

/// Deterministic, idempotent Markdown tidy-up used by the Format button
/// and the "auto-format on save" toggle:
///
/// - exactly one space after heading `#`s and quote `>`s, blank line
///   around headings, tables, rules and fenced code;
/// - `*`/`+` bullets become `-`, ordered lists renumber from 1;
/// - table cells are padded to a common width, divider dashes match;
/// - runs of blank lines collapse to one, trailing whitespace is cut,
///   the file ends with a single newline.
/// Fenced code contents are left alone (apart from trailing whitespace).
enum MarkdownFormatter {

    static func format(_ markdown: String) -> String {
        let sourceLines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var output: [String] = []
        var index = 0
        var orderedCounters: [Int: Int] = [:]
        var inFence = false

        func ensureBlankLineBefore() {
            if let last = output.last, !last.isEmpty {
                output.append("")
            }
        }
        func appendBlockLine(_ line: String) {
            ensureBlankLineBefore()
            output.append(line)
            output.append("") // blank after; collapsed at the end if last
        }

        while index < sourceLines.count {
            let rawLine = sourceLines[index]
            let line = rtrim(rawLine)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code: pass through untouched.
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if inFence {
                    output.append(trimmed)
                    output.append("")
                    inFence = false
                } else {
                    ensureBlankLineBefore()
                    output.append(trimmed)
                    inFence = true
                }
                orderedCounters = [:]
                index += 1
                continue
            }
            if inFence {
                output.append(line)
                index += 1
                continue
            }

            if trimmed.isEmpty {
                if let last = output.last, !last.isEmpty {
                    output.append("")
                }
                orderedCounters = [:]
                index += 1
                continue
            }

            // Table: header row followed by a divider row.
            if trimmed.contains("|"), index + 1 < sourceLines.count,
               isTableDivider(sourceLines[index + 1]) {
                var rows: [[String]] = [splitRow(trimmed)]
                index += 2
                while index < sourceLines.count {
                    let rowLine = sourceLines[index]
                        .trimmingCharacters(in: .whitespaces)
                    guard rowLine.contains("|"), !rowLine.isEmpty else { break }
                    rows.append(splitRow(rowLine))
                    index += 1
                }
                ensureBlankLineBefore()
                output.append(contentsOf: renderTable(rows))
                output.append("")
                orderedCounters = [:]
                continue
            }

            // Heading: "#Title" and "#   Title" both become "# Title".
            if let heading = headingParts(trimmed) {
                appendBlockLine(String(repeating: "#", count: heading.level)
                                + " " + heading.text)
                orderedCounters = [:]
                index += 1
                continue
            }

            // Horizontal rule.
            if isRule(trimmed) {
                appendBlockLine("---")
                orderedCounters = [:]
                index += 1
                continue
            }

            // Blockquote: ">text" becomes "> text".
            if trimmed.hasPrefix(">") {
                let rest = trimmed.dropFirst()
                    .trimmingCharacters(in: .whitespaces)
                output.append(rest.isEmpty ? ">" : "> \(rest)")
                orderedCounters = [:]
                index += 1
                continue
            }

            // Lists, keeping indentation.
            let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
                .replacingOccurrences(of: "\t", with: "    ")
            if let bullet = bulletText(trimmed) {
                output.append("\(indent)- \(bullet)")
                orderedCounters = [:]
                index += 1
                continue
            }
            if let ordered = orderedText(trimmed) {
                let next = (orderedCounters[indent.count] ?? 0) + 1
                orderedCounters[indent.count] = next
                output.append("\(indent)\(next). \(ordered)")
                index += 1
                continue
            }

            output.append(line)
            orderedCounters = [:]
            index += 1
        }

        // Collapse blank runs, trim leading/trailing blanks, one final \n.
        var cleaned: [String] = []
        for line in output {
            if line.isEmpty, cleaned.last?.isEmpty == true { continue }
            cleaned.append(line)
        }
        while cleaned.first?.isEmpty == true { cleaned.removeFirst() }
        while cleaned.last?.isEmpty == true { cleaned.removeLast() }
        guard !cleaned.isEmpty else { return "" }
        return cleaned.joined(separator: "\n") + "\n"
    }

    // MARK: - Helpers

    private static func rtrim(_ line: String) -> String {
        var result = line
        while let last = result.last, last == " " || last == "\t" {
            result.removeLast()
        }
        return result
    }

    private static func headingParts(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        for character in line {
            if character == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level) else { return nil }
        let rest = line.dropFirst(level)
        // "#tag" with no space is still treated as a heading here, since
        // the user asked to format; a line of only #s is not.
        let text = rest.trimmingCharacters(in: .whitespaces)
        // "#5 things" is a numbered remark, not a heading.
        guard !text.isEmpty, text.first?.isLetter == true else { return nil }
        return (level, text)
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let first = compact.first,
              "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private static func bulletText(_ line: String) -> String? {
        guard let first = line.first, "-*+".contains(first),
              line.dropFirst().first == " " else { return nil }
        return String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
    }

    private static func orderedText(_ line: String) -> String? {
        let digits = line.prefix(while: { $0.isNumber })
        guard !digits.isEmpty else { return nil }
        let rest = line.dropFirst(digits.count)
        guard let marker = rest.first, marker == "." || marker == ")",
              rest.dropFirst().first == " " else { return nil }
        return String(rest.dropFirst(2)).trimmingCharacters(in: .whitespaces)
    }

    private static func splitRow(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") { text.removeLast() }
        return text.components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableDivider(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-") else { return false }
        let cells = splitRow(trimmed)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let core = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return core.count >= 3 && core.allSatisfy { $0 == "-" }
        }
    }

    private static func renderTable(_ rows: [[String]]) -> [String] {
        let columnCount = rows.map { $0.count }.max() ?? 0
        guard columnCount > 0 else { return [] }
        var widths = [Int](repeating: 3, count: columnCount)
        for row in rows {
            for column in 0..<columnCount where column < row.count {
                widths[column] = max(widths[column], row[column].count)
            }
        }
        func renderRow(_ row: [String]) -> String {
            var cells: [String] = []
            for column in 0..<columnCount {
                let cell = column < row.count ? row[column] : ""
                let padding = String(repeating: " ",
                                     count: widths[column] - cell.count)
                cells.append(" \(cell)\(padding) ")
            }
            return "|" + cells.joined(separator: "|") + "|"
        }
        var lines = [renderRow(rows[0])]
        let divider = widths.map { " " + String(repeating: "-", count: $0) + " " }
        lines.append("|" + divider.joined(separator: "|") + "|")
        for row in rows.dropFirst() {
            lines.append(renderRow(row))
        }
        return lines
    }
}
