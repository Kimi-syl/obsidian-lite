package com.kimisyl.obsidianlite

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * Mindmap view of a note: title at the root, headings and nested bullets as
 * branches, auto-linked notes under a "Links" branch. Rendered as a
 * left-to-right tree (Canvas connectors + node boxes) that scrolls both ways.
 */

data class MindNode(val label: String, val children: List<MindNode> = emptyList())

private class MutableMindNode(val label: String) {
    val children = ArrayList<MutableMindNode>()
    fun freeze(): MindNode = MindNode(label, children.map { it.freeze() })
}

private val bulletLine = Regex("""^([ \t]*)(?:[-*+]|\d+[.)])[ \t]+(.*)$""")
private const val MAX_MINDMAP_NODES = 140

fun buildMindmap(note: Note, all: List<Note>): MindNode {
    val root = MutableMindNode(note.title.ifBlank { "Untitled" })
    var nodeCount = 1
    // Stack of (heading level, node); the root acts as level 0.
    val headingStack = ArrayList<Pair<Int, MutableMindNode>>()
    headingStack += 0 to root
    // Stack of (indent level, node) for nested bullets under the heading.
    val bulletStack = ArrayList<Pair<Int, MutableMindNode>>()
    var inFence = false

    fun addChild(parent: MutableMindNode, label: String): MutableMindNode? {
        if (nodeCount >= MAX_MINDMAP_NODES || label.isBlank()) return null
        val child = MutableMindNode(label)
        parent.children += child
        nodeCount++
        return child
    }

    for (rawLine in note.body.lines()) {
        val line = rawLine.trimEnd()
        val trimmed = line.trim()
        when {
            trimmed.startsWith("```") -> inFence = !inFence
            inFence || trimmed.isEmpty() -> Unit
            trimmed.startsWith("#") -> {
                val level = trimmed.takeWhile { it == '#' }.length
                val text = cleanLabel(trimmed.drop(level))
                bulletStack.clear()
                if (level == 1 && text.equals(root.label, ignoreCase = true)) {
                    // The note's own H1 is the root; do not duplicate it.
                    headingStack.clear()
                    headingStack += 0 to root
                } else if (text.isNotEmpty()) {
                    while (headingStack.size > 1 && headingStack.last().first >= level) {
                        headingStack.removeAt(headingStack.lastIndex)
                    }
                    val node = addChild(headingStack.last().second, text)
                    if (node != null) headingStack += level to node
                }
            }
            bulletLine.matches(line) -> {
                val match = bulletLine.matchEntire(line)!!
                val indent = match.groupValues[1].replace("\t", "  ").length / 2
                val text = cleanLabel(match.groupValues[2])
                while (bulletStack.isNotEmpty() && bulletStack.last().first >= indent) {
                    bulletStack.removeAt(bulletStack.lastIndex)
                }
                val parent = bulletStack.lastOrNull()?.second ?: headingStack.last().second
                val node = addChild(parent, text)
                if (node != null) bulletStack += indent to node
            }
            else -> Unit // paragraphs stay in the note, not the map
        }
    }

    val linked = AutoLink.linksOut(note, all)
    if (linked.isNotEmpty()) {
        val linksNode = addChild(root, "Links")
        if (linksNode != null) {
            for (target in linked) addChild(linksNode, target.title)
        }
    }
    return root.freeze()
}

private fun cleanLabel(text: String): String = text
    .replace(Regex("""!\[[^]]*]\([^)]*\)"""), "")
    .replace(Regex("""\[([^]]*)]\([^)]*\)"""), "$1")
    .replace("**", "").replace("__", "").replace("`", "")
    .replace(Regex("""^\[[ xX]]\s+"""), "")
    .trim()
    .take(80)

private class PlacedNode(
    val label: String,
    val depth: Int,
    val x: Float,
    var y: Float,
    val children: List<PlacedNode>,
)

private const val NODE_WIDTH = 180f
private const val NODE_HEIGHT = 44f
private const val COLUMN_STEP = 216f
private const val ROW_STEP = 58f

@Composable
fun MindmapView(note: Note, all: List<Note>, modifier: Modifier = Modifier) {
    val root = remember(note, all) { buildMindmap(note, all) }
    val layout = remember(root) {
        var nextRow = 0f
        fun place(node: MindNode, depth: Int): PlacedNode {
            val children = node.children.map { place(it, depth + 1) }
            val y = if (children.isEmpty()) {
                val row = nextRow
                nextRow += ROW_STEP
                row
            } else {
                (children.first().y + children.last().y) / 2f
            }
            return PlacedNode(node.label, depth, depth * COLUMN_STEP, y, children)
        }
        place(root, 0)
    }
    val flat = remember(layout) {
        val out = ArrayList<PlacedNode>()
        fun walk(node: PlacedNode) {
            out += node
            node.children.forEach(::walk)
        }
        walk(layout)
        out
    }
    val widthDp = ((flat.maxOfOrNull { it.x } ?: 0f) + NODE_WIDTH + 24f).dp
    val heightDp = ((flat.maxOfOrNull { it.y } ?: 0f) + NODE_HEIGHT + 24f).dp
    val lineColor = MaterialTheme.colorScheme.outline
    val palette: List<Pair<Color, Color>> = listOf(
        MaterialTheme.colorScheme.primaryContainer to MaterialTheme.colorScheme.onPrimaryContainer,
        MaterialTheme.colorScheme.secondaryContainer to MaterialTheme.colorScheme.onSecondaryContainer,
        MaterialTheme.colorScheme.tertiaryContainer to MaterialTheme.colorScheme.onTertiaryContainer,
        MaterialTheme.colorScheme.surfaceVariant to MaterialTheme.colorScheme.onSurfaceVariant,
    )

    Column(modifier = modifier) {
        Text(
            "Mindmap from headings, bullets and auto-links. Scroll to explore.",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Box(
            modifier = Modifier
                .fillMaxSize()
                .horizontalScroll(rememberScrollState())
                .verticalScroll(rememberScrollState()),
        ) {
            Box(Modifier.size(widthDp, heightDp)) {
                Canvas(Modifier.fillMaxSize()) {
                    fun drawEdges(node: PlacedNode) {
                        val start = Offset(
                            (node.x + NODE_WIDTH).dp.toPx(),
                            (node.y + NODE_HEIGHT / 2f).dp.toPx(),
                        )
                        for (child in node.children) {
                            val end = Offset(
                                child.x.dp.toPx(),
                                (child.y + NODE_HEIGHT / 2f).dp.toPx(),
                            )
                            val midX = (start.x + end.x) / 2f
                            drawLine(lineColor, start, Offset(midX, start.y), strokeWidth = 2f)
                            drawLine(lineColor, Offset(midX, start.y), Offset(midX, end.y), strokeWidth = 2f)
                            drawLine(lineColor, Offset(midX, end.y), end, strokeWidth = 2f)
                            drawEdges(child)
                        }
                    }
                    drawEdges(layout)
                }
                for (node in flat) {
                    val (background, foreground) = palette[node.depth % palette.size]
                    Box(
                        modifier = Modifier
                            .offset(x = node.x.dp, y = node.y.dp)
                            .width(NODE_WIDTH.dp)
                            .height(NODE_HEIGHT.dp)
                            .background(background, RoundedCornerShape(10.dp))
                            .padding(horizontal = 10.dp, vertical = 6.dp),
                    ) {
                        Text(
                            text = node.label,
                            color = foreground,
                            fontSize = 13.sp,
                            fontWeight = if (node.depth == 0) FontWeight.Bold else FontWeight.Normal,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}
