package com.kimisyl.obsidianlite

/*
 * Obsidian Lite 1.0 for Android: a real markdown note app that links itself.
 *
 * The note screen IS the editor — title, aliases and body are edited in
 * place and autosaved, with Edit / Preview / Mindmap tabs, a format toolbar,
 * font controls, image insertion, bundled ML Kit OCR, a bundled extractive
 * summariser (plus optional GGUF abstractive summary), LaTeX rendering and
 * auto-formatting. Explain opens as an inline panel, not a dialog.
 *
 * No server, no account, no INTERNET permission — notes live in
 * filesDir/notes.json, images in filesDir/images/, and the optional GGUF
 * model is copied into filesDir/models/ via the Storage Access Framework.
 * Local inference shape adapted from Kimi-syl/PocketLLM; see LlamaEngine.kt.
 */

import android.content.Context
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.io.File
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val store = NoteStore(File(filesDir, "notes.json"))
        setContent {
            MaterialTheme(
                colorScheme = if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme(),
            ) {
                ObsidianLiteApp(store = store, filesDir = filesDir)
            }
        }
    }
}

private sealed interface Screen {
    data object List : Screen
    /** [startInEdit] is true for a freshly created note. */
    data class Detail(val noteId: String, val startInEdit: Boolean = false) : Screen
}

private enum class NoteTab { Edit, Preview, Mindmap }

private enum class FontChoice(val label: String, val family: FontFamily) {
    Sans("Sans", FontFamily.SansSerif),
    Serif("Serif", FontFamily.Serif),
    Mono("Mono", FontFamily.Monospace),
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ObsidianLiteApp(store: NoteStore, filesDir: File) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var notes by remember { mutableStateOf(store.load()) }
    var screen by remember { mutableStateOf<Screen>(Screen.List) }
    var query by remember { mutableStateOf("") }
    val engineState by LlamaEngine.state.collectAsState()

    // Reading/writing preferences, persisted across launches.
    val prefs = remember {
        context.getSharedPreferences("obsidian-lite", Context.MODE_PRIVATE)
    }
    var fontChoice by remember {
        mutableStateOf(
            FontChoice.entries.firstOrNull { it.name == prefs.getString("font", null) }
                ?: FontChoice.Sans,
        )
    }
    var fontSize by remember { mutableStateOf(prefs.getFloat("fontSize", 16f).coerceIn(13f, 22f)) }
    var autoFormat by remember { mutableStateOf(prefs.getBoolean("autoFormat", false)) }

    // Tap-to-explain state, shown as an inline panel in the note screen.
    var explainConceptId by remember { mutableStateOf<String?>(null) }
    var explainText by remember { mutableStateOf("") }
    var explainRunning by remember { mutableStateOf(false) }

    // Local model state.
    var copiedModel by remember { mutableStateOf(findCopiedModel(filesDir)) }
    var modelMessage by remember { mutableStateOf("") }

    fun persist(updated: List<Note>) {
        notes = updated
        scope.launch(Dispatchers.IO) { store.save(updated) }
    }

    fun startExplain(concept: Note) {
        if (explainRunning) return
        explainConceptId = concept.id
        val prompt = AutoLink.explainPrompt(concept, notes)
        if (engineState !is EngineState.Ready) {
            explainText = "No local model is ready, so nothing was generated. " +
                "Pick a .gguf model under Local AI on the notes list first.\n\n" +
                "Grounded prompt that would be sent:\n\n$prompt"
            return
        }
        explainText = ""
        explainRunning = true
        scope.launch {
            val templated = LlamaEngine.chatPrompt(
                listOf(
                    "system" to "You explain concepts using only the notes provided.",
                    "user" to prompt,
                ),
            ) ?: prompt
            val result = LlamaEngine.generate(
                templated,
                GenParams(maxTokens = 512, temperature = 0.7f),
            ) { chunk -> explainText += chunk }
            if (result == null && explainText.isEmpty()) {
                explainText = "Generation failed. Backend: ${LlamaBridge.safeBackendInfo()}"
            }
            explainRunning = false
        }
    }

