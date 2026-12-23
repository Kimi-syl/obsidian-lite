import SwiftUI
import UIKit
import ImageIO
import Vision

// MARK: - Fonts

/// The reader/editor font choice, persisted with `@AppStorage` under
/// `noteFontFamily` / `noteFontSize` and applied to both the inline
/// editor and the rendered preview.
enum NoteFontFamily: String, CaseIterable, Identifiable {
    case system
    case serif
    case monospaced
    case rounded

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .serif: return "Serif"
        case .monospaced: return "Monospaced"
        case .rounded: return "Rounded"
        }
    }

    var design: Font.Design {
        switch self {
        case .system: return .default
        case .serif: return .serif
        case .monospaced: return .monospaced
        case .rounded: return .rounded
        }
    }

    func font(size: Double, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: design)
    }

    func uiFont(size: Double) -> UIFont {
        let base = UIFont.systemFont(ofSize: CGFloat(size))
        let design: UIFontDescriptor.SystemDesign
        switch self {
        case .system: design = .default
        case .serif: design = .serif
        case .monospaced: design = .monospaced
        case .rounded: design = .rounded
        }
        if let descriptor = base.fontDescriptor.withDesign(design) {
            return UIFont(descriptor: descriptor, size: CGFloat(size))
        }
        return base
    }
}

// MARK: - Inline Markdown editor (UITextView, so the cursor is real)

/// The note body editor, embedded directly in the detail view — there is
/// no editor sheet. A `UITextView` (rather than `TextEditor`) gives the
/// format toolbar a real selection to wrap and insert at.
struct InlineMarkdownEditor: UIViewRepresentable {
    @Binding var text: String
    @Binding var selection: NSRange
    var fontFamily: NoteFontFamily
    var fontSize: Double
    /// Increment to ask the editor to take keyboard focus (new note).
    var focusRequest: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, selection: $selection)
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.delegate = context.coordinator
        textView.backgroundColor = .clear
        textView.font = fontFamily.uiFont(size: fontSize)
        textView.text = text
        textView.textContainerInset = UIEdgeInsets(top: 8, left: 4,
                                                   bottom: 8, right: 4)
        textView.autocorrectionType = .default
        textView.autocapitalizationType = .sentences
        textView.smartQuotesType = .no
        textView.smartDashesType = .no
        textView.alwaysBounceVertical = true
        context.coordinator.lastFocusRequest = focusRequest
        context.coordinator.lastFontKey = "\(fontFamily.rawValue)-\(fontSize)"
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        let coordinator = context.coordinator
        let fontKey = "\(fontFamily.rawValue)-\(fontSize)"
        if coordinator.lastFontKey != fontKey {
            coordinator.lastFontKey = fontKey
            textView.font = fontFamily.uiFont(size: fontSize)
        }
        if textView.text != text {
            // Programmatic change (format / insert / summarise): keep the
            // requested selection, clamped to the new text.
            coordinator.isApplyingProgrammaticChange = true
            textView.text = text
            let length = (text as NSString).length
            let location = min(max(selection.location, 0), length)
            let selectedLength = min(max(selection.length, 0),
                                     length - location)
            textView.selectedRange = NSRange(location: location,
                                             length: selectedLength)
            coordinator.isApplyingProgrammaticChange = false
        } else if textView.selectedRange != selection,
                  !textView.isFirstResponder {
            let length = (text as NSString).length
            let location = min(max(selection.location, 0), length)
            let selectedLength = min(max(selection.length, 0),
                                     length - location)
            textView.selectedRange = NSRange(location: location,
                                             length: selectedLength)
        }
        if coordinator.lastFocusRequest != focusRequest {
            coordinator.lastFocusRequest = focusRequest
            DispatchQueue.main.async {
                textView.becomeFirstResponder()
                let end = (textView.text as NSString).length
                textView.selectedRange = NSRange(location: end, length: 0)
            }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        @Binding var text: String
        @Binding var selection: NSRange
        var lastFocusRequest = 0
        var lastFontKey = ""
        var isApplyingProgrammaticChange = false

        init(text: Binding<String>, selection: Binding<NSRange>) {
            _text = text
            _selection = selection
        }

        func textViewDidChange(_ textView: UITextView) {
            guard !isApplyingProgrammaticChange else { return }
            if text != textView.text { text = textView.text }
            if selection != textView.selectedRange {
                selection = textView.selectedRange
            }
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            guard !isApplyingProgrammaticChange else { return }
            if selection != textView.selectedRange {
                selection = textView.selectedRange
            }
        }
    }
}

