#pragma once
#include <llama.h>
#include <atomic>
#include <cstring>
#include <functional>
#include <string>
#include <vector>
// Shared llama.cpp core (pinned ggml-org/llama.cpp v1.2.0), adapted from PocketLLM engine shape.
struct ObsidianLlama {
  llama_model* model=nullptr; llama_context* ctx=nullptr; std::atomic<bool> stop{false}; bool gpu=false;
  ~ObsidianLlama(){ if(ctx) llama_free(ctx); if(model) llama_model_free(model); }
  bool load(const char* path,int nctx,int nbatch,int threads,int gpuLayers,std::string& err){
    llama_backend_init();
    auto mp=llama_model_default_params(); mp.n_gpu_layers=gpuLayers;
    model=llama_model_load_from_file(path,mp);
    if(!model){err="llama_model_load_from_file failed (bad GGUF or OOM)";return false;}
    auto cp=llama_context_default_params(); cp.n_ctx=nctx>0?nctx:4096; cp.n_batch=nbatch>0?nbatch:512;
    cp.n_threads=threads>0?threads:4; cp.n_threads_batch=cp.n_threads;
    ctx=llama_init_from_model(model,cp);
    if(!ctx){err="llama_init_from_model failed";return false;}
    gpu=gpuLayers>0; return true;
  }
  std::string chat(const std::vector<std::pair<std::string,std::string>>& msgs){
    const char* tmpl=llama_model_chat_template(model,nullptr); if(!tmpl) return {};
    std::vector<llama_chat_message> m; for(auto&x:msgs)m.push_back({x.first.c_str(),x.second.c_str()});
    int32_t n=llama_chat_apply_template(tmpl,m.data(),m.size(),true,nullptr,0);
    if(n<=0)return {}; std::string out(n,'\0');
    llama_chat_apply_template(tmpl,m.data(),m.size(),true,out.data(),n); return out;
  }
  // returns {prompt,generated} or {-1,-1}; sink false stops
  std::pair<int,int> generate(const std::string& prompt,int maxTokens,float temp,float topP,int topK,uint32_t seed,
                              const std::function<bool(const char*,size_t)>& sink){
    stop=false; llama_memory_clear(llama_get_memory(ctx),true); const llama_vocab* vocab=llama_model_get_vocab(model);
    int32_t need=llama_tokenize(vocab,prompt.c_str(),(int32_t)prompt.size(),nullptr,0,true,true);
    if(need==0)return{-1,-1}; std::vector<llama_token> toks(std::abs(need));
    int32_t n=llama_tokenize(vocab,prompt.c_str(),(int32_t)prompt.size(),toks.data(),(int32_t)toks.size(),true,true);
    if(n<0)return{-1,-1}; toks.resize(n);
    if(n+(maxTokens>0?maxTokens:512)>(int32_t)llama_n_ctx(ctx)) return{-1,-1};
    auto sp=llama_sampler_chain_default_params(); llama_sampler* smpl=llama_sampler_chain_init(sp);
    if(topK>0)llama_sampler_chain_add(smpl,llama_sampler_init_top_k(topK));
    if(topP>0&&topP<1)llama_sampler_chain_add(smpl,llama_sampler_init_top_p(topP,1));
    if(temp>0){llama_sampler_chain_add(smpl,llama_sampler_init_temp(temp));
      llama_sampler_chain_add(smpl,llama_sampler_init_dist(seed));}
    else llama_sampler_chain_add(smpl,llama_sampler_init_greedy());
    llama_batch batch=llama_batch_get_one(toks.data(),n);
    int generated=0; int limit=maxTokens>0?maxTokens:512;
    while(generated<limit && !stop.load()){
      if(llama_decode(ctx,batch)!=0){llama_sampler_free(smpl);return{-1,-1};}
      llama_token id=llama_sampler_sample(smpl,ctx,-1);
      if(llama_vocab_is_eog(vocab,id))break;
      char buf[256]; int32_t len=llama_token_to_piece(vocab,id,buf,sizeof(buf),0,true);
      if(len<0){std::string big(-len,'\0'); len=llama_token_to_piece(vocab,id,big.data(),-len,0,true);
        if(len>0 && !sink(big.data(),len))break;}
      else if(len>0 && !sink(buf,len))break;
      generated++; batch=llama_batch_get_one(&id,1);
      // batch token pointer must outlive decode: use static thread_local storage via toks push
      toks.push_back(id); batch=llama_batch_get_one(&toks.back(),1);
    }
    llama_sampler_free(smpl); return{n,generated};
  }
};
