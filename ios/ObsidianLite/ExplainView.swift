import SwiftUI

/// What the explain sheet is explaining: the tapped concept text and the
/// note it auto-linked to.
struct ExplainTarget: Identifiable {
    let concept: String
    let target: Note
    var id: String { "\(target.id.uuidString)-\(concept)" }
}

/// The grounded explain prompt, ported from `buildExplainPrompt` in
/// `web/app.js`: the target note plus everything it links to and
/// everything that links back to it — nothing else. The model must quote
/// the exact line it used and say so if the notes don't cover it.
enum ExplainPrompt {
    static func contextNotes(for target: Note, among notes: [Note]) -> [Note] {
        var seen = Set<UUID>()
        var context: [Note] = []
        let candidates = [target]
            + AutoLink.linksOut(from: target, among: notes)
            + AutoLink.backlinks(to: target, among: notes)
        for note in candidates where !seen.contains(note.id) {
            seen.insert(note.id)
            context.append(note)
        }
        return context
    }

    static func userPrompt(concept: String, target: Note, among notes: [Note]) -> String {
        let context = contextNotes(for: target, among: notes)
            .map { "## \($0.title)\n\($0.body)" }
            .joined(separator: "\n\n---\n\n")
        return """
        Explain "\(concept)" for a student, using only the notes below. \
        Quote the exact line you used. If the notes don't cover it, say so \
        clearly instead of guessing.

        Target note: \(target.title)

        \(context)
        """
    }

    static func messages(concept: String,
                         target: Note,
                         among notes: [Note]) -> [(role: String, content: String)] {
        [
            (role: "system",
             content: "You explain concepts only from the user's notes and quote the exact supporting line."),
            (role: "user",
             content: userPrompt(concept: concept, target: target, among: notes)),
        ]
    }
}

/// Tap-to-explain sheet: streams a local model's answer, grounded only in
/// the target note and its linked/backlinked notes.
struct ExplainView: View {
    let target: ExplainTarget
    var onOpenNote: (Note) -> Void = { _ in }
    var onAutoLink: (String, Note) -> Void = { _, _ in }

    @EnvironmentObject private var store: NoteStore
    @EnvironmentObject private var engine: LlamaEngine
    @Environment(\.dismiss) private var dismiss

    @State private var answer = ""
    @State private var errorMessage: String?
    @State private var isRunning = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(engine.statusText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if let errorMessage {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Local explanation unavailable.")
                                .font(.headline)
                            Text(errorMessage)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Text("The notes themselves still work — open the note below, or load a GGUF model under Local AI.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    } else if answer.isEmpty {
                        HStack(spacing: 10) {
                            if isRunning { ProgressView() }
                            Text(isRunning
                                 ? "Generating locally on this device…"
                                 : "Waiting to generate…")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        MarkdownView(
                            note: Note(title: "__explain__", body: answer),
                            notes: store.notes,
                            onAutoLink: onAutoLink)
                    }

                    DisclosureGroup("Prompt sent to the local model") {
                        Text(ExplainPrompt.userPrompt(concept: target.concept,
                                                      target: target.target,
                                                      among: store.notes))
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 6)
                    }
                    .font(.footnote)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Explain: \(target.concept)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if isRunning {
                        Button("Stop") { engine.stop() }
                    } else {
                        Button("Open note") {
                            onOpenNote(target.target)
                            dismiss()
                        }
                    }
                }
            }
            .task { await run() }
            .onDisappear { engine.stop() }
        }
    }

    private func run() async {
        guard engine.isReady else {
            errorMessage = "No local model is loaded. \(engine.statusText)"
            return
        }
        isRunning = true
        answer = ""
        errorMessage = nil
        do {
            var params = GenParams()
            params.maxTokens = 512
            params.temperature = 0.2 // grounded quoting, not creativity
            try await engine.generate(
                messages: ExplainPrompt.messages(concept: target.concept,
                                                 target: target.target,
                                                 among: store.notes),
                params: params
            ) { piece in
                answer += piece
            }
            if answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errorMessage = "The local model returned no explanation text."
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        isRunning = false
    }
}