// MARK: - Format toolbar actions

enum FormatAction: String, CaseIterable, Identifiable {
    case bold, italic, heading1, heading2, bullet, numbered, quote
    case code, link, latex, table, rule

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bold: return "Bold"
        case .italic: return "Italic"
        case .heading1: return "Heading 1"
        case .heading2: return "Heading 2"
        case .bullet: return "Bullet list"
        case .numbered: return "Numbered list"
        case .quote: return "Quote"
        case .code: return "Code"
        case .link: return "Link"
        case .latex: return "LaTeX"
        case .table: return "Table"
        case .rule: return "Divider"
        }
    }

    var symbol: String {
        switch self {
        case .bold: return "bold"
        case .italic: return "italic"
        case .heading1: return "textformat.size.larger"
        case .heading2: return "textformat.size"
        case .bullet: return "list.bullet"
        case .numbered: return "list.number"
        case .quote: return "text.quote"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .link: return "link"
        case .latex: return "function"
        case .table: return "tablecells"
        case .rule: return "minus"
        }
    }
}

/// Pure text transforms behind the format toolbar. Ranges are `NSRange`
/// (UTF-16), matching `UITextView.selectedRange`.
enum MarkdownEditing {

    static func apply(_ action: FormatAction,
                      to text: String,
                      selection: NSRange) -> (text: String, selection: NSRange) {
        let nsText = text as NSString
        let range = clamped(selection, in: nsText)
        let selected = nsText.substring(with: range)

        switch action {
        case .bold:
            return wrap(text, range: range, selected: selected,
                        prefix: "**", suffix: "**", placeholder: "bold text")
        case .italic:
            return wrap(text, range: range, selected: selected,
                        prefix: "*", suffix: "*", placeholder: "italic text")
        case .code:
            if selected.contains("\n") {
                return wrap(text, range: range, selected: selected,
                            prefix: "```\n", suffix: "\n```",
                            placeholder: "code")
            }
            return wrap(text, range: range, selected: selected,
                        prefix: "`", suffix: "`", placeholder: "code")
        case .latex:
            if selected.contains("\n") {
                return wrap(text, range: range, selected: selected,
                            prefix: "$$\n", suffix: "\n$$",
                            placeholder: "E = mc^2")
            }
            return wrap(text, range: range, selected: selected,
                        prefix: "$", suffix: "$", placeholder: "x^2")
        case .link:
            let label = selected.isEmpty ? "link text" : selected
            let insertion = "[\(label)](https://)"
            let newText = nsText.replacingCharacters(in: range, with: insertion)
            // Select the URL part so typing replaces it.
            let urlStart = range.location + (label as NSString).length + 3
            return (newText, NSRange(location: urlStart, length: 8))
        case .heading1:
            return prefixLines(text, range: range, marker: "# ")
        case .heading2:
            return prefixLines(text, range: range, marker: "## ")
        case .bullet:
            return prefixLines(text, range: range, marker: "- ")
        case .quote:
            return prefixLines(text, range: range, marker: "> ")
        case .numbered:
            return numberLines(text, range: range)
        case .table:
            let template = "| Column | Column |\n| --- | --- |\n| Cell | Cell |"
            return insertBlock(template, into: text, range: range)
        case .rule:
            return insertBlock("---", into: text, range: range)
        }
    }

    /// Inserts text at the cursor (replacing any selection) and leaves the
    /// cursor after it. Used for images and OCR results.
    static func insert(_ insertion: String,
                       into text: String,
                       selection: NSRange,
                       asBlock: Bool) -> (text: String, selection: NSRange) {
        let nsText = text as NSString
        let range = clamped(selection, in: nsText)
        if asBlock {
            return insertBlock(insertion, into: text, range: range)
        }
        let newText = nsText.replacingCharacters(in: range, with: insertion)
        let cursor = range.location + (insertion as NSString).length
        return (newText, NSRange(location: cursor, length: 0))
    }

    // MARK: Helpers

