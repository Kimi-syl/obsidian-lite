import SwiftUI

/// One mindmap node. The tree is built from the note title (root), its
/// headings (nested by level), the bullets under each heading, and a
/// Links branch holding auto-linked / backlinked notes.
struct MindmapNode: Identifiable {
    let id: String
    var title: String
    var depth: Int
    var noteID: UUID?
    var children: [MindmapNode] = []
}

enum MindmapBuilder {

    static func build(note: Note, notes: [Note]) -> MindmapNode {
        var root = MindmapNode(id: "root", title: note.title, depth: 0,
                               noteID: note.id)
        // Stack of (heading level, path of child indices from the root).
        var headingStack: [(level: Int, path: [Int])] = []
        var nodeCount = 1
        let nodeLimit = 250

        func childCount(at path: [Int], in node: MindmapNode) -> Int {
            guard let first = path.first else { return node.children.count }
            guard node.children.indices.contains(first) else { return 0 }
            return childCount(at: Array(path.dropFirst()),
                              in: node.children[first])
        }
        func insert(_ child: MindmapNode, at path: [Int],
                    into node: inout MindmapNode) {
            guard let first = path.first else {
                node.children.append(child)
                return
            }
            guard node.children.indices.contains(first) else { return }
            insert(child, at: Array(path.dropFirst()),
                   into: &node.children[first])
        }

        func append(_ title: String, depth: Int,
                    under path: [Int]) -> [Int]? {
            guard nodeCount < nodeLimit else { return nil }
            nodeCount += 1
            let child = MindmapNode(
                id: (path + [childCount(at: path, in: root)])
                    .map(String.init).joined(separator: "."),
                title: title, depth: depth)
            insert(child, at: path, into: &root)
            return path + [childCount(at: path, in: root) - 1]
        }
        var inFence = false
        for rawLine in note.body.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            if inFence || trimmed.isEmpty { continue }

            if let heading = headingParts(trimmed) {
                // The note's own H1 is the root already; skip a repeat.
                if heading.level == 1,
                   heading.text.caseInsensitiveCompare(note.title)
                    == .orderedSame {
                    continue
                }
                while let last = headingStack.last,
                      last.level >= heading.level {
                    headingStack.removeLast()
                }
                let parentPath = headingStack.last?.path ?? []
                if let path = append(cleanInline(heading.text),
                                     depth: parentPath.count + 1,
                                     under: parentPath) {
                    headingStack.append((heading.level, path))
                }
                continue
            }

            if let bullet = bulletParts(rawLine) {
                let parentPath = headingStack.last?.path ?? []
                // Indented bullets nest one level under their heading.
                _ = append(cleanInline(bullet.text),
                           depth: parentPath.count + 1 + min(bullet.indent / 2, 2),
                           under: parentPath)
            }
        }

