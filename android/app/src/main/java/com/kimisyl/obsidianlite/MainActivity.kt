package com.kimisyl.obsidianlite

/*
 * Obsidian Lite for Android: markdown notes that link themselves, plus
 * tap-to-explain from a local GGUF model. No server, no account, no network
 * permission — notes live in filesDir/notes.json and the model is copied
 * into filesDir/models/ via the Storage Access Framework.
 *
 * Local inference shape adapted from Kimi-syl/PocketLLM; see LlamaEngine.kt
 * and LlamaBridge.kt. The native side is currently a stub (llama.cpp not
 * vendored yet), so loading a model honestly reports failure until then.
 */

import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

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
    data class Detail(val noteId: String) : Screen
    /** [noteId] null means creating a new note. */
    data class Edit(val noteId: String?) : Screen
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

    // Tap-to-explain state.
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
                "Pick a .gguf model under Local AI first.\n\n" +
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
                        TextButton(onClick = { screen = Screen.Edit(null) }) { Text("+ New") }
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
                                            .firstOrNull { it.isNotBlank() && !it.startsWith("#") }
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
                        NoteDetail(
                            note = note,
                            all = notes,
                            onConceptTap = { id ->
                                notes.firstOrNull { it.id == id }?.let { startExplain(it) }
                            },
                            onOpenNote = { id -> screen = Screen.Detail(id) },
                            onEdit = { screen = Screen.Edit(note.id) },
                            onDelete = {
                                persist(notes.filter { it.id != note.id })
                                screen = Screen.List
                            },
                        )
                    }
                }

                is Screen.Edit -> {
                    NoteEditor(
                        existing = notes.firstOrNull { it.id == current.noteId },
                        onCancel = {
                            screen = current.noteId?.let { Screen.Detail(it) } ?: Screen.List
                        },
                        onSave = { title, aliases, body ->
                            val id = current.noteId ?: newNoteId()
                            val saved = Note(
                                id = id,
                                title = title.ifBlank { "Untitled" },
                                aliases = aliases,
                                body = body,
                                updatedAt = System.currentTimeMillis(),
                            )
                            persist(
                                if (current.noteId == null) listOf(saved) + notes
                                else notes.map { if (it.id == id) saved else it },
                            )
                            screen = Screen.Detail(id)
                        },
                    )
                }
            }
        }
    }

    // Tap-to-explain dialog.
    val concept = notes.firstOrNull { it.id == explainConceptId }
    if (concept != null) {
        AlertDialog(
            onDismissRequest = { if (!explainRunning) explainConceptId = null },
            title = { Text("Explain: ${concept.title}") },
            text = {
                Column(
                    modifier = Modifier
                        .heightIn(max = 420.dp)
                        .verticalScroll(rememberScrollState()),
                ) {
                    Text(
                        when (val state = engineState) {
                            is EngineState.Ready -> "Local model: ${state.modelName} · context ${state.contextSize}"
                            is EngineState.Loading -> "Loading ${state.fileName}…"
                            is EngineState.Error -> "Model error: ${state.message}"
                            EngineState.Empty -> "No model loaded"
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    Spacer(Modifier.height(8.dp))
                    Text(explainText.ifEmpty { if (explainRunning) "Generating locally…" else "" })
                }
            },
            confirmButton = {
                Row {
                    if (explainRunning) {
                        TextButton(onClick = { LlamaEngine.requestStop() }) { Text("Stop") }
                    } else {
                        TextButton(onClick = { startExplain(concept) }) { Text("Explain again") }
                    }
                    TextButton(
                        onClick = {
                            explainConceptId = null
                            screen = Screen.Detail(concept.id)
                        },
                    ) { Text("Open note") }
                }
            },
            dismissButton = {
                TextButton(
                    onClick = { explainConceptId = null },
                    enabled = !explainRunning,
                ) { Text("Close") }
            },
        )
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
                when (val state = engineState) {
                    EngineState.Empty ->
                        copiedModel?.let { "Model copied: ${it.name} (not loaded)" }
                            ?: "No model yet. Pick a small .gguf instruct model (roughly 0.5B–3B, Q4)."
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

@Composable
private fun NoteDetail(
    note: Note,
    all: List<Note>,
    onConceptTap: (String) -> Unit,
    onOpenNote: (String) -> Unit,
    onEdit: () -> Unit,
    onDelete: () -> Unit,
) {
    var confirmDelete by remember(note.id) { mutableStateOf(false) }
    val linksOut = remember(note, all) { AutoLink.linksOut(note, all) }
    val backlinks = remember(note, all) { AutoLink.backlinks(note, all) }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(bottom = 24.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(onClick = onEdit) { Text("Edit") }
            OutlinedButton(onClick = { confirmDelete = true }) { Text("Delete") }
        }
        if (note.aliases.isNotEmpty()) {
            Spacer(Modifier.height(4.dp))
            Text(
                "Aliases: ${note.aliases.joinToString(", ")}",
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Spacer(Modifier.height(8.dp))
        MarkdownView(note = note, all = all, onConceptTap = onConceptTap)

        Spacer(Modifier.height(16.dp))
        HorizontalDivider()
        Spacer(Modifier.height(8.dp))
        Text("Links out", style = MaterialTheme.typography.titleSmall)
        if (linksOut.isEmpty()) {
            Text("None yet — mention another note's title and it links itself.")
        } else {
            linksOut.forEach { target ->
                TextButton(onClick = { onOpenNote(target.id) }) { Text(target.title) }
            }
        }
        Spacer(Modifier.height(8.dp))
        Text("Backlinks", style = MaterialTheme.typography.titleSmall)
        if (backlinks.isEmpty()) {
            Text("No other note mentions this one yet.")
        } else {
            backlinks.forEach { source ->
                TextButton(onClick = { onOpenNote(source.id) }) { Text(source.title) }
            }
        }
    }

    if (confirmDelete) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text("Delete \"${note.title}\"?") },
            text = { Text("This cannot be undone.") },
            confirmButton = {
                TextButton(onClick = onDelete) { Text("Delete") }
            },
            dismissButton = {
                TextButton(onClick = { confirmDelete = false }) { Text("Cancel") }
            },
        )
    }
}

@Composable
private fun NoteEditor(
    existing: Note?,
    onCancel: () -> Unit,
    onSave: (title: String, aliases: List<String>, body: String) -> Unit,
) {
    var title by remember(existing?.id) { mutableStateOf(existing?.title ?: "") }
    var aliases by remember(existing?.id) {
        mutableStateOf(existing?.aliases?.joinToString(", ") ?: "")
    }
    var body by remember(existing?.id) {
        mutableStateOf(
            existing?.body
                ?: "# Untitled note\n\nWrite here. Mention GDP or value added and it will auto-link.",
        )
    }
    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            if (existing == null) "New note" else "Edit note",
            style = MaterialTheme.typography.titleLarge,
        )
        OutlinedTextField(
            value = title,
            onValueChange = { title = it },
            label = { Text("Title") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = aliases,
            onValueChange = { aliases = it },
            label = { Text("Aliases (comma separated)") },
            singleLine = true,
            modifier = Modifier.fillMaxWidth(),
        )
        OutlinedTextField(
            value = body,
            onValueChange = { body = it },
            label = { Text("Markdown body") },
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 280.dp),
        )
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Button(
                onClick = {
                    onSave(
                        title.trim(),
                        aliases.split(",").map { it.trim() }
                            .filter { it.isNotEmpty() }.distinct(),
                        body,
                    )
                },
            ) { Text("Save") }
            OutlinedButton(onClick = onCancel) { Text("Cancel") }
        }
    }
}