    private static func clamped(_ range: NSRange,
                                in text: NSString) -> NSRange {
        let location = min(max(range.location, 0), text.length)
        let length = min(max(range.length, 0), text.length - location)
        return NSRange(location: location, length: length)
    }

    private static func wrap(_ text: String, range: NSRange,
                             selected: String, prefix: String,
                             suffix: String,
                             placeholder: String) -> (String, NSRange) {
        let inner = selected.isEmpty ? placeholder : selected
        let insertion = prefix + inner + suffix
        let newText = (text as NSString)
            .replacingCharacters(in: range, with: insertion)
        let innerStart = range.location + (prefix as NSString).length
        return (newText, NSRange(location: innerStart,
                                 length: (inner as NSString).length))
    }

    /// The full lines touched by `range`, as (range, lines).
    private static func lineBlock(_ text: String,
                                  range: NSRange) -> (NSRange, [String]) {
        let nsText = text as NSString
        let blockRange = nsText.lineRange(for: range)
        var block = nsText.substring(with: blockRange)
        if block.hasSuffix("\n") { block.removeLast() }
        return (blockRange, block.components(separatedBy: "\n"))
    }

    private static func prefixLines(_ text: String, range: NSRange,
                                    marker: String) -> (String, NSRange) {
        let (blockRange, lines) = lineBlock(text, range: range)
        let isHeading = marker.hasPrefix("#")
        let transformed = lines.map { line -> String in
            if line.hasPrefix(marker) {
                return String(line.dropFirst(marker.count)) // toggle off
            }
            if isHeading {
                // Replace an existing heading level instead of stacking.
                var stripped = line
                while stripped.hasPrefix("#") { stripped.removeFirst() }
                if stripped.hasPrefix(" ") { stripped.removeFirst() }
                return marker + stripped
            }
            return marker + line
        }
        let replacement = transformed.joined(separator: "\n")
        let hadTrailingNewline = blockRange.length > 0
            && (text as NSString).substring(with: blockRange).hasSuffix("\n")
        let newText = (text as NSString).replacingCharacters(
            in: blockRange,
            with: replacement + (hadTrailingNewline ? "\n" : ""))
        return (newText, NSRange(location: blockRange.location,
                                 length: (replacement as NSString).length))
    }

    private static func numberLines(_ text: String,
                                    range: NSRange) -> (String, NSRange) {
        let (blockRange, lines) = lineBlock(text, range: range)
        var counter = 0
        let transformed = lines.map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                return line
            }
            counter += 1
            return "\(counter). \(line)"
        }
        let replacement = transformed.joined(separator: "\n")
        let hadTrailingNewline = blockRange.length > 0
            && (text as NSString).substring(with: blockRange).hasSuffix("\n")
        let newText = (text as NSString).replacingCharacters(
            in: blockRange,
            with: replacement + (hadTrailingNewline ? "\n" : ""))
        return (newText, NSRange(location: blockRange.location,
                                 length: (replacement as NSString).length))
    }

    /// Inserts a block on its own lines, with blank lines around it.
    private static func insertBlock(_ block: String, into text: String,
                                    range: NSRange) -> (String, NSRange) {
        let nsText = text as NSString
        var prefix = ""
        if range.location > 0 {
            let before = nsText.substring(
                with: NSRange(location: range.location - 1, length: 1))
            prefix = before == "\n" ? "\n" : "\n\n"
            if range.location >= 2,
               nsText.substring(with: NSRange(location: range.location - 2,
                                              length: 2)) == "\n\n" {
                prefix = ""
            }
        }
        var suffix = "\n"
        let afterLocation = range.location + range.length
        if afterLocation < nsText.length {
            let after = nsText.substring(
                with: NSRange(location: afterLocation, length: 1))
            suffix = after == "\n" ? "\n" : "\n\n"
        }
        let insertion = prefix + block + suffix
        let newText = nsText.replacingCharacters(in: range, with: insertion)
        let cursor = range.location + (insertion as NSString).length
        return (newText, NSRange(location: cursor, length: 0))
    }
}

// MARK: - Images on disk

/// Picked images are copied into
/// `Application Support/ObsidianLite/Images/` and referenced from Markdown
/// as `![](Images/<name>)`, so notes stay portable plain text.
enum ImageStore {

