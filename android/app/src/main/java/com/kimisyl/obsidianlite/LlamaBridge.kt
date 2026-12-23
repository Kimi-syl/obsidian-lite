package com.kimisyl.obsidianlite

/*
 * Adapted from Kimi-syl/PocketLLM (https://github.com/Kimi-syl/PocketLLM),
 * `LlamaBridge.kt` in package com.pocketllm.llm.
 *
 * Kept: the TokenSink streaming callback, loadLibrary("pocketllm") guarded so
 * a missing/broken native library becomes [loadError] instead of a crash, and
 * the core external funs (backendInit/backendInfo/supportsGpuOffload/
 * loadModel/freeModel/contextLength/applyChatTemplate/generate/
 * stopGeneration).
 *
 * Dropped for Obsidian Lite v0: PocketLLM's dual CPU-kernel builds
 * (pocketllm_v82 DotProd/FP16 selection), GPU shim libraries, quantizeFile,
 * LoRA adapters and multimodal/mmproj — a notes app explaining concepts does
 * not need them. The native side here is currently a stub; see
 * src/main/cpp/llama_jni.cpp for the llama.cpp vendoring TODO.
 */

/** Streaming token callback from native code; return false to stop. */
fun interface TokenSink {
    fun onToken(chunk: ByteArray): Boolean
}

object LlamaBridge {
    @Volatile
    var loadError: Throwable? = null
        private set

    init {
        try {
            System.loadLibrary("pocketllm")
        } catch (t: Throwable) {
            loadError = t
        }
    }

    val isAvailable: Boolean
        get() = loadError == null

    fun safeSupportsGpuOffload(): Boolean {
        if (loadError != null) return false
        return try {
            supportsGpuOffload()
        } catch (_: Throwable) {
            false
        }
    }

    fun safeBackendInfo(): String {
        if (loadError != null) {
            return "Native backend not available (${loadError?.message ?: "library load error"})"
        }
        return try {
            backendInfo()
        } catch (t: Throwable) {
            "Backend error: ${t.message}"
        }
    }

    external fun backendInit()

    external fun backendInfo(): String
    external fun supportsGpuOffload(): Boolean

    /** Returns a native handle >= 0, or -1 on failure (the stub always does). */
    external fun loadModel(path: String, contextSize: Int, batchSize: Int, threads: Int, gpuLayers: Int): Long
    external fun freeModel(handle: Long)
    external fun contextLength(handle: Long): Int
    external fun applyChatTemplate(handle: Long, roles: Array<String>, contents: Array<String>): String

    /** Returns intArrayOf(promptTokens, generatedTokens), or null on failure. */
    external fun generate(
        handle: Long,
        prompt: String,
        maxNewTokens: Int,
        temperature: Float,
        topP: Float,
        topK: Int,
        seed: Long,
        grammar: String?,
        sink: TokenSink,
    ): IntArray?

    external fun stopGeneration(handle: Long)
}
