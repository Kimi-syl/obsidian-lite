import Combine
import Foundation

/// One Markdown note. `aliases` are extra names the auto-linker matches on,
/// exactly like the web version's `aliases` array.
struct Note: Identifiable, Codable, Hashable {
    var id: UUID
    var title: String
    var aliases: [String]
    var body: String
    var createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(),
         title: String,
         aliases: [String] = [],
         body: String = "",
         createdAt: Date = Date(),
         updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.aliases = aliases
        self.body = body
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Title plus aliases, trimmed and non-empty — the terms other notes
    /// can auto-link to.
    var terms: [String] {
        ([title] + aliases)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

/// Owns the note list and its JSON persistence.
///
/// Notes live in `Application Support/ObsidianLite/notes.json` (the iOS
/// equivalent of the web version's `localStorage`). The file is written
/// atomically on every change. On first launch — no file yet — the store
/// seeds the five Econ notes so auto-linking verifies immediately.
@MainActor
final class NoteStore: ObservableObject {
    @Published private(set) var notes: [Note] = []
    @Published private(set) var lastError: String?

    private let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Self.defaultFileURL()
        load()
    }

    private static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("ObsidianLite", isDirectory: true)
            .appendingPathComponent("notes.json")
    }

    // MARK: - Lookup / search

    func note(id: UUID) -> Note? {
        notes.first { $0.id == id }
    }

    /// Title, aliases and body are searchable (same rule as the web app).
    func search(_ query: String) -> [Note] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !needle.isEmpty else { return notes }
        return notes.filter { note in
            ([note.title] + note.aliases + [note.body])
                .joined(separator: " ")
                .lowercased()
                .contains(needle)
        }
    }

    // MARK: - CRUD

    @discardableResult
    func addNote(title: String = "Untitled") -> Note {
        let note = Note(title: title, body: "# \(title)\n\n")
        notes.append(note)
        save()
        return note
    }

    func update(_ note: Note) {
        guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return }
        var edited = note
        edited.updatedAt = Date()
        notes[index] = edited
        save()
    }

    func delete(id: UUID) {
        notes.removeAll { $0.id == id }
        save()
    }

    /// Restores the seed notes (used by the "Reset to seed notes" action).
    func resetToSeedNotes() {
        notes = Self.seedNotes
        save()
    }

    // MARK: - Persistence

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            notes = Self.seedNotes
            save()
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            notes = try decoder.decode([Note].self, from: data)
        } catch {
            // Never silently lose the user's file: keep it on disk, surface
            // the error, and start from the seeds in memory only. The next
            // explicit edit will overwrite; until then the bad file stays.
            lastError = "Could not read notes.json: \(error.localizedDescription)"
            notes = Self.seedNotes
        }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(notes)
            try data.write(to: fileURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Could not save notes: \(error.localizedDescription)"
        }
    }

    // MARK: - Seed notes

    /// The same five Econ notes as the web version (`SEED_NOTES` in
    /// `web/app.js`), with stable UUIDs so links survive a reset.
    static let seedNotes: [Note] = [
        Note(
            id: UUID(uuidString: "0B51D1A0-0000-4000-8000-000000000001")!,
            title: "GDP",
            aliases: ["Gross Domestic Product"],
            body: """
            # GDP

            **GDP** is the total value added produced within an economy during a period.

            Exports can be larger than the contribution to GDP because imported inputs are deducted and only local value added counts. Re-exports also need care: the full re-export value is not local production.

            GNI differs from GDP because GNI includes net factor income from abroad. The visible trade balance is only one part of expenditure and trade.

            > Production location decides GDP; ownership and income flows matter for GNI.
            """),
        Note(
            id: UUID(uuidString: "0B51D1A0-0000-4000-8000-000000000002")!,
            title: "GNI",
            aliases: ["Gross National Income"],
            body: """
            # GNI

            **GNI** starts with GDP and adds net factor income received from abroad, then subtracts factor income paid abroad.

            A foreign airline paying rent for premises in Hong Kong contributes to Hong Kong GDP because the rental service is produced there. Whether the income stays with residents affects GNI.

            Value added is still the production measure underneath both concepts.
            """),
        Note(
            id: UUID(uuidString: "0B51D1A0-0000-4000-8000-000000000003")!,
            title: "Value Added",
            aliases: ["value added"],
            body: """
            # Value Added

            **Value added** is output value minus intermediate consumption.

            If a firm exports goods but uses imported raw materials, GDP counts only the firm's value added, not the full export value. The same logic applies to re-exports: local transport, storage and trading margins may count, but the imported goods themselves were not produced locally.

            This is why GDP is a production measure rather than a sales total.
            """),
        Note(
            id: UUID(uuidString: "0B51D1A0-0000-4000-8000-000000000004")!,
            title: "Re-exports",
            aliases: ["re-exports", "re-export"],
            body: """
            # Re-exports

            **Re-exports** are goods imported and then exported again, often with little or no transformation.

            Their full value should not be counted as local GDP. Only local value added, such as logistics and trading services, is local production.

            Re-exports can make the visible trade balance look large even when local production is much smaller.
            """),
        Note(
            id: UUID(uuidString: "0B51D1A0-0000-4000-8000-000000000005")!,
            title: "Visible Trade",
            aliases: ["visible trade balance", "visible trade"],
            body: """
            # Visible Trade

            The **visible trade balance** is exports of goods minus imports of goods.

            It includes re-exports, so it is not the same as GDP. Imported inputs and goods produced in earlier years also mean export value can exceed current local value added.

            GNI is broader in a different way because it follows residents' income rather than only goods trade.
            """),
    ]
}
