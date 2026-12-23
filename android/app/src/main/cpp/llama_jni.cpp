// Real llama.cpp JNI bridge, shape adapted from Kimi-syl/PocketLLM.
#include <jni.h>
#include <android/log.h>
#include "../../../../../native/llama_core.h"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO,"ObsidianLiteLlama",__VA_ARGS__)
static ObsidianLlama* from(jlong h){return reinterpret_cast<ObsidianLlama*>(h);}
static std::string str(JNIEnv* e,jstring s){if(!s)return{};const char*c=e->GetStringUTFChars(s,nullptr);std::string r=c?c:"";if(c)e->ReleaseStringUTFChars(s,c);return r;}
extern "C" {
JNIEXPORT void JNICALL Java_com_kimisyl_obsidianlite_LlamaBridge_backendInit(JNIEnv*,jobject){llama_backend_init();}
JNIEXPORT jstring JNICALL Java_com_kimisyl_obsidianlite_LlamaBridge_backendInfo(JNIEnv*e,jobject){
  return e->NewStringUTF(llama_supports_gpu_offload()?"llama.cpp v1.2.0 (GPU offload available)":"llama.cpp v1.2.0 (CPU)");}
JNIEXPORT jboolean JNICALL Java_com_kimisyl_obsidianlite_LlamaBridge_supportsGpuOffload(JNIEnv*,jobject){
  return llama_supports_gpu_offload()?JNI_TRUE:JNI_FALSE;}
JNIEXPORT jlong JNICALL Java_com_kimisyl_obsidianlite_LlamaBridge_loadModel(
 JNIEnv*e,jobject,jstring path,jint ctx,jint batch,jint threads,jint gpu){
  auto* l=new ObsidianLlama(); std::string err;
  if(!l->load(str(e,path).c_str(),ctx,batch,threads,gpu,err)){LOGI("load failed: %s",err.c_str());delete l;return -1;}
  return reinterpret_cast<jlong>(l);}
JNIEXPORT void JNICALL Java_com_kimisyl_obsidianlite_LlamaBridge_freeModel(JNIEnv*,jobject,jlong h){delete from(h);}
JNIEXPORT jint JNICALL Java_com_kimisyl_obsidianlite_LlamaBridge_contextLength(JNIEnv*,jobject,jlong h){
  return h?(jint)llama_n_ctx(from(h)->ctx):0;}
JNIEXPORT jstring JNICALL Java_com_kimisyl_obsidianlite_LlamaBridge_applyChatTemplate(
 JNIEnv*e,jobject,jlong h,jobjectArray roles,jobjectArray contents){
  if(!h)return nullptr; std::vector<std::pair<std::string,std::string>> m;
  jsize n=e->GetArrayLength(roles);
  for(jsize i=0;i<n;i++)m.push_back({str(e,(jstring)e->GetObjectArrayElement(roles,i)),
                                     str(e,(jstring)e->GetObjectArrayElement(contents,i))});
  auto out=from(h)->chat(m); return out.empty()?nullptr:e->NewStringUTF(out.c_str());}
JNIEXPORT jintArray JNICALL Java_com_kimisyl_obsidianlite_LlamaBridge_generate(
 JNIEnv*e,jobject,jlong h,jstring prompt,jint maxTok,jfloat temp,jfloat topP,jint topK,jlong seed,jstring,jobject sink){
  if(!h)return nullptr;
  jclass cls=e->GetObjectClass(sink);
  jmethodID mid=e->GetMethodID(cls,"onToken","([B)Z"); if(!mid)return nullptr;
  auto r=from(h)->generate(str(e,prompt),maxTok,temp,topP,topK,(uint32_t)seed,
    [&](const char* data,size_t len)->bool{
      jbyteArray arr=e->NewByteArray((jsize)len);
      e->SetByteArrayRegion(arr,0,(jsize)len,reinterpret_cast<const jbyte*>(data));
      jboolean cont=e->CallBooleanMethod(sink,mid,arr); e->DeleteLocalRef(arr);
      return cont==JNI_TRUE && !e->ExceptionCheck();});
  if(r.first<0)return nullptr;
  jintArray out=e->NewIntArray(2); jint v[2]={r.first,r.second};
  e->SetIntArrayRegion(out,0,2,v); return out;}
JNIEXPORT void JNICALL Java_com_kimisyl_obsidianlite_LlamaBridge_stopGeneration(JNIEnv*,jobject,jlong h){
  if(h)from(h)->stop=true;}
}