// ---------------------------------------------------------------------------
// Simple markdown rendering: headings, bold, lists, blockquotes, inline code
// and fenced code blocks. Auto-links are woven into the plain/bold text;
// code is never linkified.
// ---------------------------------------------------------------------------

private enum class BlockKind { H1, H2, H3, Body, Bullet, Numbered, Quote }

private sealed interface RenderedBlock {
    data class TextBlock(val text: AnnotatedString, val kind: BlockKind) : RenderedBlock
    data class CodeBlock(val code: String) : RenderedBlock
}

@Composable
private fun MarkdownView(note: Note, all: List<Note>, onConceptTap: (String) -> Unit) {
    val linkColor = MaterialTheme.colorScheme.primary
    // Computed once per note/notes change: the Linker is stateful (first
    // occurrence only), so re-running it on recomposition would lose links.
    val blocks = remember(note, all, linkColor) {
        parseMarkdown(note.body, AutoLink.Linker(note, all), linkColor)
    }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        for (block in blocks) {
            when (block) {
                is RenderedBlock.CodeBlock -> Text(
                    text = block.code,
                    fontFamily = FontFamily.Monospace,
                    fontSize = 13.sp,
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(
                            MaterialTheme.colorScheme.surfaceVariant,
                            RoundedCornerShape(8.dp),
                        )
                        .padding(12.dp),
                )
                is RenderedBlock.TextBlock -> ClickableAnnotatedText(
                    text = block.text,
                    kind = block.kind,
                    onConceptTap = onConceptTap,
                )
            }
        }
    }
}

