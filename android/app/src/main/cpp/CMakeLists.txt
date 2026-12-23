cmake_minimum_required(VERSION 3.22.1)
project("pocketllm")

# Native library name matches System.loadLibrary("pocketllm") in
# LlamaBridge.kt, adapted from Kimi-syl/PocketLLM.
#
# STATUS: stub. llama_jni.cpp implements every JNI entry point honestly —
# loadModel returns -1 and generate returns null — so the app builds and the
# UI reports "Failed to load" instead of faking inference.
#
# TODO(vendor llama.cpp): to make inference real,
#   1. Add llama.cpp as a submodule or vendored copy, e.g.
#        git submodule add https://github.com/ggml-org/llama.cpp third_party/llama.cpp
#      (pin a release tag; PocketLLM's llama_jni.cpp is the reference for the
#      exact llama_* calls, sampler setup and TokenSink callback plumbing).
#   2. Uncomment the add_subdirectory/link lines below.
#   3. Replace the stub bodies in llama_jni.cpp with real llama_model /
#      llama_context handling: load, chat template, decode loop streaming
#      pieces through TokenSink.onToken, cooperative stop flag.
#
# set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
# set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
# set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
# add_subdirectory(third_party/llama.cpp)

add_library(pocketllm SHARED llama_jni.cpp)

find_library(log-lib log)

target_link_libraries(pocketllm
    ${log-lib}
    # TODO(vendor llama.cpp): llama ggml
)
