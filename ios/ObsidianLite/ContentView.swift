import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Note list + inline detail. There is no editor dialog and no explain
/// sheet in v1.0: the detail view *is* the editor (title, aliases and
/// body edit in place and autosave), explanations open as a panel inside
/// the detail, and Edit / Preview / Mindmap are segments of the same
/// screen. Only the Local AI model picker remains a sheet (settings).
struct ContentView: View {
    @EnvironmentObject private var store: NoteStore
    @EnvironmentObject private var engine: LlamaEngine

    @State private var selection: UUID?
    @State private var searchText = ""
    @State private var explainTarget: ExplainTarget?
    @State private var showingModelPicker = false
    @State private var confirmingReset = false
    @State private var detailMode: DetailMode = .edit
    @State private var focusRequest = 0

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .sheet(isPresented: $showingModelPicker) {
            ModelPickerView()
        }
        .onAppear {
            if selection == nil { selection = store.notes.first?.id }
        }
        .onChange(of: selection) { _, newSelection in
            // A panel explaining some other note does not follow you.
            if let explainTarget, explainTarget.target.id != newSelection,
               explainTarget.target.id != selection {
                self.explainTarget = nil
            }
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
                    Button("Edit") {
                        selection = note.id
                        detailMode = .edit
                        focusRequest += 1
                    }
                    Button("Explain") {
                        selection = note.id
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
                    detailMode = .edit
                    explainTarget = nil
                    focusRequest += 1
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
                explainTarget = nil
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
        if explainTarget?.target.id == note.id { explainTarget = nil }
        store.delete(id: note.id)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if let selection, let note = store.note(id: selection) {
            NoteDetailView(note: note,
                           mode: $detailMode,
                           explainTarget: $explainTarget,
                           focusRequest: $focusRequest,
                           onSelect: { self.selection = $0 },
                           onShowModelPicker: { showingModelPicker = true })
                .id(note.id)
        } else {
            ContentUnavailableView("Select a note",
                                   systemImage: "note.text",
                                   description: Text("Pick a note from the list, or create a new one."))
        }
    }
}

enum DetailMode: String, CaseIterable, Identifiable {
    case edit, preview, mindmap
    var id: String { rawValue }
    var label: String {
        switch self {
        case .edit: return "Edit"
        case .preview: return "Preview"
        case .mindmap: return "Mindmap"
        }
    }
}

// MARK: - Inline detail / editor

/// One note, edited in place. Title and aliases are text fields, the body
/// is a `UITextView` with a format toolbar, and every change autosaves
/// (debounced) through `NoteStore.update` — no Save button, no sheet.
struct NoteDetailView: View {
    let note: Note
    @Binding var mode: DetailMode
    @Binding var explainTarget: ExplainTarget?
    @Binding var focusRequest: Int
    var onSelect: (UUID) -> Void
    var onShowModelPicker: () -> Void

    @EnvironmentObject private var store: NoteStore
    @EnvironmentObject private var engine: LlamaEngine

    @AppStorage("noteFontFamily") private var fontFamilyRaw =
        NoteFontFamily.system.rawValue
    @AppStorage("noteFontSize") private var fontSize = 17.0
    @AppStorage("autoFormatOnSave") private var autoFormatOnSave = false

    @State private var title: String
    @State private var aliasesText: String
    @State private var bodyText: String
    @State private var selectionRange = NSRange(location: 0, length: 0)
    @State private var editorFocusRequest = 0
    @State private var showingDisplaySettings = false
    @State private var actionMessage: String?
    @State private var actionIsError = false
    @State private var imageItem: PhotosPickerItem?
    @State private var ocrItem: PhotosPickerItem?
    @State private var isProcessingImage = false
    @State private var isSummarising = false
    @State private var summaryDraft = ""
    @State private var saveTask: Task<Void, Never>?
    @State private var isGone = false

