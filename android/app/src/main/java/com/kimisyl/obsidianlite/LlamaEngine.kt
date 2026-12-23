package com.kimisyl.obsidianlite

/*
 * Adapted from Kimi-syl/PocketLLM (https://github.com/Kimi-syl/PocketLLM),
 * `LlamaEngine.kt` + `EngineTypes.kt` in package com.pocketllm.llm.
 *
 * Kept: the Empty/Loading/Ready/Error [EngineState], serialized access via a
 * [Mutex] so only one load/generation runs at a time, all native calls on a
 * single dedicated thread, token streaming through [TokenSink], cooperative
 * stop, chat-template application, and the GPU-offload fallback (try
 * gpuLayers=99, retry with 0) that PocketLLM needed on devices whose Vulkan
 * backend registers but does not actually work.
 *
 * Dropped: the ChatEngine interface, PLog, LoRA application and the HTTP
 * server concerns — Obsidian Lite only explains tapped concepts in-process.
 */

import android.util.Log
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

sealed interface EngineState {
    data object Empty : EngineState
    data class Loading(val fileName: String) : EngineState
    data class Ready(val modelName: String, val contextSize: Int) : EngineState
    data class Error(val message: String) : EngineState
}

data class GenParams(
    val maxTokens: Int = 512,
    val temperature: Float = 0.8f,
    val topP: Float = 0.95f,
    val topK: Int = 40,
    val seed: Long = -1L,
    val grammar: String? = null,
)

data class GenResult(
    val promptTokens: Int,
    val generatedTokens: Int,
    val stoppedByUser: Boolean,
)

object LlamaEngine {
    private const val TAG = "LlamaEngine"

    private val dispatcher =
        Executors.newSingleThreadExecutor { r -> Thread(r, "llama-engine").apply { isDaemon = true } }
            .asCoroutineDispatcher()
    private val mutex = Mutex()

    private val _state = MutableStateFlow<EngineState>(EngineState.Empty)
    val state: StateFlow<EngineState> = _state

    @Volatile
    private var handle: Long = -1L

    private val userStop = AtomicBoolean(false)

    /** True while a load or generation holds the engine. */
    val busy: Boolean get() = mutex.isLocked

    fun setError(message: String) {
        _state.value = EngineState.Error(message)
    }

    suspend fun load(
        file: File,
        contextSize: Int = 4096,
        threads: Int = 4,
        gpuOffload: Boolean = false,
        batchSize: Int = 2048,
    ) {
        if (!file.exists() || !file.canRead()) {
            _state.value = EngineState.Error("Model file not found or unreadable: ${file.name}")
            return
        }
        val err = LlamaBridge.loadError
        if (err != null) {
            _state.value = EngineState.Error(
                "Native engine not available: ${err.message ?: err::class.java.simpleName}",
            )
            return
        }
        try {
            mutex.withLock {
                try {
                    LlamaBridge.backendInit()
                } catch (t: Throwable) {
                    Log.e(TAG, "backendInit failed", t)
                }
                unloadInternal()
                _state.value = EngineState.Loading(file.name)
                val threadCount = threads.coerceIn(1, 8)
                val effectiveBatch = batchSize.coerceIn(128, 8192)
                // Gate GPU offload on actual native support; sending
                // gpuLayers=99 to a device with no working GPU backend can
                // crash llama_decode (learned in PocketLLM).
                val nativeSupportsGpu = LlamaBridge.safeSupportsGpuOffload()
                Log.i(TAG, "backend: ${LlamaBridge.safeBackendInfo()}")

                // Auto-fallback: a GPU backend can enumerate yet fail in use,
                // so retry once on pure CPU before giving up.
                val gpuLayersToTry =
                    (if (gpuOffload && nativeSupportsGpu) listOf(99, 0) else listOf(0)).distinct()
                var h = -1L
                var lastError: String? = null
                for (layers in gpuLayersToTry) {
                    Log.i(TAG, "load ${file.name} ctx=$contextSize threads=$threadCount gpuLayers=$layers")
                    h = withContext(dispatcher) {
                        try {
                            LlamaBridge.loadModel(
                                file.absolutePath,
                                contextSize,
                                effectiveBatch,
                                threadCount,
                                layers,
                            )
                        } catch (t: Throwable) {
                            Log.e(TAG, "loadModel exception for gpuLayers=$layers", t)
                            lastError = t.message ?: t::class.java.simpleName
                            -1L
                        }
                    }
                    if (h >= 0L) break
                    if (lastError == null) lastError = "gpuLayers=$layers failed to initialize"
                }
                if (h < 0L) {
                    _state.value = EngineState.Error("Failed to load ${file.name} ($lastError)")
                } else {
                    handle = h
                    _state.value = EngineState.Ready(
                        file.name.removeSuffix(".gguf"),
                        LlamaBridge.contextLength(h),
                    )
                }
            }
        } catch (t: Throwable) {
            Log.e(TAG, "load failed", t)
            _state.value = EngineState.Error("Failed to load ${file.name}: ${t.message ?: t::class.java.simpleName}")
        }
    }

    suspend fun unload() {
        mutex.withLock { unloadInternal() }
    }

    private fun unloadInternal() {
        if (handle >= 0L) {
            LlamaBridge.freeModel(handle)
            handle = -1L
        }
        _state.value = EngineState.Empty
    }

    /**
     * Applies the model's chat template to (role, content) pairs, or returns
     * null when no model is loaded / the template fails — callers then fall
     * back to sending the plain prompt.
     */
    fun chatPrompt(messages: List<Pair<String, String>>): String? {
        val h = handle
        if (h < 0L || messages.isEmpty()) return null
        return try {
            LlamaBridge.applyChatTemplate(
                h,
                messages.map { it.first }.toTypedArray(),
                messages.map { it.second }.toTypedArray(),
            ).takeIf { it.isNotEmpty() }
        } catch (e: Exception) {
            Log.e(TAG, "chatPrompt JNI", e)
            null
        }
    }

    /**
     * Streams one generation. Serialized: a second call waits for the first.
     * Returns null when no model is ready or the native call fails.
     */
    suspend fun generate(
        prompt: String,
        params: GenParams = GenParams(),
        onToken: (String) -> Unit,
    ): GenResult? {
        return mutex.withLock {
            val h = handle
            if (h < 0L || prompt.isBlank()) return@withLock null
            userStop.set(false)
            val sink = TokenSink { chunk ->
                if (userStop.get()) return@TokenSink false
                // PocketLLM decodes each chunk as UTF-8 directly; a multi-byte
                // character split across chunks can garble one glyph. Kept
                // simple for v0, same as upstream.
                onToken(String(chunk, Charsets.UTF_8))
                true
            }
            val counts = try {
                withContext(dispatcher) {
                    LlamaBridge.generate(
                        h,
                        prompt,
                        params.maxTokens,
                        params.temperature,
                        params.topP,
                        params.topK,
                        params.seed,
                        params.grammar,
                        sink,
                    )
                }
            } catch (e: Exception) {
                Log.e(TAG, "generate JNI", e)
                null
            }
            counts?.takeIf { it.size >= 2 }?.let { GenResult(it[0], it[1], userStop.get()) }
        }
    }

    /** Cooperative stop: flags the sink and tells native code to wind down. */
    fun requestStop() {
        userStop.set(true)
        val h = handle
        if (h >= 0L) {
            try {
                LlamaBridge.stopGeneration(h)
            } catch (_: Throwable) {
                // Stopping must never crash the UI.
            }
        }
    }
}
