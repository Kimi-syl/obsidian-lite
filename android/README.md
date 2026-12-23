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

## Local AI: llama.cpp v1.2.0, adapted from PocketLLM

Android CMake FetchContent fetches pinned ggml-org/llama.cpp v1.2.0 at build and links real JNI bridge (`llama_jni.cpp` + `native/llama_core.h`). First build needs network + NDK/CMake; no INTERNET permission in app itself.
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
native library). ABIs: `arm64-v8a`, `x86_64`. Min SDK 26.

## Files

| File | Purpose |
| --- | --- |
| `app/src/main/java/com/kimisyl/obsidianlite/MainActivity.kt` | Compose UI, markdown renderer, model picker, explain dialog |
| `app/src/main/java/com/kimisyl/obsidianlite/Notes.kt` | Note model, JSON store, seed Econ notes |
| `app/src/main/java/com/kimisyl/obsidianlite/AutoLink.kt` | Auto-linker, backlinks/links-out, grounded explain prompt |
| `app/src/main/java/com/kimisyl/obsidianlite/LlamaEngine.kt` | Engine state + serialized streaming generation (PocketLLM-adapted) |
| `app/src/main/java/com/kimisyl/obsidianlite/LlamaBridge.kt` | JNI bridge (PocketLLM-adapted) |
| `app/src/main/cpp/CMakeLists.txt`, `llama_jni.cpp` | Real llama.cpp JNI bridge (FetchContent v1.2.0) |