    static var imagesDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("ObsidianLite", isDirectory: true)
            .appendingPathComponent("Images", isDirectory: true)
    }

    /// Saves image data under a fresh name; returns the Markdown path.
    static func save(_ data: Data) throws -> String {
        try FileManager.default.createDirectory(at: imagesDirectory,
                                                withIntermediateDirectories: true)
        let name = "\(UUID().uuidString).\(fileExtension(for: data))"
        try data.write(to: imagesDirectory.appendingPathComponent(name),
                       options: .atomic)
        return "Images/\(name)"
    }

    /// Resolves a Markdown image path to a file URL, or nil for remote /
    /// unknown paths.
    static func url(forMarkdownPath path: String) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("Images/") {
            return imagesDirectory
                .appendingPathComponent(String(trimmed.dropFirst("Images/".count)))
        }
        if trimmed.hasPrefix("/") {
            return URL(fileURLWithPath: trimmed)
        }
        if trimmed.hasPrefix("file://") {
            return URL(string: trimmed)
        }
        return nil
    }

    static func image(forMarkdownPath path: String) -> UIImage? {
        guard let url = url(forMarkdownPath: path) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    private static func fileExtension(for data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.count >= 4, bytes[0] == 0x89, bytes[1] == 0x50 { return "png" }
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8 { return "jpg" }
        if bytes.count >= 4, bytes[0] == 0x47, bytes[1] == 0x49 { return "gif" }
        // HEIC/HEIF: "ftyp" box at offset 4.
        if bytes.count >= 8, bytes[4] == 0x66, bytes[5] == 0x74,
           bytes[6] == 0x79, bytes[7] == 0x70 { return "heic" }
        return "jpg"
    }
}

// MARK: - OCR (bundled system model, no dependency)

/// On-device OCR with Apple's Vision text recogniser — the small OCR
/// model that ships with iOS. Accurate level, Traditional + Simplified
/// Chinese and English, fully offline.
enum OCRService {

    static func recognizeText(in imageData: Data) async throws -> String {
        guard let image = UIImage(data: imageData),
              let cgImage = image.cgImage else {
            throw OCRServiceError.unreadableImage
        }
        return try await withCheckedThrowingContinuation { continuation in
            // Vision can report an error to the completion handler and
            // also throw from perform; resume exactly once.
            let resumeOnce = ResumeOnce(continuation)
            let request = VNRecognizeTextRequest { request, error in
                if let error {
                    resumeOnce.resume(throwing: error)
                    return
                }
                let observations = (request.results
                    as? [VNRecognizedTextObservation]) ?? []
                // Reading order: top of the page first (Vision's origin
                // is bottom-left, so larger y is higher), then left.
                let sorted = observations.sorted { lhs, rhs in
                    let yDifference = lhs.boundingBox.origin.y
                        - rhs.boundingBox.origin.y
                    if abs(yDifference) > 0.01 { return yDifference > 0 }
                    return lhs.boundingBox.origin.x < rhs.boundingBox.origin.x
                }
                let lines = sorted.compactMap {
                    $0.topCandidates(1).first?.string
                }
                resumeOnce.resume(returning: lines.joined(separator: "\n"))
            }
            request.recognitionLevel = .accurate
            let wanted = ["zh-Hant", "zh-Hans", "en-US"]
            let supported = (try? VNRecognizeTextRequest
                .supportedRecognitionLanguages(
                    for: .accurate,
                    revision: VNRecognizeTextRequest.currentRevision)) ?? []
            let languages = wanted.filter { supported.contains($0) }
            request.recognitionLanguages = languages.isEmpty
                ? ["en-US"] : languages
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(
                cgImage: cgImage,
                orientation: Self.cgOrientation(image.imageOrientation),
                options: [:])
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    try handler.perform([request])
                } catch {
                    resumeOnce.resume(throwing: error)
                }
            }
        }
    }

    private static func cgOrientation(
        _ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    /// Thread-safe exactly-once continuation resumer.
    private final class ResumeOnce {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<String, Error>?

        init(_ continuation: CheckedContinuation<String, Error>) {
            self.continuation = continuation
        }

        func resume(returning value: String) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: value)
        }

        func resume(throwing error: Error) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(throwing: error)
        }
    }
}

enum OCRServiceError: LocalizedError {
    case unreadableImage
    var errorDescription: String? {
        "That image could not be read for OCR."
    }
}
