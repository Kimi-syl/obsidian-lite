// llama_jni.cpp — JNI bridge for com.kimisyl.obsidianlite.LlamaBridge.
//
// Adapted in shape from Kimi-syl/PocketLLM (https://github.com/Kimi-syl/PocketLLM),
// whose Android llama_jni.cpp wraps llama.cpp behind these same entry points:
// one context per model, serialized generation, cooperative stop, tokens
// streamed through TokenSink.onToken(ByteArray).
//
// STATUS: STUB. llama.cpp is NOT vendored yet, so this file does not fake
// inference: loadModel returns -1, generate/applyChatTemplate return null,
// and backendInfo says so plainly. The Kotlin side surfaces that as an
// EngineState.Error in the UI.
//
// TODO(vendor llama.cpp): add llama.cpp under third_party/ (see
// CMakeLists.txt), then implement each function with the real llama_* API,
// mirroring PocketLLM: llama_backend_init, llama_model_load_from_file,
// llama_init_from_model, llama_chat_apply_template, tokenize + llama_decode
// loop with a sampler chain, detokenize pieces into TokenSink callbacks, and
// a per-handle atomic stop flag checked between decode steps.

#include <jni.h>
#include <android/log.h>

#define LOG_TAG "ObsidianLiteLlama"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)

extern "C" {

JNIEXPORT void JNICALL
Java_com_kimisyl_obsidianlite_LlamaBridge_backendInit(JNIEnv * /*env*/, jobject /*thiz*/) {
    // TODO(vendor llama.cpp): llama_backend_init();
    LOGI("backendInit: stub, llama.cpp not vendored yet");
}

JNIEXPORT jstring JNICALL
Java_com_kimisyl_obsidianlite_LlamaBridge_backendInfo(JNIEnv *env, jobject /*thiz*/) {
    return env->NewStringUTF(
        "llama.cpp not vendored yet (stub) — see src/main/cpp/CMakeLists.txt TODO");
}

JNIEXPORT jboolean JNICALL
Java_com_kimisyl_obsidianlite_LlamaBridge_supportsGpuOffload(JNIEnv * /*env*/, jobject /*thiz*/) {
    // TODO(vendor llama.cpp): return llama_supports_gpu_offload();
    return JNI_FALSE;
}

JNIEXPORT jlong JNICALL
Java_com_kimisyl_obsidianlite_LlamaBridge_loadModel(
    JNIEnv *env, jobject /*thiz*/, jstring path,
    jint /*contextSize*/, jint /*batchSize*/, jint /*threads*/, jint /*gpuLayers*/) {
    const char *pathChars = path != nullptr ? env->GetStringUTFChars(path, nullptr) : nullptr;
    LOGI("loadModel: stub cannot load %s", pathChars != nullptr ? pathChars : "(null)");
    if (pathChars != nullptr) env->ReleaseStringUTFChars(path, pathChars);
    // TODO(vendor llama.cpp): llama_model_load_from_file + llama_init_from_model,
    // return the context pointer as the handle. -1 = failure, honestly.
    return -1;
}

JNIEXPORT void JNICALL
Java_com_kimisyl_obsidianlite_LlamaBridge_freeModel(JNIEnv * /*env*/, jobject /*thiz*/, jlong /*handle*/) {
    // TODO(vendor llama.cpp): llama_free(ctx); llama_model_free(model);
}

JNIEXPORT jint JNICALL
Java_com_kimisyl_obsidianlite_LlamaBridge_contextLength(JNIEnv * /*env*/, jobject /*thiz*/, jlong /*handle*/) {
    // TODO(vendor llama.cpp): return llama_n_ctx(ctx);
    return 0;
}

JNIEXPORT jstring JNICALL
Java_com_kimisyl_obsidianlite_LlamaBridge_applyChatTemplate(
    JNIEnv * /*env*/, jobject /*thiz*/, jlong /*handle*/,
    jobjectArray /*roles*/, jobjectArray /*contents*/) {
    // TODO(vendor llama.cpp): llama_chat_apply_template with the model's
    // template. Returning null makes LlamaEngine fall back to the raw prompt.
    return nullptr;
}

JNIEXPORT jintArray JNICALL
Java_com_kimisyl_obsidianlite_LlamaBridge_generate(
    JNIEnv * /*env*/, jobject /*thiz*/, jlong /*handle*/, jstring /*prompt*/,
    jint /*maxNewTokens*/, jfloat /*temperature*/, jfloat /*topP*/, jint /*topK*/,
    jlong /*seed*/, jstring /*grammar*/, jobject /*sink*/) {
    // TODO(vendor llama.cpp): tokenize, decode, sample, stream pieces via
    // sink.onToken(byte[]) until EOG/maxNewTokens/stop, then return
    // intArrayOf(promptTokens, generatedTokens). Null = failure, honestly.
    LOGI("generate: stub, no inference available");
    return nullptr;
}

JNIEXPORT void JNICALL
Java_com_kimisyl_obsidianlite_LlamaBridge_stopGeneration(JNIEnv * /*env*/, jobject /*thiz*/, jlong /*handle*/) {
    // TODO(vendor llama.cpp): set the per-handle atomic stop flag.
}

}  // extern "C"