    init(note: Note,
         mode: Binding<DetailMode>,
         explainTarget: Binding<ExplainTarget?>,
         focusRequest: Binding<Int>,
         onSelect: @escaping (UUID) -> Void,
         onShowModelPicker: @escaping () -> Void) {
        self.note = note
        _mode = mode
        _explainTarget = explainTarget
        _focusRequest = focusRequest
        self.onSelect = onSelect
        self.onShowModelPicker = onShowModelPicker
        _title = State(initialValue: note.title)
        _aliasesText = State(initialValue: note.aliases.joined(separator: ", "))
        _bodyText = State(initialValue: note.body)
    }

    private var fontFamily: NoteFontFamily {
        NoteFontFamily(rawValue: fontFamilyRaw) ?? .system
    }

    /// The note as currently edited, for preview / mindmap / links.
    private var currentNote: Note {
        var current = note
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        current.title = trimmedTitle.isEmpty ? "Untitled" : trimmedTitle
        current.aliases = parsedAliases
        current.body = bodyText
        return current
    }

    private var parsedAliases: [String] {
        aliasesText
            .components(separatedBy: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            modeRow
            if showingDisplaySettings { displaySettings }
            actionRow
            if mode == .edit { formatToolbar }

            switch mode {
            case .edit:
                InlineMarkdownEditor(text: $bodyText,
                                     selection: $selectionRange,
                                     fontFamily: fontFamily,
                                     fontSize: fontSize,
                                     focusRequest: editorFocusRequest)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.secondary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.secondary.opacity(0.2), lineWidth: 1))
                compactLinks
            case .preview:
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        MarkdownView(note: currentNote,
                                     notes: store.notes,
                                     fontFamily: fontFamily,
                                     fontSize: fontSize) { concept, target in
                            explainTarget = ExplainTarget(concept: concept,
                                                          target: target)
                        }
                        Divider()
                        linkSection(title: "Links out",
                                    notes: AutoLink.linksOut(from: currentNote,
                                                             among: store.notes),
                                    emptyText: "No auto-links yet. Mention another note's title or alias.")
                        linkSection(title: "Backlinks",
                                    notes: AutoLink.backlinks(to: currentNote,
                                                              among: store.notes),
                                    emptyText: "No other note mentions this one yet.")
                        Text("Tap an underlined concept and the local model explains it from these notes only, in the panel below.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .mindmap:
                MindmapView(note: currentNote, notes: store.notes) { id in
                    onSelect(id)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                compactLinks
            }

            if let explainTarget {
                ExplainView(target: explainTarget,
                            onOpenNote: { opened in
                                self.explainTarget = nil
                                onSelect(opened.id)
                            },
                            onAutoLink: { concept, target in
                                self.explainTarget = ExplainTarget(
                                    concept: concept, target: target)
                            },
                            onClose: { self.explainTarget = nil })
            }

            if let actionMessage {
                Text(actionMessage)
                    .font(.caption)
                    .foregroundStyle(actionIsError ? .red : .secondary)
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .navigationTitle(currentNote.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    explainTarget = ExplainTarget(concept: currentNote.title,
                                                  target: currentNote)
                } label: {
                    Label("Explain", systemImage: "text.bubble")
                }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    onShowModelPicker()
                } label: {
                    Label("Local AI", systemImage: "cpu")
                }
            }
        }
        .onChange(of: title) { _, _ in scheduleSave() }
        .onChange(of: aliasesText) { _, _ in scheduleSave() }
        .onChange(of: bodyText) { _, _ in scheduleSave() }
        .onChange(of: mode) { _, newMode in
            if newMode != .edit { flushSave(applyAutoFormat: true) }
        }
        .onChange(of: focusRequest) { _, _ in consumeFocusRequest() }
        .onChange(of: imageItem) { _, item in
            guard let item else { return }
            Task {
                await insertPickedImage(item)
                imageItem = nil
            }
        }
        .onChange(of: ocrItem) { _, item in
            guard let item else { return }
            Task {
                await ocrPickedImage(item)
                ocrItem = nil
            }
        }
        .onAppear { consumeFocusRequest() }
        .onDisappear {
            isGone = true
            saveTask?.cancel()
            flushSave(applyAutoFormat: true)
        }
    }