    val modelPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument(),
    ) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            modelMessage = "Copying model into app storage…"
            val file = try {
                copyModelToFilesDir(context, uri, filesDir) { copied ->
                    modelMessage = "Copying model… ${copied / (1024 * 1024)} MB"
                }
            } catch (e: Exception) {
                modelMessage = "Copy failed: ${e.message}"
                null
            }
            if (file != null) {
                copiedModel = file
                modelMessage = "Copied ${file.name}. Loading…"
                LlamaEngine.load(file)
                modelMessage = ""
            }
        }
    }

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("Obsidian Lite") },
                navigationIcon = {
                    if (screen !is Screen.List) {
                        TextButton(onClick = { screen = Screen.List }) { Text("< Notes") }
                    }
                },
                actions = {
                    if (screen is Screen.List) {
                        TextButton(
                            onClick = {
                                // A new note exists immediately and opens
                                // straight in the inline editor.
                                val note = Note(
                                    id = newNoteId(),
                                    title = "Untitled",
                                    body = "",
                                )
                                persist(listOf(note) + notes)
                                screen = Screen.Detail(note.id, startInEdit = true)
                            },
                        ) { Text("+ New") }
                    }
                },
            )
        },
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .padding(horizontal = 16.dp),
        ) {
            when (val current = screen) {
                is Screen.List -> {
                    OutlinedTextField(
                        value = query,
                        onValueChange = { query = it },
                        label = { Text("Search notes") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Spacer(Modifier.height(8.dp))
                    ModelCard(
                        engineState = engineState,
                        copiedModel = copiedModel,
                        message = modelMessage,
                        onPick = { modelPicker.launch(arrayOf("*/*")) },
                        onLoad = {
                            copiedModel?.let { file ->
                                scope.launch { LlamaEngine.load(file) }
                            }
                        },
                        onUnload = { scope.launch { LlamaEngine.unload() } },
                    )
                    Spacer(Modifier.height(8.dp))
                    val visible = notes.filter { it.matches(query) }
                    Text(
                        "${visible.size} of ${notes.size} notes",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        items(visible, key = { it.id }) { note ->
                            Card(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { screen = Screen.Detail(note.id) },
                            ) {
                                Column(Modifier.padding(12.dp)) {
                                    Text(note.title, style = MaterialTheme.typography.titleMedium)
                                    if (note.aliases.isNotEmpty()) {
                                        Text(
                                            note.aliases.joinToString(", "),
                                            style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        )
                                    }
                                    Text(
                                        note.body.lineSequence()
                                            .firstOrNull {
                                                it.isNotBlank() && !it.startsWith("#") &&
                                                    !it.trimStart().startsWith("![")
                                            }
                                            ?.take(120) ?: "",
                                        style = MaterialTheme.typography.bodyMedium,
                                        maxLines = 2,
                                    )
                                }
                            }
                        }
                    }
                }

                is Screen.Detail -> {
                    val note = notes.firstOrNull { it.id == current.noteId }
                    if (note == null) {
                        Text("Note not found.")
                        Button(onClick = { screen = Screen.List }) { Text("Back to notes") }
                    } else {
                        // Keyed by note so editor state resets per note, but
                        // survives autosaves of the same note.
                        key(note.id) {
                            NoteWorkspace(
                                note = note,
                                all = notes,
                                filesDir = filesDir,
                                startInEdit = current.startInEdit,
                                engineState = engineState,
                                fontChoice = fontChoice,
                                fontSize = fontSize,
                                autoFormat = autoFormat,
                                onFontChoice = { choice ->
                                    fontChoice = choice
                                    prefs.edit().putString("font", choice.name).apply()
                                },
                                onFontSize = { size ->
                                    fontSize = size
                                    prefs.edit().putFloat("fontSize", size).apply()
                                },
                                onAutoFormat = { enabled ->
                                    autoFormat = enabled
                                    prefs.edit().putBoolean("autoFormat", enabled).apply()
                                },
                                explainConcept = notes.firstOrNull { it.id == explainConceptId },
                                explainText = explainText,
                                explainRunning = explainRunning,
                                onConceptTap = { id ->
                                    notes.firstOrNull { it.id == id }?.let { startExplain(it) }
                                },
                                onExplainAgain = {
                                    notes.firstOrNull { it.id == explainConceptId }
                                        ?.let { startExplain(it) }
                                },
                                onStopExplain = { LlamaEngine.requestStop() },
                                onCloseExplain = { explainConceptId = null },
                                onOpenNote = { id -> screen = Screen.Detail(id) },
                                onSave = { updated ->
                                    // Map only: an autosave racing a delete
                                    // must not resurrect the note.
                                    if (notes.any { it.id == updated.id }) {
                                        persist(
                                            notes.map { if (it.id == updated.id) updated else it },
                                        )
                                    }
                                },
                                onDelete = {
                                    persist(notes.filter { it.id != note.id })
                                    screen = Screen.List
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ModelCard(
    engineState: EngineState,
    copiedModel: File?,
    message: String,
    onPick: () -> Unit,
    onLoad: () -> Unit,
    onUnload: () -> Unit,
) {
    Card(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(12.dp)) {
            Text("Local AI", style = MaterialTheme.typography.titleMedium)
            Text(
                "Bundled and offline: OCR (ML Kit model in the APK) and the " +
                    "extractive summariser always work. A GGUF model is optional " +
                    "for tap-to-explain and abstractive summaries.",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Spacer(Modifier.height(4.dp))
            Text(
                when (val state = engineState) {
                    EngineState.Empty ->
                        copiedModel?.let { "Model copied: ${it.name} (not loaded)" }
                            ?: "No GGUF model yet. Pick a small .gguf instruct model (roughly 0.5B–3B, Q4)."
                    is EngineState.Loading -> "Loading ${state.fileName}…"
                    is EngineState.Ready -> "Ready: ${state.modelName} · context ${state.contextSize} · local, no server"
                    is EngineState.Error -> "Model error: ${state.message}"
                },
                style = MaterialTheme.typography.bodyMedium,
            )
            Text(
                "Backend: ${LlamaBridge.safeBackendInfo()}",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            if (message.isNotEmpty()) {
                Text(message, style = MaterialTheme.typography.bodySmall)
            }
            Spacer(Modifier.height(8.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = onPick) { Text("Pick .gguf model") }
                if (copiedModel != null && engineState !is EngineState.Ready &&
                    engineState !is EngineState.Loading
                ) {
                    OutlinedButton(onClick = onLoad) { Text("Load copied model") }
                }
                if (engineState is EngineState.Ready) {
                    OutlinedButton(onClick = onUnload) { Text("Unload") }
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------
// Note workspace: detail and editor are the same screen. Everything is
// edited in place and autosaved; there is no Edit screen and no dialog.
// ---------------------------------------------------------------------------

@Composable
private fun NoteWorkspace(
    note: Note,
    all: List<Note>,
    filesDir: File,
    startInEdit: Boolean,
    engineState: EngineState,
    fontChoice: FontChoice,
    fontSize: Float,
    autoFormat: Boolean,
    onFontChoice: (FontChoice) -> Unit,
    onFontSize: (Float) -> Unit,
    onAutoFormat: (Boolean) -> Unit,
    explainConcept: Note?,
    explainText: String,
    explainRunning: Boolean,
    onConceptTap: (String) -> Unit,
    onExplainAgain: () -> Unit,
    onStopExplain: () -> Unit,
    onCloseExplain: () -> Unit,
    onOpenNote: (String) -> Unit,
    onSave: (Note) -> Unit,
    onDelete: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var tab by remember { mutableStateOf(if (startInEdit) NoteTab.Edit else NoteTab.Preview) }
    var title by remember { mutableStateOf(note.title) }
    var aliasesText by remember { mutableStateOf(note.aliases.joinToString(", ")) }
    var bodyValue by remember {
        mutableStateOf(TextFieldValue(note.body, TextRange(note.body.length)))
    }
    var status by remember { mutableStateOf("Autosaves as you type") }
    var showStylePanel by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf<String?>(null) }
    var lastImageName by remember {
        mutableStateOf(
            Regex("""!\[[^]]*]\(images/([^)]+)\)""")
                .findAll(note.body).lastOrNull()?.groupValues?.get(1),
        )
    }
    val fontFamily = fontChoice.family

    fun parsedAliases(): List<String> = aliasesText.split(",")
        .map { it.trim() }.filter { it.isNotEmpty() }.distinct()

    // Live preview/mindmap use the unsaved text, so they never lag autosave.
    val previewNote = note.copy(
        title = title.ifBlank { "Untitled" },
        aliases = parsedAliases(),
        body = bodyValue.text,
    )

    fun setBody(newText: String, selectionStart: Int, selectionEnd: Int = selectionStart) {
        bodyValue = TextFieldValue(
            newText,
            TextRange(
                selectionStart.coerceIn(0, newText.length),
                selectionEnd.coerceIn(0, newText.length),
            ),
        )
        status = "Unsaved changes…"
    }

    fun insertAtCursor(insert: String, cursorOffset: Int = insert.length) {
        val text = bodyValue.text
        val start = minOf(bodyValue.selection.start, bodyValue.selection.end)
        val end = maxOf(bodyValue.selection.start, bodyValue.selection.end)
        setBody(text.replaceRange(start, end, insert), start + cursorOffset)
    }

    fun wrapSelection(prefix: String, suffix: String, placeholder: String) {
        val text = bodyValue.text
        val start = minOf(bodyValue.selection.start, bodyValue.selection.end)
        val end = maxOf(bodyValue.selection.start, bodyValue.selection.end)
        val selected = text.substring(start, end).ifEmpty { placeholder }
        setBody(
            text.replaceRange(start, end, prefix + selected + suffix),
            start + prefix.length,
            start + prefix.length + selected.length,
        )
    }

    fun toggleLinePrefix(prefix: String) {
        val text = bodyValue.text
        val cursor = bodyValue.selection.start.coerceIn(0, text.length)
        val lineStart = if (cursor == 0) 0 else text.lastIndexOf('\n', cursor - 1) + 1
        if (text.startsWith(prefix, lineStart)) {
            setBody(text.removeRange(lineStart, lineStart + prefix.length), cursor - prefix.length)
        } else {
            // Replace a different heading level instead of stacking marks.
            val heading = Regex("""^#{1,6} """).find(text.substring(lineStart))
            if (prefix.startsWith("#") && heading != null) {
                setBody(
                    text.replaceRange(lineStart, lineStart + heading.value.length, prefix),
                    cursor - heading.value.length + prefix.length,
                )
            } else {
                setBody(
                    text.substring(0, lineStart) + prefix + text.substring(lineStart),
                    cursor + prefix.length,
                )
            }
        }
    }

    fun insertBlock(block: String) {
        val text = bodyValue.text
        val start = minOf(bodyValue.selection.start, bodyValue.selection.end)
        val before = text.substring(0, start)
        val lead = when {
            before.isEmpty() || before.endsWith("\n\n") -> ""
            before.endsWith("\n") -> "\n"
            else -> "\n\n"
        }
        val after = text.substring(maxOf(bodyValue.selection.start, bodyValue.selection.end))
        val trail = when {
            after.isEmpty() -> "\n"
            after.startsWith("\n\n") -> ""
            after.startsWith("\n") -> "\n"
            else -> "\n\n"
        }
        insertAtCursor(lead + block + trail)
    }

    fun formatNow() {
        val formatted = MarkdownFormatter.format(bodyValue.text)
        if (formatted == bodyValue.text) {
            status = "Already formatted"
        } else {
            val selection = bodyValue.selection
            setBody(formatted, selection.start, selection.end)
            status = "Formatted"
        }
    }

    suspend fun runOcr(file: File) {
        busy = "Running OCR"
        try {
            val text = OcrEngine.recognizeFile(context, file)
            if (text.isBlank()) {
                status = "OCR found no text in that image"
            } else {
                insertBlock(text)
                status = "OCR text inserted"
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            status = "OCR failed: ${e.message ?: e::class.java.simpleName}"
        } finally {
            busy = null
        }
    }

    val imagePicker = rememberLauncherForActivityResult(
        ActivityResultContracts.GetContent(),
    ) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            busy = "Adding image"
            try {
                val file = copyImageToFilesDir(context, uri, filesDir)
                lastImageName = file.name
                insertBlock("![${file.nameWithoutExtension}](images/${file.name})")
                status = "Image inserted"
            } catch (e: Exception) {
                status = "Image failed: ${e.message ?: e::class.java.simpleName}"
            } finally {
                busy = null
            }
        }
    }

    val ocrPicker = rememberLauncherForActivityResult(
        ActivityResultContracts.GetContent(),
    ) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            busy = "Adding image"
            val file = try {
                copyImageToFilesDir(context, uri, filesDir)
            } catch (e: Exception) {
                status = "Image failed: ${e.message ?: e::class.java.simpleName}"
                null
            }
            busy = null
            if (file != null) {
                lastImageName = file.name
                insertBlock("![${file.nameWithoutExtension}](images/${file.name})")
                runOcr(file)
            }
        }
    }

    fun summarise() {
        if (busy != null) return
        scope.launch {
            busy = "Summarising"
            val sourceBody = bodyValue.text
            var summary: String? = null
            if (engineState is EngineState.Ready) {
                status = "Summarising with the local GGUF model…"
                try {
                    val prompt = "Summarise the following note in at most 5 short " +
                        "bullet points, using only the note. Reply with the bullets only.\n\n" +
                        Summarizer.removeSummarySection(sourceBody).take(6000)
                    val generated = withTimeoutOrNull(45_000L) {
                        val builder = StringBuilder()
                        val templated = LlamaEngine.chatPrompt(
                            listOf(
                                "system" to "You summarise notes faithfully and briefly.",
                                "user" to prompt,
                            ),
                        ) ?: prompt
                        val result = LlamaEngine.generate(
                            templated,
                            GenParams(maxTokens = 256, temperature = 0.5f),
                        ) { chunk -> builder.append(chunk) }
                        if (result == null) null else builder.toString().trim()
                    }
                    if (generated.isNullOrBlank()) {
                        LlamaEngine.requestStop()
                    } else {
                        summary = generated.lines()
                            .filterNot {
                                it.trim().equals("## Summary", ignoreCase = true) ||
                                    it.trim().equals("Summary:", ignoreCase = true)
                            }
                            .joinToString("\n").trim()
                            .takeIf { it.isNotBlank() }
                    }
                } catch (e: CancellationException) {
                    throw e
                } catch (_: Exception) {
                    summary = null
                }
            }
            if (summary == null) {
                status = "Summarising on-device…"
                summary = withContext(Dispatchers.Default) {
                    Summarizer.summarize(sourceBody, title)
                }
            }
            val finalSummary = summary ?: "Not enough text to summarise yet."
            val updated = Summarizer.insertSummary(bodyValue.text, finalSummary)
            setBody(updated, bodyValue.selection.start, bodyValue.selection.end)
            status = "Summary inserted at the top"
            busy = null
        }
    }

    // Autosave, debounced. Auto-format (when on) runs here, only on a dirty
    // note; the formatted text feeds back through this effect and then saves,
    // with the cursor clamped into the new text.
    LaunchedEffect(title, aliasesText, bodyValue.text, autoFormat) {
        delay(600L)
        val effectiveTitle = title.trim().ifBlank { "Untitled" }
        val aliases = parsedAliases()
        val dirty = effectiveTitle != note.title ||
            aliases != note.aliases ||
            bodyValue.text != note.body
        if (!dirty) return@LaunchedEffect
        if (autoFormat) {
            val formatted = MarkdownFormatter.format(bodyValue.text)
            if (formatted != bodyValue.text) {
                val selection = bodyValue.selection
                bodyValue = TextFieldValue(
                    formatted,
                    TextRange(
                        selection.start.coerceIn(0, formatted.length),
                        selection.end.coerceIn(0, formatted.length),
                    ),
                )
                return@LaunchedEffect
            }
        }
        onSave(
            note.copy(
                title = effectiveTitle,
                aliases = aliases,
                body = bodyValue.text,
                updatedAt = System.currentTimeMillis(),
            ),
        )
        status = "Autosaved"
    }

    Column(Modifier.fillMaxSize()) {
        OutlinedTextField(
            value = title,
            onValueChange = {
                title = it
                status = "Unsaved changes…"
            },
            label = { Text("Title") },
            singleLine = true,
            textStyle = TextStyle(
                fontFamily = fontFamily,
                fontSize = (fontSize * 1.35f).sp,
                fontWeight = FontWeight.Bold,
            ),
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.height(6.dp))
        OutlinedTextField(
            value = aliasesText,
            onValueChange = {
                aliasesText = it
                status = "Unsaved changes…"
            },
            label = { Text("Aliases (comma separated)") },
            singleLine = true,
            textStyle = TextStyle(fontFamily = fontFamily, fontSize = fontSize.sp),
            modifier = Modifier.fillMaxWidth(),
        )
        Spacer(Modifier.height(6.dp))
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState()),
        ) {
            for (candidate in NoteTab.entries) {
                if (candidate == tab) {
                    Button(onClick = { tab = candidate }) { Text(candidate.name) }
                } else {
                    OutlinedButton(onClick = { tab = candidate }) { Text(candidate.name) }
                }
            }
            OutlinedButton(onClick = { showStylePanel = !showStylePanel }) { Text("Aa") }
            TextButton(onClick = { confirmDelete = true }) { Text("Delete") }
        }
        if (confirmDelete) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text("Delete this note?", style = MaterialTheme.typography.bodyMedium)
                Button(onClick = onDelete) { Text("Delete") }
                OutlinedButton(onClick = { confirmDelete = false }) { Text("Keep") }
            }
        }
        if (showStylePanel) {
            Card(Modifier.fillMaxWidth()) {
                Column(
                    Modifier.padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        for (choice in FontChoice.entries) {
                            if (choice == fontChoice) {
                                Button(onClick = { onFontChoice(choice) }) { Text(choice.label) }
                            } else {
                                OutlinedButton(onClick = { onFontChoice(choice) }) {
                                    Text(choice.label)
                                }
                            }
                        }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("Size ${fontSize.toInt()}")
                        Slider(
                            value = fontSize,
                            onValueChange = onFontSize,
                            valueRange = 13f..22f,
                            steps = 8,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Switch(checked = autoFormat, onCheckedChange = onAutoFormat)
                        Spacer(Modifier.width(8.dp))
                        Text("Auto-format markdown on autosave")
                    }
                }
            }
            Spacer(Modifier.height(6.dp))
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                if (busy != null) "$busy…" else status,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.weight(1f),
            )
        }
        if (busy != null) {
            LinearProgressIndicator(Modifier.fillMaxWidth())
            Spacer(Modifier.height(6.dp))
        }

        // Inline explain panel (replaces the old dialog).
        if (explainConcept != null) {
            Card(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(12.dp)) {
                    Text(
                        "Explain: ${explainConcept.title}",
                        style = MaterialTheme.typography.titleMedium,
                    )
                    Text(
                        when (val state = engineState) {
                            is EngineState.Ready -> "Local model: ${state.modelName} · context ${state.contextSize}"
                            is EngineState.Loading -> "Loading ${state.fileName}…"
                            is EngineState.Error -> "Model error: ${state.message}"
                            EngineState.Empty -> "No GGUF model loaded"
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Spacer(Modifier.height(6.dp))
                    Column(
                        modifier = Modifier
                            .heightIn(max = 220.dp)
                            .verticalScroll(rememberScrollState()),
                    ) {
                        Text(
                            explainText.ifEmpty {
                                if (explainRunning) "Generating locally…" else ""
                            },
                        )
                    }
                    Row(
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier.horizontalScroll(rememberScrollState()),
                    ) {
                        if (explainRunning) {
                            TextButton(onClick = onStopExplain) { Text("Stop") }
                        } else {
                            TextButton(onClick = onExplainAgain) { Text("Explain again") }
                        }
                        TextButton(onClick = { onOpenNote(explainConcept.id) }) {
                            Text("Open note")
                        }
                        TextButton(onClick = onCloseExplain, enabled = !explainRunning) {
                            Text("Close")
                        }
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
        }

        when (tab) {
            NoteTab.Edit -> {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    ToolbarButton("B") { wrapSelection("**", "**", "bold") }
                    ToolbarButton("I") { wrapSelection("*", "*", "italic") }
                    ToolbarButton("H1") { toggleLinePrefix("# ") }
                    ToolbarButton("H2") { toggleLinePrefix("## ") }
                    ToolbarButton("• List") { toggleLinePrefix("- ") }
                    ToolbarButton("1. List") { toggleLinePrefix("1. ") }
                    ToolbarButton("Quote") { toggleLinePrefix("> ") }
                    ToolbarButton("Code") { wrapSelection("`", "`", "code") }
                    ToolbarButton("Link") { wrapSelection("[", "](https://)", "link text") }
                    ToolbarButton("LaTeX") { wrapSelection("$$", "$$", "x^2 + y^2 = z^2") }
                    ToolbarButton("Table") {
                        insertBlock(
                            "| Column | Column |\n| --- | --- |\n| Cell | Cell |",
                        )
                    }
                    ToolbarButton("— Rule") { insertBlock("---") }
                }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    ToolbarButton("Image") { imagePicker.launch("image/*") }
                    ToolbarButton("OCR") {
                        val name = lastImageName
                        val file = name?.let { File(File(filesDir, "images"), it) }
                        if (file != null && file.exists()) {
                            scope.launch { runOcr(file) }
                        } else {
                            ocrPicker.launch("image/*")
                        }
                    }
                    ToolbarButton("OCR new image") { ocrPicker.launch("image/*") }
                    ToolbarButton("Summarise") { summarise() }
                    ToolbarButton("Format") { formatNow() }
                }
                OutlinedTextField(
                    value = bodyValue,
                    onValueChange = {
                        bodyValue = it
                        status = "Unsaved changes…"
                    },
                    label = { Text("Markdown") },
                    placeholder = {
                        Text("Write here. Mention another note's title and it auto-links.")
                    },
                    textStyle = TextStyle(
                        fontFamily = fontFamily,
                        fontSize = fontSize.sp,
                        lineHeight = (fontSize * 1.45f).sp,
                    ),
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f),
                )
                Spacer(Modifier.height(8.dp))
            }

            NoteTab.Preview -> {
                val linksOut = remember(previewNote, all) {
                    AutoLink.linksOut(previewNote, all)
                }
                val backlinks = remember(previewNote, all) {
                    AutoLink.backlinks(previewNote, all)
                }
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f)
                        .verticalScroll(rememberScrollState())
                        .padding(bottom = 24.dp),
                ) {
                    if (previewNote.body.isBlank()) {
                        Text(
                            "Nothing yet — switch to Edit and write.",
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    } else {
                        MarkdownView(
                            note = previewNote,
                            all = all,
                            filesDir = filesDir,
                            fontFamily = fontFamily,
                            fontSize = fontSize,
                            onConceptTap = onConceptTap,
                        )
                    }
                    Spacer(Modifier.height(16.dp))
                    HorizontalDivider()
                    Spacer(Modifier.height(8.dp))
                    Text("Links out", style = MaterialTheme.typography.titleSmall)
                    if (linksOut.isEmpty()) {
                        Text("None yet — mention another note's title and it links itself.")
                    } else {
                        linksOut.forEach { target ->
                            TextButton(onClick = { onOpenNote(target.id) }) {
                                Text(target.title)
                            }
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                    Text("Backlinks", style = MaterialTheme.typography.titleSmall)
                    if (backlinks.isEmpty()) {
                        Text("No other note mentions this one yet.")
                    } else {
                        backlinks.forEach { source ->
                            TextButton(onClick = { onOpenNote(source.id) }) {
                                Text(source.title)
                            }
                        }
                    }
                }
            }

            NoteTab.Mindmap -> {
                MindmapView(
                    note = previewNote,
                    all = all,
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f),
                )
                Spacer(Modifier.height(8.dp))
            }
        }
    }
}

@Composable
private fun ToolbarButton(label: String, onClick: () -> Unit) {
    OutlinedButton(onClick = onClick) { Text(label) }
}

// ---------------------------------------------------------------------------
// Markdown preview: headings, bold/italic, lists, quotes, code, tables,
// rules, images and LaTeX ($...$ inline, $$...$$ block). Auto-links are
// woven into prose; code and LaTeX are never linkified.
// ---------------------------------------------------------------------------

private enum class BlockKind { H1, H2, H3, Body, Bullet, Numbered, Quote }

private sealed interface RenderedBlock {
    data class TextBlock(val text: AnnotatedString, val kind: BlockKind) : RenderedBlock
    data class CodeBlock(val code: String) : RenderedBlock
    data class LatexBlock(val rendered: String) : RenderedBlock
    data class ImageBlock(val alt: String, val path: String) : RenderedBlock
    data class TableBlock(val rows: List<List<AnnotatedString>>) : RenderedBlock
    data object RuleBlock : RenderedBlock
}

private val NUMBERED = Regex("""^\d+[.)]\s+.*""")
private val IMAGE_REGEX = Regex("""!\[([^]]*)]\(([^)]+)\)""")

@Composable
private fun MarkdownView(
    note: Note,
    all: List<Note>,
    filesDir: File,
    fontFamily: FontFamily,
    fontSize: Float,
    onConceptTap: (String) -> Unit,
) {
    val linkColor = MaterialTheme.colorScheme.primary
    val codeBackground = MaterialTheme.colorScheme.surfaceVariant
    // Computed once per note/notes change: the Linker is stateful (first
    // occurrence only), so re-running it on recomposition would lose links.
    val blocks = remember(note, all, linkColor, codeBackground) {
        parseMarkdown(note.body, AutoLink.Linker(note, all), linkColor, codeBackground)
    }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        for (block in blocks) {
            when (block) {
                is RenderedBlock.CodeBlock -> Text(
                    text = block.code,
                    fontFamily = FontFamily.Monospace,
                    fontSize = (fontSize - 2f).coerceAtLeast(11f).sp,
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(codeBackground, RoundedCornerShape(8.dp))
                        .padding(12.dp),
                )
                is RenderedBlock.LatexBlock -> Text(
                    text = block.rendered,
                    fontFamily = FontFamily.Serif,
                    fontStyle = FontStyle.Italic,
                    fontSize = (fontSize * 1.15f).sp,
                    lineHeight = (fontSize * 1.6f).sp,
                    textAlign = TextAlign.Center,
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(codeBackground, RoundedCornerShape(8.dp))
                        .padding(12.dp),
                )
                is RenderedBlock.ImageBlock -> NoteImage(
                    alt = block.alt,
                    path = block.path,
                    filesDir = filesDir,
                )
                is RenderedBlock.TableBlock -> Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(codeBackground, RoundedCornerShape(8.dp))
                        .padding(6.dp),
                ) {
                    block.rows.forEachIndexed { rowIndex, row ->
                        if (rowIndex > 0) HorizontalDivider()
                        Row(Modifier.fillMaxWidth()) {
                            row.forEach { cell ->
                                ClickableAnnotatedText(
                                    text = cell,
                                    kind = BlockKind.Body,
                                    fontFamily = fontFamily,
                                    fontSize = fontSize - 1f,
                                    bold = rowIndex == 0,
                                    onConceptTap = onConceptTap,
                                    modifier = Modifier.weight(1f).padding(6.dp),
                                )
                            }
                        }
                    }
                }
                RenderedBlock.RuleBlock -> HorizontalDivider(
                    Modifier.padding(vertical = 6.dp),
                )
                is RenderedBlock.TextBlock -> ClickableAnnotatedText(
                    text = block.text,
                    kind = block.kind,
                    fontFamily = fontFamily,
                    fontSize = fontSize,
                    onConceptTap = onConceptTap,
                )
            }
        }
    }
}

@Composable
private fun NoteImage(alt: String, path: String, filesDir: File) {
    // Only the file name is honoured, so a note can never point outside
    // filesDir/images/ with a crafted path.
    val file = remember(path, filesDir) {
        File(File(filesDir, "images"), File(path).name)
    }
    val bitmap = remember(file.absolutePath, file.lastModified()) {
        decodeSampledBitmap(file, maxDimension = 1600)
    }
    Column(Modifier.fillMaxWidth()) {
        if (bitmap != null) {
            Image(
                bitmap = bitmap.asImageBitmap(),
                contentDescription = alt.ifBlank { "Note image" },
                contentScale = ContentScale.Fit,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 420.dp),
            )
        } else {
            Text(
                "[Image not found: ${alt.ifBlank { file.name }}]",
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                fontStyle = FontStyle.Italic,
            )
        }
        if (alt.isNotBlank()) {
            Text(
                alt,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

private fun decodeSampledBitmap(file: File, maxDimension: Int) =
    try {
        if (!file.exists()) {
            null
        } else {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(file.absolutePath, bounds)
            var sample = 1
            while (bounds.outWidth / (sample * 2) >= maxDimension ||
                bounds.outHeight / (sample * 2) >= maxDimension
            ) {
                sample *= 2
            }
            BitmapFactory.decodeFile(
                file.absolutePath,
                BitmapFactory.Options().apply { inSampleSize = sample },
            )
        }
    } catch (_: Exception) {
        null
    }

@Composable
private fun ClickableAnnotatedText(
    text: AnnotatedString,
    kind: BlockKind,
    fontFamily: FontFamily,
    fontSize: Float,
    onConceptTap: (String) -> Unit,
    bold: Boolean = false,
    modifier: Modifier = Modifier.fillMaxWidth(),
) {
    var layout by remember(text) { mutableStateOf<TextLayoutResult?>(null) }
    val size = when (kind) {
        BlockKind.H1 -> fontSize * 1.7f
        BlockKind.H2 -> fontSize * 1.35f
        BlockKind.H3 -> fontSize * 1.15f
        else -> fontSize
    }
    val style = TextStyle(
        fontFamily = fontFamily,
        fontSize = size.sp,
        lineHeight = (size * 1.4f).sp,
        fontWeight = if (bold || kind == BlockKind.H1 || kind == BlockKind.H2 ||
            kind == BlockKind.H3
        ) {
            FontWeight.Bold
        } else {
            FontWeight.Normal
        },
        fontStyle = if (kind == BlockKind.Quote) FontStyle.Italic else FontStyle.Normal,
    )
    val indent = when (kind) {
        BlockKind.Bullet, BlockKind.Numbered, BlockKind.Quote -> 12.dp
        else -> 0.dp
    }
    Text(
        text = text,
        style = style,
        onTextLayout = { layout = it },
        modifier = modifier
            .padding(start = indent)
            .pointerInput(text) {
                detectTapGestures { position ->
                    val offset = layout?.getOffsetForPosition(position)
                        ?: return@detectTapGestures
                    text.getStringAnnotations("note", offset, offset)
                        .firstOrNull()
                        ?.let { onConceptTap(it.item) }
                }
            },
    )
}

private fun parseMarkdown(
    body: String,
    linker: AutoLink.Linker,
    linkColor: Color,
    codeBackground: Color,
): List<RenderedBlock> {
    val blocks = ArrayList<RenderedBlock>()
    val paragraph = StringBuilder()
    val lines = body.lines()

    fun inline(text: String): AnnotatedString =
        inlineAnnotated(text, linker, linkColor, codeBackground)

    fun flushParagraph() {
        val text = paragraph.toString().trim()
        paragraph.clear()
        if (text.isNotEmpty()) {
            blocks += RenderedBlock.TextBlock(inline(text), BlockKind.Body)
        }
    }

    var i = 0
    while (i < lines.size) {
        val line = lines[i].trimEnd()
        val trimmed = line.trim()
        when {
            trimmed.startsWith("```") -> {
                flushParagraph()
                val code = StringBuilder()
                i++
                while (i < lines.size && !lines[i].trim().startsWith("```")) {
                    code.append(lines[i].trimEnd()).append('\n')
                    i++
                }
                blocks += RenderedBlock.CodeBlock(code.toString().trimEnd('\n'))
            }
            trimmed.startsWith("$$") -> {
                flushParagraph()
                val singleLine = trimmed.length > 4 && trimmed.endsWith("$$")
                val latex = if (singleLine) {
                    trimmed.removePrefix("$$").removeSuffix("$$")
                } else {
                    val collected = StringBuilder(trimmed.removePrefix("$$"))
                    i++
                    while (i < lines.size && !lines[i].contains("$$")) {
                        collected.append('\n').append(lines[i])
                        i++
                    }
                    if (i < lines.size) {
                        collected.append('\n')
                            .append(lines[i].substringBefore("$$"))
                    }
                    collected.toString()
                }
                blocks += RenderedBlock.LatexBlock(Latex.toUnicode(latex))
            }
            trimmed.isEmpty() -> flushParagraph()
            isTableStart(lines, i) -> {
                flushParagraph()
                val rows = ArrayList<List<AnnotatedString>>()
                var first = true
                while (i < lines.size && isTableRow(lines[i].trim())) {
                    if (!first && isTableSeparator(lines[i].trim())) {
                        // Separator row: styling only, not content.
                    } else {
                        rows += tableCells(lines[i].trim()).map { inline(it) }
                    }
                    first = false
                    i++
                }
                blocks += RenderedBlock.TableBlock(rows)
                continue
            }
            trimmed == "---" || trimmed == "***" || trimmed == "___" -> {
                flushParagraph()
                blocks += RenderedBlock.RuleBlock
            }
            IMAGE_REGEX.containsMatchIn(trimmed) -> {
                flushParagraph()
                var rest = trimmed
                while (true) {
                    val match = IMAGE_REGEX.find(rest) ?: break
                    val before = rest.substring(0, match.range.first).trim()
                    if (before.isNotEmpty()) {
                        blocks += RenderedBlock.TextBlock(inline(before), BlockKind.Body)
                    }
                    blocks += RenderedBlock.ImageBlock(
                        alt = match.groupValues[1],
                        path = match.groupValues[2].trim(),
                    )
                    rest = rest.substring(match.range.last + 1)
                }
                if (rest.isNotBlank()) {
                    blocks += RenderedBlock.TextBlock(inline(rest.trim()), BlockKind.Body)
                }
            }
            trimmed.startsWith("#") -> {
                flushParagraph()
                val level = trimmed.takeWhile { it == '#' }.length
                val text = trimmed.drop(level).trim()
                val kind = when (level) {
                    1 -> BlockKind.H1
                    2 -> BlockKind.H2
                    else -> BlockKind.H3
                }
                if (text.isNotEmpty()) {
                    blocks += RenderedBlock.TextBlock(inline(text), kind)
                }
            }
            trimmed.startsWith("- ") || trimmed.startsWith("* ") ||
                trimmed.startsWith("+ ") -> {
                flushParagraph()
                val content = trimmed.drop(2)
                val rendered = when {
                    content.startsWith("[ ] ") -> "☐  " + content.drop(4)
                    content.startsWith("[x] ") || content.startsWith("[X] ") ->
                        "☑  " + content.drop(4)
                    else -> "•  $content"
                }
                blocks += RenderedBlock.TextBlock(inline(rendered), BlockKind.Bullet)
            }
            NUMBERED.matches(trimmed) -> {
                flushParagraph()
                blocks += RenderedBlock.TextBlock(inline(trimmed), BlockKind.Numbered)
            }
            trimmed.startsWith(">") -> {
                flushParagraph()
                blocks += RenderedBlock.TextBlock(
                    inline(trimmed.drop(1).trim()),
                    BlockKind.Quote,
                )
            }
            else -> {
                if (paragraph.isNotEmpty()) paragraph.append(' ')
                paragraph.append(trimmed)
            }
        }
        i++
    }
    flushParagraph()
    return blocks
}

private fun isTableRow(trimmed: String): Boolean =
    trimmed.startsWith("|") && trimmed.endsWith("|") && trimmed.length > 1

private fun tableCells(row: String): List<String> =
    row.removePrefix("|").removeSuffix("|").split("|").map { it.trim() }

private fun isTableSeparator(trimmed: String): Boolean =
    isTableRow(trimmed) &&
        tableCells(trimmed).all { it.matches(Regex(""":?-{1,}:?""")) }

private fun isTableStart(lines: List<String>, index: Int): Boolean =
    isTableRow(lines[index].trim()) &&
        index + 1 < lines.size &&
        isTableSeparator(lines[index + 1].trim())

/**
 * Inline **bold**, *italic*, `code`, [links](url), ![images](path) as a
 * label, and $LaTeX$ — with auto-links in everything except code/LaTeX.
 */
private fun inlineAnnotated(
    text: String,
    linker: AutoLink.Linker,
    linkColor: Color,
    codeBackground: Color,
): AnnotatedString = buildAnnotatedString {
    val builder = this
    var i = 0
    val plain = StringBuilder()

    fun flushPlain() {
        if (plain.isNotEmpty()) {
            builder.appendSegments(linker.linkify(plain.toString()), SpanStyle(), linkColor)
            plain.clear()
        }
    }

    while (i < text.length) {
        when {
            text.startsWith("**", i) || text.startsWith("__", i) -> {
                val marker = text.substring(i, i + 2)
                val close = text.indexOf(marker, i + 2)
                if (close < 0) {
                    plain.append(text[i])
                    i++
                } else {
                    flushPlain()
                    appendSegments(
                        linker.linkify(text.substring(i + 2, close)),
                        SpanStyle(fontWeight = FontWeight.Bold),
                        linkColor,
                    )
                    i = close + 2
                }
            }
            text[i] == '`' -> {
                val close = text.indexOf('`', i + 1)
                if (close < 0) {
                    plain.append(text[i])
                    i++
                } else {
                    flushPlain()
                    withStyle(
                        SpanStyle(
                            fontFamily = FontFamily.Monospace,
                            background = codeBackground,
                        ),
                    ) {
                        append(text.substring(i + 1, close))
                    }
                    i = close + 1
                }
            }
            text.startsWith("$$", i) || text[i] == '$' -> {
                val marker = if (text.startsWith("$$", i)) "$$" else "$"
                val close = text.indexOf(marker, i + marker.length)
                if (close < 0 || close == i + marker.length) {
                    plain.append(text[i])
                    i++
                } else {
                    flushPlain()
                    withStyle(
                        SpanStyle(
                            fontFamily = FontFamily.Serif,
                            fontStyle = FontStyle.Italic,
                        ),
                    ) {
                        append(Latex.toUnicode(text.substring(i + marker.length, close)))
                    }
                    i = close + marker.length
                }
            }
            text.startsWith("![", i) -> {
                val match = IMAGE_REGEX.find(text, i)
                if (match == null || match.range.first != i) {
                    plain.append(text[i])
                    i++
                } else {
                    flushPlain()
                    withStyle(SpanStyle(fontStyle = FontStyle.Italic)) {
                        append("[Image: ${match.groupValues[1].ifBlank { "image" }}]")
                    }
                    i = match.range.last + 1
                }
            }
            text[i] == '[' -> {
                val closeBracket = text.indexOf(']', i + 1)
                val closeParen = if (closeBracket > i &&
                    text.getOrNull(closeBracket + 1) == '('
                ) {
                    text.indexOf(')', closeBracket + 2)
                } else {
                    -1
                }
                if (closeBracket < 0 || closeParen < 0) {
                    plain.append(text[i])
                    i++
                } else {
                    flushPlain()
                    appendSegments(
                        linker.linkify(text.substring(i + 1, closeBracket)),
                        SpanStyle(
                            color = linkColor,
                            textDecoration = TextDecoration.Underline,
                        ),
                        linkColor,
                    )
                    i = closeParen + 1
                }
            }
            (text[i] == '*' || text[i] == '_') &&
                i + 1 < text.length && !text[i + 1].isWhitespace() -> {
                val close = text.indexOf(text[i], i + 1)
                if (close < 0 || close == i + 1) {
                    plain.append(text[i])
                    i++
                } else {
                    flushPlain()
                    appendSegments(
                        linker.linkify(text.substring(i + 1, close)),
                        SpanStyle(fontStyle = FontStyle.Italic),
                        linkColor,
                    )
                    i = close + 1
                }
            }
            else -> {
                plain.append(text[i])
                i++
            }
        }
    }
    flushPlain()
}

private fun AnnotatedString.Builder.appendSegments(
    segments: List<LinkSegment>,
    baseStyle: SpanStyle,
    linkColor: Color,
) {
    for (segment in segments) {
        if (segment.targetId == null) {
            withStyle(baseStyle) { append(segment.text) }
        } else {
            pushStringAnnotation("note", segment.targetId)
            withStyle(
                baseStyle.copy(
                    color = linkColor,
                    textDecoration = TextDecoration.Underline,
                ),
            ) { append(segment.text) }
            pop()
        }
    }
}

// ---------------------------------------------------------------------------
// File handling: GGUF models and note images, both in app-private storage.
// ---------------------------------------------------------------------------

private fun findCopiedModel(filesDir: File): File? =
    File(filesDir, "models")
        .listFiles { file -> file.isFile && file.name.endsWith(".gguf", ignoreCase = true) }
        ?.maxByOrNull { it.lastModified() }

/**
 * Copies a picked image into filesDir/images/ so the note's
 * `![](images/name)` reference keeps working after the picker grant expires.
 */
private suspend fun copyImageToFilesDir(
    context: Context,
    uri: Uri,
    filesDir: File,
): File = withContext(Dispatchers.IO) {
    val extension = when (context.contentResolver.getType(uri)) {
        "image/png" -> "png"
        "image/webp" -> "webp"
        "image/gif" -> "gif"
        else -> "jpg"
    }
    val imagesDir = File(filesDir, "images").apply { mkdirs() }
    val destination = File(imagesDir, "img_${System.currentTimeMillis()}.$extension")
    val input = context.contentResolver.openInputStream(uri)
        ?: throw IllegalStateException("Could not open the picked image")
    input.use { stream ->
        destination.outputStream().use { output -> stream.copyTo(output) }
    }
    destination
}

/**
 * Copies the picked .gguf into app-private storage. llama.cpp needs a real
 * file path, which a SAF content URI does not provide, so the copy is
 * required — same reason PocketLLM keeps models in its own storage.
 */
private suspend fun copyModelToFilesDir(
    context: Context,
    uri: Uri,
    filesDir: File,
    onProgress: (Long) -> Unit,
): File = withContext(Dispatchers.IO) {
    var displayName = "model.gguf"
    context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
        ?.use { cursor ->
            if (cursor.moveToFirst()) {
                cursor.getString(0)?.takeIf { it.isNotBlank() }?.let { displayName = it }
            }
        }
    val safeName = displayName.replace(Regex("""[^A-Za-z0-9._-]"""), "_")
        .ifBlank { "model.gguf" }
    val modelsDir = File(filesDir, "models").apply { mkdirs() }
    val destination = File(modelsDir, safeName)
    val input = context.contentResolver.openInputStream(uri)
        ?: throw IllegalStateException("Could not open the picked file")
    input.use { stream ->
        destination.outputStream().use { output ->
            val buffer = ByteArray(1024 * 1024)
            var copied = 0L
            while (true) {
                val read = stream.read(buffer)
                if (read < 0) break
                output.write(buffer, 0, read)
                copied += read
                if (copied % (16L * 1024 * 1024) < buffer.size) onProgress(copied)
            }
            onProgress(copied)
        }
    }
    destination
}
