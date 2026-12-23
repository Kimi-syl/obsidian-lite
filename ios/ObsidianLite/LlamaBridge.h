//
//  LlamaBridge.h
//  ObsidianLite
//
//  Adapted from Kimi-syl/PocketLLM (https://github.com/Kimi-syl/PocketLLM):
//  the Objective-C++ wrapper over llama.cpp that PocketLLM uses on iOS,
//  mirroring its Android JNI bridge (llama_jni.cpp) — one context per model,
//  serialized generation, cooperative stop.
//
//  Trimmed for Obsidian Lite: the vision/mmproj entry points
//  (loadVisionWithMmprojPath:, visionMarker, describeImage:…) are dropped
//  because note explanation is text-only. Everything kept here has the
//  same signature as in PocketLLM, so its real implementation can be
//  dropped in once llama.cpp is vendored (see LlamaBridge.mm).
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#if defined(__cplusplus)
extern "C" {
#endif
BOOL LlamaSupportsGpuOffload(void);
void LlamaGlobalInit(void);
/// Tears down the global llama backend, including the ggml-Metal device.
/// The reverse of LlamaGlobalInit; safe to call when nothing is loaded.
void LlamaBackendFree(void);
#if defined(__cplusplus)
}
#endif

@interface LlamaContext : NSObject

/// Lets Swift hand the bridge the exact path of the app log, so the native
/// writer cannot diverge from the one the UI reads.
+ (void)setLogPath:(NSString *)path;

- (nullable instancetype)initWithModelPath:(NSString *)path
                               contextSize:(int32_t)contextSize
                                 batchSize:(int32_t)batchSize
                                   threads:(int)threads
                                nGpuLayers:(int32_t)nGpuLayers
                                     error:(NSError * _Nullable * _Nullable)error;

/// messages: array of @[role, content] pairs; returns the rendered prompt
/// using the model's own chat template, or nil if it has none.
- (nullable NSString *)applyTemplate:(NSArray<NSArray<NSString *> *> *)messages;

/// Streams generated pieces through onToken (called on a background queue),
/// then calls completion exactly once. Cooperative: -stop ends generation
/// early and completion reports stopped=YES.
- (void)generate:(NSString *)prompt
       maxTokens:(int)maxTokens
      temperature:(float)temperature
             topP:(float)topP
             topK:(int)topK
          onToken:(void (^)(NSString *piece))onToken
       completion:(void (^)(int promptTokens, int generatedTokens, BOOL stopped))completion;

- (void)stop;
- (int32_t)contextLength;

/// YES when the model was loaded with its layers offloaded to the GPU.
@property (nonatomic, readonly) BOOL usingGpu;

@end

NS_ASSUME_NONNULL_END
