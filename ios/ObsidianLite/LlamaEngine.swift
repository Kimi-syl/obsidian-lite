import Combine
import Foundation

/// Generation parameters — mirrors PocketLLM's `GenParams`
/// (Kimi-syl/PocketLLM, `EngineTypes.kt`).
struct GenParams {
    var maxTokens: Int = 512
    var temperature: Float = 0.8
    var topP: Float = 0.95
    var topK: Int = 40
}

/// Mirrors PocketLLM's `GenResult`.
struct GenResult {
    var promptTokens: Int
    var generatedTokens: Int
    var stoppedByUser: Bool
}

enum LlamaEngineError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

/// Local GGUF inference engine, adapted from Kimi-syl/PocketLLM's
/// `LlamaEngine` (https://github.com/Kimi-syl/PocketLLM):
///
/// - state is **empty / loading / ready / error**, like PocketLLM's
///   `EngineState`;
/// - load / unload / generate are **serialized** through one queue, so a
///   single inference runs at a time (PocketLLM uses a Mutex + a
///   single-thread dispatcher; here a chained Task);
/// - the model's own **chat template** is applied via the bridge, tokens
///   **stream** through `onToken`, and `stop()` cooperatively ends
///   generation without waiting for the queue;
/// - GPU offload is gated on native support, with a CPU retry if the GPU
///   attempt fails to initialise (PocketLLM's Mali lesson, kept for Metal).
///
/// The one platform adaptation: PocketLLM loads llama.cpp through
/// Android/JVM JNI there and an Objective-C++ bridge on iOS; this engine
/// drives that same bridge (`LlamaBridge.h`). Until llama.cpp is vendored
/// Bridge calls llama.cpp v1.2.0 XCFramework — see `LlamaBridge.mm`.
@MainActor
final class LlamaEngine: ObservableObject {

    enum State: Equatable {
        case empty
        case loading(String)
        case ready(model: String, contextSize: Int)
        case error(String)
    }

    @Published private(set) var state: State = .empty
    @Published private(set) var isGenerating = false

    private var context: LlamaContext?
    private var stopRequested = false
    private var queueTail: Task<Void, Never>?

    var isReady: Bool {
        if case .ready = state { return true }
        return false
    }

    var statusText: String {
        switch state {
        case .empty:
            return "No model loaded. Pick a small GGUF model; inference runs on this device, with no server."
        case .loading(let name):
            return "Loading \(name) into llama.cpp…"
        case .ready(let model, let contextSize):
            return isGenerating
                ? "Generating locally with \(model)…"
                : "Ready: \(model) · context \(contextSize) · local, no server"
        case .error(let message):
            return "Model error: \(message)"
        }
    }

    // MARK: - Serialization

    /// Runs operations one at a time, in submission order — the Swift
    /// equivalent of PocketLLM's Mutex around load/generate.
    private func enqueue<T>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = queueTail
        let task = Task { @MainActor in
            await previous?.value
            return try await operation()
        }
        queueTail = Task { _ = try? await task.value }
        return try await task.value
    }

    // MARK: - Load / unload

    /// Loads a `.gguf` file from a path the app can read (the model picker
    /// copies the picked file into the app container first).
    func load(url: URL, contextSize: Int = 4096, gpuOffload: Bool = true) async throws {
        try await enqueue { [self] in
            try await loadInternal(url: url, contextSize: contextSize,
                                   gpuOffload: gpuOffload)
        }
    }

    private func loadInternal(url: URL, contextSize: Int, gpuOffload: Bool) async throws {
        guard url.pathExtension.lowercased() == "gguf" else {
            let message = "PocketLLM models are GGUF files; choose a .gguf file."
            state = .error(message)
            throw LlamaEngineError.message(message)
        }
        guard FileManager.default.isReadableFile(atPath: url.path) else {
            let message = "Model file not found or unreadable: \(url.lastPathComponent)"
            state = .error(message)
            throw LlamaEngineError.message(message)
        }

        context = nil // unloadInternal: release any previous model first
        state = .loading(url.lastPathComponent)
        LlamaGlobalInit()

        let threads = min(8, max(1, ProcessInfo.processInfo.processorCount))
        let clampedContext = min(32_768, max(512, contextSize))
        let batchSize: Int32 = 2048
        // Gate GPU offload on actual native support, then retry on CPU if
        // the GPU attempt fails to initialise.
        let gpuLayersToTry: [Int32] = (gpuOffload && LlamaSupportsGpuOffload())
            ? [99, 0] : [0]

        var lastError: Error?
        for layers in gpuLayersToTry {
            do {
                let path = url.path
                context = try await Task.detached(priority: .userInitiated) {
                    try LlamaContext(modelPath: path,
                                     contextSize: Int32(clampedContext),
                                     batchSize: batchSize,
                                     threads: Int32(threads),
                                     nGpuLayers: layers)
                }.value
                break
            } catch {
                lastError = error
            }
        }

        guard let context else {
            let detail = lastError?.localizedDescription ?? "unknown error"
            let message = "Failed to load \(url.lastPathComponent): \(detail)"
            state = .error(message)
            throw LlamaEngineError.message(message)
        }
        let reported = Int(context.contextLength())
        state = .ready(model: url.deletingPathExtension().lastPathComponent,
                       contextSize: reported > 0 ? reported : clampedContext)
    }

    func unload() async {
        stop()
        _ = try? await enqueue { [self] in
            context = nil
            state = .empty
        }
    }

    // MARK: - Generate

    /// Applies the model's chat template, then streams tokens through
    /// `onToken` (called on the main actor). Serialized with load/unload.
    @discardableResult
    func generate(messages: [(role: String, content: String)],
                  params: GenParams = GenParams(),
                  onToken: @escaping (String) -> Void) async throws -> GenResult {
        try await enqueue { [self] in
            guard let context, isReady else {
                throw LlamaEngineError.message(
                    "Load a GGUF model in Local AI first.")
            }
            stopRequested = false
            isGenerating = true
            defer { isGenerating = false }

            let prompt = context.applyTemplate(messages.map { [$0.role, $0.content] })
                ?? Self.chatMLPrompt(messages: messages)

            var result = await withCheckedContinuation { continuation in
                context.generate(prompt,
                                 maxTokens: Int32(params.maxTokens),
                                 temperature: params.temperature,
                                 topP: params.topP,
                                 topK: Int32(params.topK),
                                 onToken: { piece in
                                     Task { @MainActor in onToken(piece) }
                                 },
                                 completion: { promptTokens, generatedTokens, stopped in
                                     continuation.resume(returning: GenResult(
                                         promptTokens: Int(promptTokens),
                                         generatedTokens: Int(generatedTokens),
                                         stoppedByUser: stopped))
                                 })
            }
            result.stoppedByUser = result.stoppedByUser || stopRequested
            return result
        }
    }

    /// Cooperative stop. Bypasses the queue on purpose: it must reach the
    /// native token loop while generation holds the queue.
    func stop() {
        stopRequested = true
        context?.stop()
    }

    /// Fallback when the model ships no chat template.
    private static func chatMLPrompt(messages: [(role: String, content: String)]) -> String {
        var prompt = ""
        for message in messages {
            prompt += "<|im_start|>\(message.role)\n\(message.content)<|im_end|>\n"
        }
        prompt += "<|im_start|>assistant\n"
        return prompt
    }
}
