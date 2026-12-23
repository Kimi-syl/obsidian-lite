import Foundation

/// A matchable name (a note's title or one of its aliases) pointing at the
/// note it should link to.
struct AutoLinkTerm: Hashable {
    let term: String
    let targetID: UUID
}

/// A run of plain text, optionally auto-linked to another note.
/// `noteID == nil` means ordinary text.
struct AnnotatedRun: Hashable {
    var text: String
    var noteID: UUID?
}

/// Auto-linking, ported from `web/app.js` (`buildTermIndex` /
/// `findAutoLinks` / `autoLinkText`) with the same rules:
///
/// - **Longest match first** — "visible trade balance" beats "visible trade".
/// - **First occurrence per concept per note only** — later mentions of the
///   same target stay plain text (and still consume the longest match, so a
///   shorter term inside them does not link either).
/// - **Skips code** — fenced blocks and inline code never link. The Markdown
///   parser keeps code out of `annotate`; `linksOut` strips it explicitly.
/// - **Skips the note's own title/aliases** and existing `[label](url)` links.
/// - Matches need word boundaries (not preceded/followed by a letter, digit
///   or `_`) and are case-insensitive.
enum AutoLink {

    /// Terms that may link from `note`, longest first. The note's own terms
    /// are excluded; if two notes claim the same term, the first one wins
    /// (same as the web version's term map).
    static func terms(for note: Note, among notes: [Note]) -> [AutoLinkTerm] {
        let ownTerms = Set(note.terms.map { $0.lowercased() })
        var seen = Set<String>()
        var result: [AutoLinkTerm] = []
        for candidate in notes where candidate.id != note.id {
            for term in candidate.terms {
                let key = term.lowercased()
                guard !ownTerms.contains(key), !seen.contains(key) else { continue }
                seen.insert(key)
                result.append(AutoLinkTerm(term: term, targetID: candidate.id))
            }
        }
        // Longest first: "visible trade balance" must win over "visible trade".
        return result.sorted { $0.term.count > $1.term.count }
    }

    /// Splits one plain-text chunk into plain / auto-linked runs.
    /// `linkedIDs` carries the first-occurrence rule across the whole note:
    /// pass the same set for every chunk of a note, in reading order.
    /// Callers must not pass code spans or link labels through here.
    static func annotate(_ text: String,
                         terms: [AutoLinkTerm],
                         linkedIDs: inout Set<UUID>) -> [AnnotatedRun] {
        guard !terms.isEmpty, !text.isEmpty else {
            return text.isEmpty ? [] : [AnnotatedRun(text: text, noteID: nil)]
        }
        let prepared = terms.map { (term: $0, lowered: $0.term.lowercased()) }
        let chars = Array(text)
        var runs: [AnnotatedRun] = []
        var buffer = ""
        var index = 0

        func flushBuffer() {
            if !buffer.isEmpty {
                runs.append(AnnotatedRun(text: buffer, noteID: nil))
                buffer = ""
            }
        }
        func isBoundary(_ position: Int) -> Bool {
            guard position >= 0, position < chars.count else { return true }
            let character = chars[position]
            return !(character.isLetter || character.isNumber || character == "_")
        }

        while index < chars.count {
            var consumed = false
            if isBoundary(index - 1) {
                // Terms are pre-sorted longest-first, so the first match at
                // this position is the longest one.
                for entry in prepared {
                    let length = entry.term.term.count
                    guard index + length <= chars.count,
                          isBoundary(index + length) else { continue }
                    let slice = String(chars[index..<(index + length)])
                    guard slice.lowercased() == entry.lowered else { continue }
                    if linkedIDs.contains(entry.term.targetID) {
                        buffer += slice // already linked once: plain, but consumed
                    } else {
                        flushBuffer()
                        runs.append(AnnotatedRun(text: slice,
                                                 noteID: entry.term.targetID))
                        linkedIDs.insert(entry.term.targetID)
                    }
                    index += length
                    consumed = true
                    break
                }
            }
            if !consumed {
                buffer.append(chars[index])
                index += 1
            }
        }
        flushBuffer()
        return runs
    }

    /// Notes this note links out to, in order of first mention.
    static func linksOut(from note: Note, among notes: [Note]) -> [Note] {
        var linkedIDs = Set<UUID>()
        let runs = annotate(strippingCodeAndLinks(note.body),
                            terms: terms(for: note, among: notes),
                            linkedIDs: &linkedIDs)
        let byID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        return runs.compactMap { run in run.noteID.flatMap { byID[$0] } }
    }

    /// Notes that link to this one, sorted by title.
    static func backlinks(to note: Note, among notes: [Note]) -> [Note] {
        notes
            .filter { candidate in
                candidate.id != note.id
                    && linksOut(from: candidate, among: notes)
                        .contains { $0.id == note.id }
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    /// Removes fenced code, inline code and `[label](url)` links so their
    /// contents cannot create links (mirrors `findAutoLinks` in the web app).
    static func strippingCodeAndLinks(_ body: String) -> String {
        var text = body
        for pattern in ["```[\\s\\S]*?```", "`[^`]*`", "\\[[^\\]]*\\]\\([^)]*\\)"] {
            text = text.replacingOccurrences(of: pattern,
                                             with: " ",
                                             options: .regularExpression)
        }
        return text
    }
}
