cmake_minimum_required(VERSION 3.22.1)
project("pocketllm")
include(FetchContent)
# Pinned llama.cpp v1.2.0 (7b923e6) — fetched at build, not vendored (252MB).
FetchContent_Declare(llama_cpp
  GIT_REPOSITORY https://github.com/ggml-org/llama.cpp.git
  GIT_TAG v1.2.0 GIT_SHALLOW TRUE)
set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_APP OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)
FetchContent_MakeAvailable(llama_cpp)
add_library(pocketllm SHARED llama_jni.cpp)
target_include_directories(pocketllm PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/../../../../native)
target_compile_features(pocketllm PRIVATE cxx_std_17)
find_library(log-lib log)
target_link_libraries(pocketllm llama ggml ${log-lib})