        // Links branch: auto-links out, backlinks, and [[wiki links]].
        var linkTitles: [(title: String, noteID: UUID?)] = []
        var seen = Set<String>()
        for linked in AutoLink.linksOut(from: note, among: notes) {
            if seen.insert(linked.title.lowercased()).inserted {
                linkTitles.append((linked.title, linked.id))
            }
        }
        for linked in AutoLink.backlinks(to: note, among: notes) {
            if seen.insert(linked.title.lowercased()).inserted {
                linkTitles.append((linked.title, linked.id))
            }
        }
        for title in wikiLinkTitles(in: note.body) {
            if seen.insert(title.lowercased()).inserted {
                let target = notes.first {
                    $0.terms.contains {
                        $0.caseInsensitiveCompare(title) == .orderedSame
                    }
                }
                linkTitles.append((title, target?.id))
            }
        }
        if !linkTitles.isEmpty, nodeCount < nodeLimit {
            if let linksPath = append("Links", depth: 1, under: []) {
                for link in linkTitles {
                    guard nodeCount < nodeLimit else { break }
                    nodeCount += 1
                    let child = MindmapNode(
                        id: (linksPath
                             + [childCount(at: linksPath, in: root)])
                            .map(String.init).joined(separator: "."),
                        title: link.title, depth: 2, noteID: link.noteID)
                    insert(child, at: linksPath, into: &root)
                }
            }
        }
        return root
    }

    // MARK: Parsing helpers

    private static func headingParts(_ line: String)
        -> (level: Int, text: String)? {
        var level = 0
        for character in line {
            if character == "#" { level += 1 } else { break }
        }
        guard (1...6).contains(level),
              line.dropFirst(level).first == " " else { return nil }
        return (level, line.dropFirst(level)
            .trimmingCharacters(in: .whitespaces))
    }

    private static func bulletParts(_ line: String)
        -> (indent: Int, text: String)? {
        let indent = line.prefix(while: { $0 == " " }).count
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, "-*+".contains(first),
              trimmed.dropFirst().first == " " else { return nil }
        let text = String(trimmed.dropFirst(2))
            .trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (indent, text)
    }

    private static func wikiLinkTitles(in body: String) -> [String] {
        var titles: [String] = []
        var rest = Substring(body)
        while let open = rest.range(of: "[["),
              let close = rest.range(of: "]]",
                                     range: open.upperBound..<rest.endIndex) {
            let title = rest[open.upperBound..<close.lowerBound]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { titles.append(title) }
            rest = rest[close.upperBound...]
        }
        return titles
    }

    /// Strips inline Markdown markers for a node label.
    private static func cleanInline(_ text: String) -> String {
        var cleaned = text
        cleaned = cleaned.replacingOccurrences(
            of: "!\\[[^\\]]*\\]\\([^)]*\\)", with: "",
            options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(
            of: "\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1",
            options: .regularExpression)
        cleaned = cleaned.replacingOccurrences(of: "[[", with: "")
        cleaned = cleaned.replacingOccurrences(of: "]]", with: "")
        for marker in ["**", "__", "*", "_", "`", "$"] {
            cleaned = cleaned.replacingOccurrences(of: marker, with: "")
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        if cleaned.count > 60 {
            cleaned = String(cleaned.prefix(57)) + "…"
        }
        return cleaned.isEmpty ? "…" : cleaned
    }
}

// MARK: - View

/// Horizontal tree: root on the left, branches to the right, curved
/// connectors drawn in a `Canvas`, node chips positioned over it.
/// Scrolls on both axes. Tapping a node that is another note opens it.
struct MindmapView: View {
    let note: Note
    let notes: [Note]
    var onOpenNote: (UUID) -> Void = { _ in }

    private let nodeWidth: CGFloat = 176
    private let nodeHeight: CGFloat = 44
    private let columnWidth: CGFloat = 232
    private let rowHeight: CGFloat = 60
    private let padding: CGFloat = 24

    private struct PlacedNode: Identifiable {
        var node: MindmapNode
        var center: CGPoint
        var id: String { node.id }
    }

    private struct Edge: Identifiable {
        var id: String
        var from: CGPoint
        var to: CGPoint
    }

    var body: some View {
        let root = MindmapBuilder.build(note: note, notes: notes)
        let layout = layout(root: root)
        ScrollView([.horizontal, .vertical], showsIndicators: true) {
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    for edge in layout.edges {
                        var path = Path()
                        path.move(to: edge.from)
                        let bend = max(32, (edge.to.x - edge.from.x) / 2)
                        path.addCurve(
                            to: edge.to,
                            control1: CGPoint(x: edge.from.x + bend,
                                              y: edge.from.y),
                            control2: CGPoint(x: edge.to.x - bend,
                                              y: edge.to.y))
                        context.stroke(
                            path,
                            with: .color(Color.accentColor.opacity(0.55)),
                            lineWidth: 1.6)
                    }
                }
                .frame(width: layout.size.width, height: layout.size.height)

                ForEach(layout.nodes) { placed in
                    nodeChip(placed.node)
                        .frame(width: nodeWidth, height: nodeHeight)
                        .position(placed.center)
                }
            }
            .frame(width: layout.size.width, height: layout.size.height)
        }
        .background(Color.secondary.opacity(0.05))
    }

    @ViewBuilder
    private func nodeChip(_ node: MindmapNode) -> some View {
        let isRoot = node.depth == 0
        let chip = Text(node.title)
            .font(isRoot ? .headline : .callout)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isRoot
                        ? Color.accentColor.opacity(0.22)
                        : Color.secondary.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isRoot ? Color.accentColor.opacity(0.7)
                                   : Color.secondary.opacity(0.3),
                            lineWidth: 1))
        if let noteID = node.noteID, noteID != note.id {
            Button { onOpenNote(noteID) } label: { chip }
                .buttonStyle(.plain)
        } else {
            chip
        }
    }

    /// Leaves get successive rows; a parent sits at the average row of
    /// its children. Columns are by depth.
    private func layout(root: MindmapNode)
        -> (nodes: [PlacedNode], edges: [Edge], size: CGSize) {
        var nodes: [PlacedNode] = []
        var edges: [Edge] = []
        var nextRow = 0
        var maxDepth = 0

        func place(_ node: MindmapNode) -> CGPoint {
            maxDepth = max(maxDepth, node.depth)
            let x = padding + CGFloat(node.depth) * columnWidth
                + nodeWidth / 2
            let center: CGPoint
            if node.children.isEmpty {
                let y = padding + CGFloat(nextRow) * rowHeight
                    + nodeHeight / 2
                nextRow += 1
                center = CGPoint(x: x, y: y)
            } else {
                // Reserve this node's slot before recursing so `nodes`
                // stays in reading order; fill its center afterwards.
                let slot = nodes.count
                nodes.append(PlacedNode(node: node, center: .zero))
                var childCenters: [CGPoint] = []
                for child in node.children {
                    childCenters.append(place(child))
                }
                let averageY = childCenters.map { $0.y }.reduce(0, +)
                    / CGFloat(max(childCenters.count, 1))
                center = CGPoint(x: x, y: averageY)
                nodes[slot].center = center
                for (child, childCenter) in zip(node.children, childCenters) {
                    edges.append(Edge(
                        id: "\(node.id)->\(child.id)",
                        from: CGPoint(x: center.x + nodeWidth / 2,
                                      y: center.y),
                        to: CGPoint(x: childCenter.x - nodeWidth / 2,
                                    y: childCenter.y)))
                }
                return center
            }
            nodes.append(PlacedNode(node: node, center: center))
            return center
        }

        _ = place(root)
        let width = padding * 2 + CGFloat(maxDepth) * columnWidth + nodeWidth
        let height = padding * 2 + CGFloat(max(nextRow, 1)) * rowHeight
        return (nodes, edges, CGSize(width: width, height: height))
    }
}
