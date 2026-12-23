import SwiftUI
import UIKit

/// One styled inline run. `noteID` set means an auto-link to that note
/// (tapping it explains the concept); `url` set means an ordinary
/// `[label](https://…)` link.
struct InlineRun: Hashable {
    var text: String
    var bold = false
    var italic = false
    var code = false
    /// Converted LaTeX: rendered serif italic, never auto-linked.
    var latex = false
    var url: URL?
    var noteID: UUID?
}

enum MarkdownBlock: Hashable {
    case heading(level: Int, runs: [InlineRun])
    case paragraph([InlineRun])
    case bullet([InlineRun])
    case ordered(index: Int, runs: [InlineRun])
    case quote([InlineRun])
    case code(String)
    case table(headers: [[InlineRun]], rows: [[[InlineRun]]])
    case image(alt: String, path: String)
    /// Block LaTeX, already converted to Unicode by `LatexConverter`.
    case latex(String)
    case rule
}

/// Simple Markdown renderer — the SwiftUI counterpart of `renderMarkdown`
/// in `web/app.js`: headings, bold/italic, inline + fenced code, lists,
/// blockquotes, tables, rules and links, with auto-links woven into plain
/// text (first occurrence per concept, never inside code).
struct MarkdownView: View {
    let note: Note
    let notes: [Note]
    /// Reader font, shared with the inline editor (see NoteFontFamily).
    var fontFamily: NoteFontFamily = .system
    var fontSize: Double = 17
    /// Called when an auto-linked concept is tapped: (concept text, target).
    var onAutoLink: (String, Note) -> Void = { _, _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "obsidianlite",
                  let idText = url.pathComponents.last,
                  let id = UUID(uuidString: idText),
                  let target = notes.first(where: { $0.id == id })
            else { return .systemAction }
            let concept = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "concept" })?.value
                ?? target.title
            onAutoLink(concept, target)
            return .handled
        })
    }

    private var blocks: [MarkdownBlock] {
        var parser = MarkdownParser(note: note, notes: notes)
        return parser.parse(note.body)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let runs):
            Text(attributed(runs, size: headingSize(level), weight: .bold))
                .textSelection(.enabled)
                .padding(.top, level <= 2 ? 6 : 2)
        case .paragraph(let runs):
            Text(attributed(runs, size: fontSize))
                .textSelection(.enabled)
        case .bullet(let runs):
            HStack(alignment: .top, spacing: 8) {
                Text("•").foregroundStyle(.secondary)
                Text(attributed(runs, size: fontSize)).textSelection(.enabled)
            }
            .padding(.leading, 4)
        case .ordered(let index, let runs):
            HStack(alignment: .top, spacing: 8) {
                Text("\(index).").foregroundStyle(.secondary)
                Text(attributed(runs, size: fontSize)).textSelection(.enabled)
            }
            .padding(.leading, 4)
        case .quote(let runs):
            HStack(alignment: .top, spacing: 10) {
                Rectangle().fill(Color.accentColor.opacity(0.6)).frame(width: 3)
                Text(attributed(runs, size: fontSize))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        case .code(let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: max(fontSize - 2, 11),
                                  design: .monospaced))
                    .textSelection(.enabled)
                    .padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        case .table(let headers, let rows):
            VStack(alignment: .leading, spacing: 6) {
                tableRow(headers, isHeader: true)
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    tableRow(row, isHeader: false)
                }
            }
            .padding(10)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        case .image(let alt, let path):
            imageBlock(alt: alt, path: path)
        case .latex(let converted):
            Text(converted)
                .font(.system(size: fontSize + 2, design: .serif).italic())
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 6)
        case .rule:
            Divider()
        }
    }

    @ViewBuilder
    private func imageBlock(alt: String, path: String) -> some View {
        if let image = ImageStore.image(forMarkdownPath: path) {
            VStack(alignment: .leading, spacing: 4) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                if !alt.isEmpty {
                    Text(alt)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Label(alt.isEmpty ? path : alt, systemImage: "photo")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private func tableRow(_ cells: [[InlineRun]], isHeader: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                Text(attributed(cell, size: max(fontSize - 1, 12),
                                weight: isHeader ? .bold : .regular))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func headingSize(_ level: Int) -> Double {
        switch level {
        case 1: return fontSize + 11
        case 2: return fontSize + 7
        case 3: return fontSize + 4
        default: return fontSize + 1
        }
    }

    private func attributed(_ runs: [InlineRun],
                            size: Double,
                            weight: Font.Weight = .regular) -> AttributedString {
        var result = AttributedString()
        for run in runs {
            var piece = AttributedString(run.text)
            var font: Font
            if run.code {
                font = .system(size: max(size - 1, 11), design: .monospaced)
            } else if run.latex {
                font = .system(size: size, design: .serif).italic()
            } else {
                font = fontFamily.font(size: size, weight: weight)
            }
            if run.bold { font = font.bold() }
            if run.italic && !run.latex { font = font.italic() }
            piece.font = font
            if run.code {
                piece.backgroundColor = Color.secondary.opacity(0.15)
            }
            if let noteID = run.noteID {
                piece.foregroundColor = .accentColor
                piece.underlineStyle = .single
                piece.link = Self.explainURL(noteID: noteID, concept: run.text)
            } else if let url = run.url {
                piece.foregroundColor = .accentColor
                piece.link = url
            }
            result += piece
        }
        return result
    }

    static func explainURL(noteID: UUID, concept: String) -> URL? {
        var components = URLComponents()
        components.scheme = "obsidianlite"
        components.host = "explain"
        components.path = "/\(noteID.uuidString)"
        components.queryItems = [URLQueryItem(name: "concept", value: concept)]
        return components.url
    }
}

// MARK: - Parser

/// Line-based block parser + recursive inline parser. One parser instance
/// per note render, so `linkedIDs` enforces first-occurrence linking across
/// the whole note in reading order.
struct MarkdownParser {
    private let terms: [AutoLinkTerm]
    private var linkedIDs = Set<UUID>()

    init(note: Note, notes: [Note]) {
        self.terms = AutoLink.terms(for: note, among: notes)
    }

    mutating func parse(_ body: String) -> [MarkdownBlock] {
        let lines = body
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var index = 0

        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty { index += 1; continue }

            if trimmed.hasPrefix("```") {
                var code: [String] = []
                index += 1
                while index < lines.count,
                      !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                index += 1 // closing fence (or past the end)
                blocks.append(.code(code.joined(separator: "\n")))
                continue
            }

            // Block LaTeX: $$ … $$ on one line or spanning lines,
            // and \\[ … \\] .
            if trimmed.hasPrefix("$$") || trimmed.hasPrefix("\\[") {
                let closer = trimmed.hasPrefix("$$") ? "$$" : "\\]"
                var latexLines: [String] = []
                let firstLine = String(trimmed.dropFirst(2))
                if firstLine.hasSuffix(closer), firstLine.count > 2 {
                    latexLines.append(String(firstLine.dropLast(2)))
                    index += 1
                } else {
                    if !firstLine.isEmpty { latexLines.append(firstLine) }
                    index += 1
                    while index < lines.count {
                        let candidate = lines[index]
                            .trimmingCharacters(in: .whitespaces)
                        index += 1
                        if candidate.hasSuffix(closer) {
                            let tail = String(candidate.dropLast(2))
                            if !tail.isEmpty { latexLines.append(tail) }
                            break
                        }
                        latexLines.append(lines[index - 1])
                    }
                }
                blocks.append(.latex(LatexConverter.convert(
                    latexLines.joined(separator: "\n"))))
                continue
            }

            // A standalone image line: ![alt](Images/name.jpg)
            if let image = imageParts(trimmed) {
                blocks.append(.image(alt: image.alt, path: image.path))
                index += 1
                continue
            }

            if let heading = headingParts(trimmed) {
                blocks.append(.heading(level: heading.level,
                                       runs: inline(heading.text)))
                index += 1
                continue
            }

            if isRule(trimmed) {
                blocks.append(.rule)
                index += 1
                continue
            }

            if trimmed.contains("|"), index + 1 < lines.count,
               isTableDivider(lines[index + 1]) {
                let headers = splitTableRow(line).map { inline($0) }
                index += 2
                var rows: [[[InlineRun]]] = []
                while index < lines.count,
                      lines[index].contains("|"),
                      !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    rows.append(splitTableRow(lines[index]).map { inline($0) })
                    index += 1
                }
                blocks.append(.table(headers: headers, rows: rows))
                continue
            }

            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while index < lines.count {
                    let candidate = lines[index].trimmingCharacters(in: .whitespaces)
                    guard candidate.hasPrefix(">") else { break }
                    quoteLines.append(String(candidate.dropFirst())
                        .trimmingCharacters(in: .whitespaces))
                    index += 1
                }
                var runs = inline(quoteLines.joined(separator: " "))
                for position in runs.indices { runs[position].italic = true }
                blocks.append(.quote(runs))
                continue
            }

            if let item = listItem(trimmed) {
                switch item {
                case .bullet(let text):
                    blocks.append(.bullet(inline(text)))
                case .ordered(let number, let text):
                    blocks.append(.ordered(index: number, runs: inline(text)))
                }
                index += 1
                continue
            }

            // Paragraph: gather until a blank line or another block starts.
            var paragraph = [trimmed]
            index += 1
            while index < lines.count {
                let next = lines[index].trimmingCharacters(in: .whitespaces)
                if next.isEmpty || next.hasPrefix("```") || next.hasPrefix(">")
                    || next.hasPrefix("$$") || imageParts(next) != nil
                    || headingParts(next) != nil || listItem(next) != nil
                    || isRule(next) {
                    break
                }
                paragraph.append(next)
                index += 1
            }
            blocks.append(.paragraph(inline(paragraph.joined(separator: " "))))
        }
        return blocks
    }

    // MARK: Block helpers

    private func headingParts(_ line: String) -> (level: Int, text: String)? {
        var level = 0
        for character in line {
            if character == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level) else { return nil }
        let rest = line.dropFirst(level)
        guard rest.first == " " else { return nil }
        return (level, rest.trimmingCharacters(in: .whitespaces))
    }

    private func imageParts(_ line: String) -> (alt: String, path: String)? {
        guard line.hasPrefix("!["), line.hasSuffix(")"),
              let middle = line.range(of: "](") else { return nil }
        let alt = String(line[line.index(line.startIndex, offsetBy: 2)
                              ..<middle.lowerBound])
        let path = String(line[middle.upperBound
                               ..<line.index(before: line.endIndex)])
            .trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty, !path.contains(" ") else { return nil }
        return (alt, path)
    }

    private func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3, let first = compact.first,
              "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    private enum ListItem {
        case bullet(String)
        case ordered(Int, String)
    }

    private func listItem(_ line: String) -> ListItem? {
        if let first = line.first, "-*+".contains(first),
           line.dropFirst().first == " " {
            return .bullet(String(line.dropFirst(2))
                .trimmingCharacters(in: .whitespaces))
        }
        let digits = line.prefix(while: { $0.isNumber })
        if !digits.isEmpty {
            let rest = line.dropFirst(digits.count)
            if let marker = rest.first, marker == "." || marker == ")",
               rest.dropFirst().first == " ", let number = Int(digits) {
                return .ordered(number, String(rest.dropFirst(2))
                    .trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    private func splitTableRow(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") { text.removeLast() }
        return text.components(separatedBy: "|")
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private func isTableDivider(_ line: String) -> Bool {
        let cells = splitTableRow(line)
        guard cells.count >= 1, line.contains("-") else { return false }
        return cells.allSatisfy { cell in
            let core = cell.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            return core.count >= 3 && core.allSatisfy { $0 == "-" }
        }
    }

    // MARK: Inline parsing

    /// Parses `**bold**`, `__bold__`, `*italic*`, `_italic_`, `` `code` ``
    /// and `[label](url)`; plain chunks go through the auto-linker.
    /// Code spans and link labels are protected: they never auto-link.
    mutating func inline(_ text: String,
                         bold: Bool = false,
                         italic: Bool = false) -> [InlineRun] {
        let chars = Array(text)
        var runs: [InlineRun] = []
        var buffer = ""
        var index = 0

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            for annotated in AutoLink.annotate(buffer, terms: terms,
                                               linkedIDs: &linkedIDs) {
                runs.append(InlineRun(text: annotated.text, bold: bold,
                                      italic: italic, noteID: annotated.noteID))
            }
            buffer = ""
        }
        func startsWith(_ marker: String, at position: Int) -> Bool {
            let markerChars = Array(marker)
            guard position + markerChars.count <= chars.count else { return false }
            return Array(chars[position..<(position + markerChars.count)]) == markerChars
        }
        func find(_ marker: String, from position: Int) -> Int? {
            var cursor = position
            while cursor < chars.count {
                if startsWith(marker, at: cursor) { return cursor }
                cursor += 1
            }
            return nil
        }

        while index < chars.count {
            // Inline LaTeX $…$, $$…$$ and \\(…\\): converted to Unicode,
            // protected from auto-linking. A lone $ (a price) stays text:
            // the opener may not be followed by a space, the closer may
            // not be preceded by one.
            if chars[index] == "$" {
                let isDouble = startsWith("$$", at: index)
                let marker = isDouble ? "$$" : "$"
                let contentStart = index + marker.count
                if contentStart < chars.count, chars[contentStart] != " ",
                   let close = find(marker, from: contentStart),
                   close > contentStart, chars[close - 1] != " " {
                    flushBuffer()
                    let raw = String(chars[contentStart..<close])
                    runs.append(InlineRun(
                        text: LatexConverter.convert(raw),
                        bold: bold, italic: true, latex: true))
                    index = close + marker.count
                    continue
                }
            }
            if startsWith("\\(", at: index),
               let close = find("\\)", from: index + 2), close > index + 2 {
                flushBuffer()
                let raw = String(chars[(index + 2)..<close])
                runs.append(InlineRun(
                    text: LatexConverter.convert(raw),
                    bold: bold, italic: true, latex: true))
                index = close + 2
                continue
            }
            // Inline image inside a paragraph: a labelled placeholder
            // (standalone image lines render the real image as a block).
            if startsWith("![", at: index),
               let labelEnd = find("](", from: index + 2),
               let pathEnd = find(")", from: labelEnd + 2) {
                flushBuffer()
                let alt = String(chars[(index + 2)..<labelEnd])
                runs.append(InlineRun(
                    text: alt.isEmpty ? "[image]" : "[image: \(alt)]",
                    bold: bold, italic: true))
                index = pathEnd + 1
                continue
            }
            // Inline code — protected from auto-linking.
            if chars[index] == "`", let close = find("`", from: index + 1),
               close > index + 1 {
                flushBuffer()
                runs.append(InlineRun(
                    text: String(chars[(index + 1)..<close]),
                    bold: bold, italic: italic, code: true))
                index = close + 1
                continue
            }
            // Bold.
            if startsWith("**", at: index) || startsWith("__", at: index) {
                let marker = String(chars[index..<(index + 2)])
                if let close = find(marker, from: index + 2), close > index + 2 {
                    flushBuffer()
                    runs += inline(String(chars[(index + 2)..<close]),
                                   bold: true, italic: italic)
                    index = close + 2
                    continue
                }
            }
            // Italic with *…*.
            if chars[index] == "*", !startsWith("**", at: index),
               let close = find("*", from: index + 1), close > index + 1 {
                flushBuffer()
                runs += inline(String(chars[(index + 1)..<close]),
                               bold: bold, italic: true)
                index = close + 1
                continue
            }
            // Italic with _…_, only at word boundaries (snake_case is safe).
            if chars[index] == "_",
               index == 0 || !(chars[index - 1].isLetter || chars[index - 1].isNumber),
               let close = find("_", from: index + 1), close > index + 1,
               close + 1 >= chars.count
                || !(chars[close + 1].isLetter || chars[close + 1].isNumber) {
                flushBuffer()
                runs += inline(String(chars[(index + 1)..<close]),
                               bold: bold, italic: true)
                index = close + 1
                continue
            }
            // [label](url) — label is protected from auto-linking.
            if chars[index] == "[",
               let labelEnd = find("](", from: index + 1),
               let urlEnd = find(")", from: labelEnd + 2) {
                let label = String(chars[(index + 1)..<labelEnd])
                let urlText = String(chars[(labelEnd + 2)..<urlEnd])
                if let url = URL(string: urlText),
                   ["http", "https", "mailto"].contains(url.scheme ?? "") {
                    flushBuffer()
                    runs.append(InlineRun(text: label, bold: bold,
                                          italic: italic, url: url))
                    index = urlEnd + 1
                    continue
                }
            }
            buffer.append(chars[index])
            index += 1
        }
        flushBuffer()
        return runs
    }
}
