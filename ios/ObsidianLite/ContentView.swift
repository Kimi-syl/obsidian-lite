import SwiftUI
import UniformTypeIdentifiers

/// Note list + detail. Search covers title, aliases and body; tapping an
/// auto-linked concept in the detail opens the grounded explain sheet.
struct ContentView: View {
    @EnvironmentObject private var store: NoteStore
    @EnvironmentObject private var engine: LlamaEngine

    @State private var selection: UUID?
    @State private var searchText = ""
    @State private var editingNote: Note?
    @State private var explainTarget: ExplainTarget?
    @State private var showingModelPicker = false
    @State private var confirmingReset = false

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .sheet(item: $editingNote) { note in
            NoteEditorView(note: note) { saved in
                store.update(saved)
                selection = saved.id
            }
        }
        .sheet(item: $explainTarget) { target in
            ExplainView(target: target,
                        onOpenNote: { selection = $0.id },
                        onAutoLink: { concept, note in
                            explainTarget = ExplainTarget(concept: concept,
                                                          target: note)
                        })
        }
        .sheet(isPresented: $showingModelPicker) {
            ModelPickerView()
        }
        .onAppear {
            if selection == nil { selection = store.notes.first?.id }
        }
    }

    // MARK: - Sidebar (list + search)

    private var sidebar: some View {
        List(selection: $selection) {
            ForEach(store.search(searchText)) { note in
                NavigationLink(value: note.id) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note.title).font(.headline)
                        Text(note.aliases.isEmpty
                             ? "No aliases"
                             : note.aliases.joined(separator: ", "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .contextMenu {
                    Button("Edit") { editingNote = note }
                    Button("Explain") {
                        explainTarget = ExplainTarget(concept: note.title,
                                                      target: note)
                    }
                    Button("Delete", role: .destructive) { delete(note) }
                }
            }
            .onDelete { offsets in
                let visible = store.search(searchText)
                for offset in offsets where visible.indices.contains(offset) {
                    delete(visible[offset])
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search notes")
        .navigationTitle("Obsidian Lite")
        .overlay {
            if store.notes.isEmpty {
                ContentUnavailableView("No notes",
                                       systemImage: "note.text",
                                       description: Text("Create a note, or reset to the seed notes from the menu."))
            } else if store.search(searchText).isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    let note = store.addNote()
                    selection = note.id
                    editingNote = note
                } label: {
                    Label("New note", systemImage: "square.and.pencil")
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Menu {
                    Button {
                        showingModelPicker = true
                    } label: {
                        Label("Local AI model", systemImage: "cpu")
                    }
                    Button(role: .destructive) {
                        confirmingReset = true
                    } label: {
                        Label("Reset to seed notes", systemImage: "arrow.counterclockwise")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog("Replace all notes with the five seed notes?",
                            isPresented: $confirmingReset,
                            titleVisibility: .visible) {
            Button("Reset", role: .destructive) {
                store.resetToSeedNotes()
                selection = store.notes.first?.id
            }
            Button("Cancel", role: .cancel) {}
        }
        .safeAreaInset(edge: .bottom) {
            if let error = store.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thinMaterial)
            }
        }
    }

    private func delete(_ note: Note) {
        if selection == note.id { selection = nil }
        store.delete(id: note.id)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if let selection, let note = store.note(id: selection) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(note.title)
                            .font(.largeTitle.bold())
                            .textSelection(.enabled)
                        if !note.aliases.isEmpty {
                            Text("Aliases: \(note.aliases.joined(separator: ", "))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    MarkdownView(note: note, notes: store.notes) { concept, target in
                        explainTarget = ExplainTarget(concept: concept,
                                                      target: target)
                    }

                    Divider()
                    linkSection(title: "Links out",
                                notes: AutoLink.linksOut(from: note,
                                                         among: store.notes),
                                emptyText: "No auto-links yet. Mention another note's title or alias.")
                    linkSection(title: "Backlinks",
                                notes: AutoLink.backlinks(to: note,
                                                          among: store.notes),
                                emptyText: "No other note mentions this one yet.")

                    Text("Tap an underlined concept and the local model explains it from these notes only.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(note.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Edit") { editingNote = note }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button {
                        explainTarget = ExplainTarget(concept: note.title,
                                                      target: note)
                    } label: {
                        Label("Explain", systemImage: "text.bubble")
                    }
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button {
                        showingModelPicker = true
                    } label: {
                        Label("Local AI", systemImage: "cpu")
                    }
                }
            }
        } else {
            ContentUnavailableView("Select a note",
                                   systemImage: "note.text",
                                   description: Text("Pick a note from the list, or create a new one."))
        }
    }

    private func linkSection(title: String,
                             notes: [Note],
                             emptyText: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            if notes.isEmpty {
                Text(emptyText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(notes) { linked in
                            Button(linked.title) { selection = linked.id }
                                .buttonStyle(.bordered)
                                .clipShape(Capsule())
                                .contextMenu {
                                    Button("Explain \(linked.title)") {
                                        explainTarget = ExplainTarget(
                                            concept: linked.title, target: linked)
                                    }
                                }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Editor

struct NoteEditorView: View {
    let note: Note
    var onSave: (Note) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var aliasesText: String
    @State private var bodyText: String

    init(note: Note, onSave: @escaping (Note) -> Void) {
        self.note = note
        self.onSave = onSave
        _title = State(initialValue: note.title)
        _aliasesText = State(initialValue: note.aliases.joined(separator: ", "))
        _bodyText = State(initialValue: note.body)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Title") {
                    TextField("Title", text: $title)
                }
                Section("Aliases (comma-separated)") {
                    TextField("e.g. Gross Domestic Product", text: $aliasesText)
                        .autocorrectionDisabled()
                }
                Section("Markdown") {
                    TextEditor(text: $bodyText)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 280)
                }
            }
            .navigationTitle("Edit note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var saved = note
                        saved.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if saved.title.isEmpty { saved.title = "Untitled" }
                        saved.aliases = aliasesText
                            .components(separatedBy: ",")
                            .map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                        saved.body = bodyText
                        onSave(saved)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Local AI model picker

/// Picks a `.gguf` file, copies it into the app container (so the path
/// stays readable across launches without holding a security scope), and
/// hands it to `LlamaEngine` — the PocketLLM flow, minus the server.
struct ModelPickerView: View {
    @EnvironmentObject private var engine: LlamaEngine
    @Environment(\.dismiss) private var dismiss

    @State private var showingImporter = false
    @State private var contextSize = 4096
    @State private var isImporting = false
    @State private var importError: String?

    private static var ggufType: UTType {
        UTType(filenameExtension: "gguf") ?? .data
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Local AI") {
                    Text(engine.statusText)
                        .font(.callout)
                    Picker("Context size", selection: $contextSize) {
                        Text("2048").tag(2048)
                        Text("4096").tag(4096)
                        Text("8192").tag(8192)
                    }
                    Button {
                        showingImporter = true
                    } label: {
                        Label("Choose .gguf model", systemImage: "folder")
                    }
                    .disabled(isImporting)
                    if isImporting {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Copying model into the app…")
                                .foregroundStyle(.secondary)
                        }
                    }
                    if engine.isReady {
                        Button("Unload model", role: .destructive) {
                            Task { await engine.unload() }
                        }
                    }
                    if let importError {
                        Text(importError)
                            .font(.callout)
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    Text("Small quantized instruct models (roughly 0.5B–3B, Q4) are the practical on-device range. The model file and your notes stay on this device; nothing is sent anywhere for inference.")
                    Text("If loading reports that llama.cpp is not vendored yet, that is this build being honest: the bridge is a stub until the llama.cpp XCFramework is added (see LlamaBridge.mm).")
                } header: {
                    Text("Notes")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .navigationTitle("Local AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showingImporter,
                          allowedContentTypes: [Self.ggufType],
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        Task { await importAndLoad(url) }
                    }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
        }
    }

    private func importAndLoad(_ pickedURL: URL) async {
        isImporting = true
        importError = nil
        defer { isImporting = false }
        do {
            let localURL = try await Task.detached(priority: .userInitiated) {
                try Self.copyIntoContainer(pickedURL)
            }.value
            try await engine.load(url: localURL, contextSize: contextSize)
        } catch {
            // engine.state already carries the load error; importError
            // covers copy failures the engine never saw.
            if !engine.isReady {
                importError = error.localizedDescription
            }
        }
    }

    /// Copies the picked file to Application Support/ObsidianLite/Models/.
    /// Runs off the main actor; the copy can be gigabytes for big models.
    private nonisolated static func copyIntoContainer(_ pickedURL: URL) throws -> URL {
        let accessed = pickedURL.startAccessingSecurityScopedResource()
        defer { if accessed { pickedURL.stopAccessingSecurityScopedResource() } }

        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let modelsDirectory = base
            .appendingPathComponent("ObsidianLite", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
        try FileManager.default.createDirectory(at: modelsDirectory,
                                                withIntermediateDirectories: true)
        let destination = modelsDirectory
            .appendingPathComponent(pickedURL.lastPathComponent)
        if destination.path != pickedURL.path {
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: pickedURL, to: destination)
        }
        return destination
    }
}
