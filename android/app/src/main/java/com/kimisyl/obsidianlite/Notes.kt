package com.kimisyl.obsidianlite

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/**
 * One markdown note. [aliases] are extra names the auto-linker matches, e.g.
 * "Gross Domestic Product" for the note titled "GDP".
 */
data class Note(
    val id: String,
    val title: String,
    val aliases: List<String> = emptyList(),
    val body: String = "",
    val updatedAt: Long = System.currentTimeMillis(),
) {
    /** Title plus aliases, trimmed and de-duplicated (case-insensitive). */
    fun terms(): List<String> {
        val seen = HashSet<String>()
        return (listOf(title) + aliases)
            .map { it.trim() }
            .filter { it.isNotEmpty() && seen.add(it.lowercase()) }
    }

    fun matches(query: String): Boolean {
        val q = query.trim().lowercase()
        if (q.isEmpty()) return true
        return title.lowercase().contains(q) ||
            aliases.any { it.lowercase().contains(q) } ||
            body.lowercase().contains(q)
    }
}

fun newNoteId(): String = UUID.randomUUID().toString()

/**
 * Persists all notes as one JSON file in app-private storage
 * (`filesDir/notes.json`). Writes go to a temp file first and are renamed
 * over the old file, so a crash mid-save cannot truncate the notes.
 *
 * JSON shape: `{ "version": 1, "notes": [ {id,title,aliases,body,updatedAt} ] }`
 * using org.json, which ships with Android.
 */
class NoteStore(private val file: File) {

    /** Loads notes, seeding the Econ starter set on first run. */
    fun load(): List<Note> {
        if (!file.exists()) {
            val seed = seedNotes()
            save(seed)
            return seed
        }
        return try {
            val root = JSONObject(file.readText(Charsets.UTF_8))
            val array = root.optJSONArray("notes") ?: JSONArray()
            buildList {
                for (i in 0 until array.length()) {
                    val obj = array.optJSONObject(i) ?: continue
                    val aliases = obj.optJSONArray("aliases") ?: JSONArray()
                    add(
                        Note(
                            id = obj.optString("id").ifBlank { newNoteId() },
                            title = obj.optString("title", "Untitled"),
                            aliases = buildList {
                                for (j in 0 until aliases.length()) {
                                    aliases.optString(j).trim()
                                        .takeIf { it.isNotEmpty() }?.let { add(it) }
                                }
                            },
                            body = obj.optString("body"),
                            updatedAt = obj.optLong("updatedAt", 0L),
                        ),
                    )
                }
            }
        } catch (_: Exception) {
            // Corrupt file: keep it for manual recovery instead of wiping it,
            // and start again from the seed notes.
            runCatching { file.copyTo(File(file.parentFile, "notes.corrupt.json"), overwrite = true) }
            val seed = seedNotes()
            save(seed)
            seed
        }
    }

    fun save(notes: List<Note>) {
        val array = JSONArray()
        for (note in notes) {
            array.put(
                JSONObject()
                    .put("id", note.id)
                    .put("title", note.title)
                    .put("aliases", JSONArray(note.aliases))
                    .put("body", note.body)
                    .put("updatedAt", note.updatedAt),
            )
        }
        val root = JSONObject().put("version", 1).put("notes", array)
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, file.name + ".tmp")
        tmp.writeText(root.toString(2), Charsets.UTF_8)
        if (!tmp.renameTo(file)) {
            // Rename can fail across filesystems; fall back to a direct write.
            file.writeText(root.toString(2), Charsets.UTF_8)
            tmp.delete()
        }
    }
}

/**
 * Starter notes (same set as the web version) so auto-linking, backlinks and
 * tap-to-explain can be verified immediately: every note mentions the others.
 */
fun seedNotes(): List<Note> = listOf(
    Note(
        id = "gdp",
        title = "GDP",
        aliases = listOf("Gross Domestic Product"),
        body = """
            # GDP

            **GDP** is the total value added produced within an economy during a period.

            Exports can be larger than the contribution to GDP because imported inputs are deducted and only local value added counts. Re-exports also need care: the full re-export value is not local production.

            GNI differs from GDP because GNI includes net factor income from abroad. The visible trade balance is only one part of expenditure and trade.

            > Production location decides GDP; ownership and income flows matter for GNI.
        """.trimIndent(),
    ),
    Note(
        id = "gni",
        title = "GNI",
        aliases = listOf("Gross National Income"),
        body = """
            # GNI

            **GNI** starts with GDP and adds net factor income received from abroad, then subtracts factor income paid abroad.

            A foreign airline paying rent for premises in Hong Kong contributes to Hong Kong GDP because the rental service is produced there. Whether the income stays with residents affects GNI.

            Value added is still the production measure underneath both concepts.
        """.trimIndent(),
    ),
    Note(
        id = "value-added",
        title = "Value Added",
        aliases = listOf("value added"),
        body = """
            # Value Added

            **Value added** is output value minus intermediate consumption.

            If a firm exports goods but uses imported raw materials, GDP counts only the firm's value added, not the full export value. The same logic applies to re-exports: local transport, storage and trading margins may count, but the imported goods themselves were not produced locally.

            This is why GDP is a production measure rather than a sales total.
        """.trimIndent(),
    ),
    Note(
        id = "re-exports",
        title = "Re-exports",
        aliases = listOf("re-exports", "re-export"),
        body = """
            # Re-exports

            **Re-exports** are goods imported and then exported again, often with little or no transformation.

            Their full value should not be counted as local GDP. Only local value added, such as logistics and trading services, is local production.

            Re-exports can make the visible trade balance look large even when local production is much smaller.
        """.trimIndent(),
    ),
    Note(
        id = "visible-trade",
        title = "Visible Trade",
        aliases = listOf("visible trade balance", "visible trade"),
        body = """
            # Visible Trade

            The **visible trade balance** is exports of goods minus imports of goods.

            It includes re-exports, so it is not the same as GDP. Imported inputs and goods produced in earlier years also mean export value can exceed current local value added.

            GNI is broader in a different way because it follows residents' income rather than only goods trade.
        """.trimIndent(),
    ),
)
