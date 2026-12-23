// Real llama.cpp bridge (v1.2.0 XCFramework via ios/scripts/build-llama.sh),
// shape adapted from Kimi-syl/PocketLLM.
#import "LlamaBridge.h"
#include "../../native/llama_core.h"
static NSString *gLogPath=nil;
BOOL LlamaSupportsGpuOffload(void){return llama_supports_gpu_offload()?YES:NO;}
void LlamaGlobalInit(void){llama_backend_init();}
void LlamaBackendFree(void){llama_backend_free();}
@implementation LlamaContext { ObsidianLlama *_llama; }
+ (void)setLogPath:(NSString*)path{gLogPath=[path copy];}
- (nullable instancetype)initWithModelPath:(NSString*)path contextSize:(int32_t)cs
 batchSize:(int32_t)bs threads:(int)threads nGpuLayers:(int32_t)gpu
 error:(NSError*_Nullable*_Nullable)error{
  self=[super init]; if(!self)return nil;
  _llama=new ObsidianLlama(); std::string err;
  if(!_llama->load(path.UTF8String,cs,bs,threads,gpu,err)){
    if(error)*error=[NSError errorWithDomain:@"com.obsidianlite.llama" code:1
      userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithUTF8String:err.c_str()]}];
    delete _llama; _llama=nullptr; return nil;}
  return self;}
- (void)dealloc{delete _llama;}
- (nullable NSString*)applyTemplate:(NSArray<NSArray<NSString*>*>*)messages{
  std::vector<std::pair<std::string,std::string>> m;
  for(NSArray<NSString*>*pair in messages)if(pair.count>=2)
    m.push_back({pair[0].UTF8String,pair[1].UTF8String});
  auto out=_llama->chat(m);
  return out.empty()?nil:[NSString stringWithUTF8String:out.c_str()];}
- (void)generate:(NSString*)prompt maxTokens:(int)maxTokens temperature:(float)temp
 topP:(float)topP topK:(int)topK onToken:(void(^)(NSString*))onToken
 completion:(void(^)(int,int,BOOL))completion{
  ObsidianLlama* llama=_llama; std::string p=prompt.UTF8String;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{
    auto r=llama->generate(p,maxTokens,temp,topP,topK,LLAMA_DEFAULT_SEED,
      [&](const char*data,size_t len)->bool{
        NSString*piece=[[NSString alloc]initWithBytes:data length:len encoding:NSUTF8StringEncoding];
        if(piece&&onToken)onToken(piece); return true;});
    if(completion)completion(MAX(r.first,0),MAX(r.second,0),llama->stop.load()?YES:NO);});}
- (void)stop{if(_llama)_llama->stop=true;}
- (int32_t)contextLength{return _llama?(int32_t)llama_n_ctx(_llama->ctx):0;}
- (BOOL)usingGpu{return _llama&&_llama->gpu?YES:NO;}
@end
