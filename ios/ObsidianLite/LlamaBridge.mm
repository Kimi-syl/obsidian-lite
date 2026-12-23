//
//  LlamaBridge.mm
//  ObsidianLite
//
//  STUB — llama.cpp is not vendored yet, so model loading honestly fails.
//
//  The interface is adapted from Kimi-syl/PocketLLM
//  (https://github.com/Kimi-syl/PocketLLM), whose iOS bridge wraps
//  llama.cpp the same way its Android JNI bridge (llama_jni.cpp) does.
//  This file implements that interface with no inference behind it:
//  initWithModelPath:… always returns nil with a descriptive NSError, so
//  the app builds, runs, and tells the user exactly what is missing
//  instead of pretending a model loaded.
//
//  TODO(vendor llama.cpp): to make local explanation real —
//    1. Build llama.cpp as an XCFramework for iOS (arm64 device +
//       simulator slices, Metal enabled), e.g. with llama.cpp's
//       build-xcframework.sh, and put it in ios/Frameworks/.
//    2. Add the XCFramework to the ObsidianLite target (Frameworks,
//       Libraries, and Embedded Content → Embed & Sign) and add
//       ios/Frameworks to FRAMEWORK_SEARCH_PATHS in the project.
//    3. Replace this stub with PocketLLM's real bridge implementation:
//       llama_backend_init / llama_model_load_from_file /
//       llama_init_from_model in init, llama_chat_apply_template in
//       applyTemplate:, the sampler chain + token loop in generate:…,
//       and an atomic stop flag checked per token in -stop.
//    4. Keep the signatures in LlamaBridge.h unchanged — LlamaEngine.swift
//       already drives state, serialization, streaming and stop against
//       them, mirroring PocketLLM's LlamaEngine.
//

#import "LlamaBridge.h"

static NSString *const LlamaBridgeErrorDomain = @"com.obsidianlite.llama";
static NSString *gLogPath = nil;

BOOL LlamaSupportsGpuOffload(void) {
    // No llama.cpp backend is linked yet, so there is nothing to offload to.
    return NO;
}

void LlamaGlobalInit(void) {
    // TODO(vendor llama.cpp): llama_backend_init().
}

void LlamaBackendFree(void) {
    // TODO(vendor llama.cpp): llama_backend_free(). Safe no-op in the stub.
}

@implementation LlamaContext

+ (void)setLogPath:(NSString *)path {
    gLogPath = [path copy];
}

- (nullable instancetype)initWithModelPath:(NSString *)path
                               contextSize:(int32_t)contextSize
                                 batchSize:(int32_t)batchSize
                                   threads:(int)threads
                                nGpuLayers:(int32_t)nGpuLayers
                                     error:(NSError * _Nullable * _Nullable)error {
    (void)contextSize; (void)batchSize; (void)threads; (void)nGpuLayers;
    if (error != NULL) {
        NSString *message = [NSString stringWithFormat:
            @"llama.cpp is not vendored in this build yet, so %@ cannot load. "
             "See the TODO in ios/ObsidianLite/LlamaBridge.mm: build the "
             "llama.cpp XCFramework, add it to the target, and drop in "
             "PocketLLM's bridge implementation (Kimi-syl/PocketLLM).",
            path.lastPathComponent ?: @"the model"];
        *error = [NSError errorWithDomain:LlamaBridgeErrorDomain
                                     code:1
                                 userInfo:@{NSLocalizedDescriptionKey: message}];
    }
    return nil;
}

- (nullable NSString *)applyTemplate:(NSArray<NSArray<NSString *> *> *)messages {
    (void)messages;
    return nil; // No model, no chat template. LlamaEngine falls back to ChatML.
}

- (void)generate:(NSString *)prompt
       maxTokens:(int)maxTokens
      temperature:(float)temperature
             topP:(float)topP
             topK:(int)topK
          onToken:(void (^)(NSString *piece))onToken
       completion:(void (^)(int promptTokens, int generatedTokens, BOOL stopped))completion {
    (void)prompt; (void)maxTokens; (void)temperature; (void)topP; (void)topK;
    (void)onToken;
    // Unreachable in practice (init always fails), but honour the contract:
    // completion is called exactly once.
    if (completion != nil) {
        completion(0, 0, YES);
    }
}

- (void)stop {
    // Nothing is generating in the stub.
}

- (int32_t)contextLength {
    return 0;
}

- (BOOL)usingGpu {
    return NO;
}

@end