    // MARK: Header / controls

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Title", text: $title)
                .font(fontFamily.font(size: fontSize + 11, weight: .bold))
                .textFieldStyle(.plain)
            HStack(spacing: 6) {
                Text("Aliases:")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("comma-separated, e.g. Gross Domestic Product",
                          text: $aliasesText)
                    .font(.subheadline)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
            }
        }
    }

    private var modeRow: some View {
        HStack(spacing: 10) {
            Picker("Mode", selection: $mode) {
                ForEach(DetailMode.allCases) { detailMode in
                    Text(detailMode.label).tag(detailMode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 340)
            Spacer()
            Button {
                showingDisplaySettings.toggle()
            } label: {
                Label("Font", systemImage: "textformat")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Font and formatting settings")
        }
    }

    private var displaySettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Font family", selection: $fontFamilyRaw) {
                ForEach(NoteFontFamily.allCases) { family in
                    Text(family.label).tag(family.rawValue)
                }
            }
            .pickerStyle(.segmented)
            HStack(spacing: 10) {
                Text("Size").font(.callout)
                Slider(value: $fontSize, in: 13...24, step: 1)
                Text("\(Int(fontSize)) pt")
                    .font(.callout)
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
            Toggle("Auto-format Markdown on save", isOn: $autoFormatOnSave)
                .font(.callout)
            Text("OCR uses the on-device Vision recogniser (繁體中文 + English); Summarise uses a bundled extractive model, or your loaded GGUF model when one is ready.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.secondary.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var actionRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    let formatted = MarkdownFormatter.format(bodyText)
                    if formatted != bodyText {
                        bodyText = formatted
                        clampSelection()
                    }
                    flushSave(applyAutoFormat: false)
                    showMessage("Markdown formatted.")
                } label: {
                    Label("Format", systemImage: "wand.and.stars")
                }
                Button {
                    Task { await summarise() }
                } label: {
                    if isSummarising {
                        HStack(spacing: 6) {
                            ProgressView()
                            Text("Summarising…")
                        }
                    } else {
                        Label("Summarise", systemImage: "text.append")
                    }
                }
                .disabled(isSummarising)
                PhotosPicker(selection: $imageItem, matching: .images) {
                    Label("Image", systemImage: "photo")
                }
                PhotosPicker(selection: $ocrItem, matching: .images) {
                    Label("OCR", systemImage: "text.viewfinder")
                }
                if isProcessingImage {
                    ProgressView()
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var formatToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(FormatAction.allCases) { action in
                    Button {
                        let result = MarkdownEditing.apply(
                            action, to: bodyText, selection: selectionRange)
                        bodyText = result.text
                        selectionRange = result.selection
                    } label: {
                        Image(systemName: action.symbol)
                            .frame(width: 30, height: 24)
                    }
                    .accessibilityLabel(action.label)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    // MARK: Links

    @ViewBuilder
    private var compactLinks: some View {
        let linksOut = AutoLink.linksOut(from: currentNote, among: store.notes)
        let backlinks = AutoLink.backlinks(to: currentNote, among: store.notes)
        if !linksOut.isEmpty || !backlinks.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if !linksOut.isEmpty {
                        Text("Links:").font(.caption).foregroundStyle(.secondary)
                        ForEach(linksOut) { linked in
                            linkChip(linked)
                        }
                    }
                    if !backlinks.isEmpty {
                        Text("Backlinks:").font(.caption).foregroundStyle(.secondary)
                        ForEach(backlinks) { linked in
                            linkChip(linked)
                        }
                    }
                }
            }
        }
    }

    private func linkChip(_ linked: Note) -> some View {
        Button(linked.title) { onSelect(linked.id) }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .clipShape(Capsule())
            .contextMenu {
                Button("Explain \(linked.title)") {
                    explainTarget = ExplainTarget(concept: linked.title,
                                                  target: linked)
                }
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
                            linkChip(linked)
                        }
                    }
                }
            }
        }
    }

    // MARK: Autosave

    private func scheduleSave() {
        guard !isGone else { return }
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            flushSave(applyAutoFormat: autoFormatOnSave)
        }
    }

    private func flushSave(applyAutoFormat: Bool) {
        var bodyToSave = bodyText
        if applyAutoFormat && autoFormatOnSave {
            let formatted = MarkdownFormatter.format(bodyText)
            bodyToSave = formatted
            if formatted != bodyText, !isGone {
                bodyText = formatted
                clampSelection()
            }
        }
        var saved = note
        saved.title = currentNote.title
        saved.aliases = parsedAliases
        saved.body = bodyToSave
        if let existing = store.note(id: note.id),
           existing.title == saved.title,
           existing.aliases == saved.aliases,
           existing.body == saved.body {
            return
        }
        store.update(saved)
    }

    private func clampSelection() {
        let length = (bodyText as NSString).length
        let location = min(max(selectionRange.location, 0), length)
        selectionRange = NSRange(
            location: location,
            length: min(max(selectionRange.length, 0), length - location))
    }

    private func consumeFocusRequest() {
        guard focusRequest > 0 else { return }
        focusRequest = 0
        mode = .edit
        // Let the split view finish pushing the detail first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            editorFocusRequest += 1
        }
    }

    private func showMessage(_ message: String, isError: Bool = false) {
        actionMessage = message
        actionIsError = isError
    }

    // MARK: Image / OCR / summarise

    private func insertPickedImage(_ item: PhotosPickerItem) async {
        isProcessingImage = true
        defer { isProcessingImage = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self)
            else {
                showMessage("That image could not be loaded.", isError: true)
                return
            }
            let path = try ImageStore.save(data)
            let result = MarkdownEditing.insert("![Image](\(path))",
                                                into: bodyText,
                                                selection: selectionRange,
                                                asBlock: true)
            bodyText = result.text
            selectionRange = result.selection
            mode = .edit
            showMessage("Image inserted.")
        } catch {
            showMessage("Image failed: \(error.localizedDescription)",
                        isError: true)
        }
    }

    private func ocrPickedImage(_ item: PhotosPickerItem) async {
        isProcessingImage = true
        defer { isProcessingImage = false }
        do {
            guard let data = try await item.loadTransferable(type: Data.self)
            else {
                showMessage("That image could not be loaded.", isError: true)
                return
            }
            let text = try await OCRService.recognizeText(in: data)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                showMessage("No text recognised in that image.", isError: true)
                return
            }
            let result = MarkdownEditing.insert(text, into: bodyText,
                                                selection: selectionRange,
                                                asBlock: true)
            bodyText = result.text
            selectionRange = result.selection
            mode = .edit
            showMessage("OCR text inserted.")
        } catch {
            showMessage("OCR failed: \(error.localizedDescription)",
                        isError: true)
        }
    }

    /// Abstractive summary from the loaded GGUF model when one is ready;
    /// the bundled extractive TF-IDF/TextRank summariser otherwise (and
    /// as fallback if generation fails or returns nothing).
    private func summarise() async {
        isSummarising = true
        defer { isSummarising = false }
        var summary: String?
        var source = "bundled extractive model"

        if engine.isReady {
            summaryDraft = ""
            do {
                var params = GenParams()
                params.maxTokens = 384
                params.temperature = 0.3
                try await engine.generate(
                    messages: [
                        (role: "system",
                         content: "You summarise notes concisely and faithfully."),
                        (role: "user",
                         content: "Summarise this note in 3-5 sentences. "
                            + "Use only what the note says.\n\n"
                            + Summarizer.plainText(fromMarkdown: bodyText)),
                    ],
                    params: params
                ) { piece in
                    summaryDraft += piece
                }
                let draft = summaryDraft
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !draft.isEmpty {
                    summary = draft
                    source = "local GGUF model"
                }
            } catch {
                summary = nil // fall through to the extractive model
            }
        }
        if summary == nil {
            summary = Summarizer.summarize(markdown: bodyText)
        }
        guard let summary else {
            showMessage("Not enough prose in this note to summarise yet.",
                        isError: true)
            return
        }
        bodyText = Summarizer.insertOrReplaceSummary(in: bodyText,
                                                     summary: summary)
        clampSelection()
        flushSave(applyAutoFormat: false)
        showMessage("Summary added (\(source)).")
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
