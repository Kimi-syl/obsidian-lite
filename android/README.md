# Obsidian Lite — Android

Kotlin + Jetpack Compose app, package `com.kimisyl.obsidianlite`. Markdown
notes that link themselves, plus tap-to-explain from a local GGUF model.
No server, no account, and deliberately **no INTERNET permission**.

## Features

- **Notes CRUD + search** — create/edit/delete; title, aliases and body are
  searchable. Persisted as JSON in app-private `filesDir/notes.json`
  (atomic temp-file + rename writes; a corrupt file is kept as
  `notes.corrupt.json` and the seed notes are restored).
- **Seed notes** — GDP, GNI, Value Added, Re-exports, Visible Trade; they
  cross-link each other so the idea verifies immediately.
- **Markdown rendering** — headings, bold, bullet/numbered lists,
  blockquotes, inline code and fenced code blocks.
- **Auto-linking** — mentions of other notes' titles/aliases become tappable
  links, no `[[ ]]` needed. Longest match first (`visible trade balance`
  beats `visible trade`), first occurrence per concept per note, skips code
  blocks/inline code and the note's own title/aliases, case-insensitive with
  word boundaries.
- **Backlinks + links out** — shown under every note.
- **Tap-to-explain** — tap an auto-linked concept and the local model
  explains it using only that note plus its linked/backlinked notes, quoting
  the exact line it used, and saying so if the notes don't cover it. If no
  model is ready, the dialog shows the exact grounded prompt that would be
  sent instead of pretending.

## Local AI: adapted from PocketLLM, native side is a stub

The engine design is copied/adapted from
**[Kimi-syl/PocketLLM](https://github.com/Kimi-syl/PocketLLM)**:

- `LlamaEngine.kt` — PocketLLM's Empty/Loading/Ready/Error state, serialized
  generation (Mutex, single native thread), chat-template application, token
  streaming, cooperative stop, GPU-offload fallback.
- `LlamaBridge.kt` — `System.loadLibrary("pocketllm")` guarded into a
  `loadError`, plus the core JNI `external fun`s. PocketLLM's dual
  CPU-kernel builds, quantizer, LoRA and mmproj/vision are dropped as
  unnecessary here.
- Model picker uses the Storage Access Framework and copies the picked
  `.gguf` into `filesDir/models/` (llama.cpp needs a real file path).

**Honest status:** `app/src/main/cpp/llama_jni.cpp` is a stub. llama.cpp is
not vendored yet, so `loadModel` returns `-1`, `generate` returns null, and
the UI reports the failure — inference is not faked. The TODO in
`app/src/main/cpp/CMakeLists.txt` lists the vendoring steps (submodule
llama.cpp, link `llama`/`ggml`, implement the JNI bodies mirroring
PocketLLM's `llama_jni.cpp`).

## Building

Open `android/` in Android Studio (it will generate the Gradle wrapper jar
from `gradle/wrapper/gradle-wrapper.properties`, Gradle 8.9), or with a
local Gradle:

```sh
cd android
gradle wrapper   # only if gradlew is missing
./gradlew assembleDebug
```

Requires JDK 17, Android SDK 35 and an NDK + CMake 3.22.1 (for the native
stub library). ABIs: `arm64-v8a`, `x86_64`. Min SDK 26.

## Files

| File | Purpose |
| --- | --- |
| `app/src/main/java/com/kimisyl/obsidianlite/MainActivity.kt` | Compose UI, markdown renderer, model picker, explain dialog |
| `app/src/main/java/com/kimisyl/obsidianlite/Notes.kt` | Note model, JSON store, seed Econ notes |
| `app/src/main/java/com/kimisyl/obsidianlite/AutoLink.kt` | Auto-linker, backlinks/links-out, grounded explain prompt |
| `app/src/main/java/com/kimisyl/obsidianlite/LlamaEngine.kt` | Engine state + serialized streaming generation (PocketLLM-adapted) |
| `app/src/main/java/com/kimisyl/obsidianlite/LlamaBridge.kt` | JNI bridge (PocketLLM-adapted) |
| `app/src/main/cpp/CMakeLists.txt`, `llama_jni.cpp` | Native stub + llama.cpp vendoring TODO |