@Composable
private fun ClickableAnnotatedText(
    text: AnnotatedString,
    kind: BlockKind,
    onConceptTap: (String) -> Unit,
) {
    var layout by remember(text) { mutableStateOf<TextLayoutResult?>(null) }
    val style = when (kind) {
        BlockKind.H1 -> MaterialTheme.typography.headlineMedium
        BlockKind.H2 -> MaterialTheme.typography.titleLarge
        BlockKind.H3 -> MaterialTheme.typography.titleMedium
        BlockKind.Quote -> MaterialTheme.typography.bodyLarge.copy(fontStyle = FontStyle.Italic)
        else -> MaterialTheme.typography.bodyLarge
    }
    Text(
        text = text,
        style = style,
        onTextLayout = { layout = it },
        modifier = Modifier
            .fillMaxWidth()
            .pointerInput(text) {
                detectTapGestures { position ->
                    val offset = layout?.getOffsetForPosition(position) ?: return@detectTapGestures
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
): List<RenderedBlock> {
    val blocks = ArrayList<RenderedBlock>()
    val paragraph = StringBuilder()
    var inFence = false
    val code = StringBuilder()

    fun flushParagraph() {
        val text = paragraph.toString().trim()
        paragraph.clear()
        if (text.isNotEmpty()) {
            blocks += RenderedBlock.TextBlock(
                inlineAnnotated(text, linker, linkColor),
                BlockKind.Body,
            )
        }
    }

    for (rawLine in body.lines()) {
        val line = rawLine.trimEnd()
        val trimmed = line.trim()
        when {
            trimmed.startsWith("```") -> {
                if (inFence) {
                    blocks += RenderedBlock.CodeBlock(code.toString().trimEnd('\n'))
                    code.clear()
                    inFence = false
                } else {
                    flushParagraph()
                    inFence = true
                }
            }
            inFence -> code.append(line).append('\n')
            trimmed.isEmpty() -> flushParagraph()
            trimmed.startsWith("#") -> {
                flushParagraph()
                val level = trimmed.takeWhile { it == '#' }.length
                val text = trimmed.drop(level).trim()
                val kind = when (level) {
                    1 -> BlockKind.H1
                    2 -> BlockKind.H2
                    else -> BlockKind.H3
                }
                blocks += RenderedBlock.TextBlock(
                    inlineAnnotated(text, linker, linkColor),
                    kind,
                )
            }
            trimmed.startsWith("- ") || trimmed.startsWith("* ") -> {
                flushParagraph()
                blocks += RenderedBlock.TextBlock(
                    inlineAnnotated("•  " + trimmed.drop(2), linker, linkColor),
                    BlockKind.Bullet,
                )
            }
            NUMBERED.matches(trimmed) -> {
                flushParagraph()
                blocks += RenderedBlock.TextBlock(
                    inlineAnnotated(trimmed, linker, linkColor),
                    BlockKind.Numbered,
                )
            }
            trimmed.startsWith(">") -> {
                flushParagraph()
                blocks += RenderedBlock.TextBlock(
                    inlineAnnotated(trimmed.drop(1).trim(), linker, linkColor),
                    BlockKind.Quote,
                )
            }
            else -> {
                if (paragraph.isNotEmpty()) paragraph.append(' ')
                paragraph.append(trimmed)
            }
        }
    }
    flushParagraph()
    if (inFence && code.isNotEmpty()) {
        blocks += RenderedBlock.CodeBlock(code.toString().trimEnd('\n'))
    }
    return blocks
}

private val NUMBERED = Regex("""^\d+[.)]\s+.*""")

/** Inline **bold** and `code`, with auto-links in everything except code. */
private fun inlineAnnotated(
    text: String,
    linker: AutoLink.Linker,
    linkColor: Color,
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
            text.startsWith("**", i) -> {
                val close = text.indexOf("**", i + 2)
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
                    withStyle(SpanStyle(fontFamily = FontFamily.Monospace)) {
                        append(text.substring(i + 1, close))
                    }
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
// Model file handling (Storage Access Framework -> filesDir/models/)
// ---------------------------------------------------------------------------

private fun findCopiedModel(filesDir: File): File? =
    File(filesDir, "models")
        .listFiles { file -> file.isFile && file.name.endsWith(".gguf", ignoreCase = true) }
        ?.maxByOrNull { it.lastModified() }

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
