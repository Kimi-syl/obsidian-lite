# Obsidian Lite v1.0

Standalone Android (Kotlin/Compose) + iOS (SwiftUI, iOS 17+) markdown notes that link themselves, with tap-to-explain from a local GGUF model. No server, no accounts, no sync.

## Features (v1.0)
- **Inline editing**: the note page is the editor — title/aliases/body edited in place with autosave, no edit dialog/screen. Edit / Preview / Mindmap tabs, explain opens as an inline panel.
- **Format toolbar + fonts**: bold/italic/headings/lists/quote/code/link/LaTeX/table/rule inserted at the cursor; font family (sans/serif/mono, iOS also rounded) + size, persisted.
- **Auto markdown format**: one-tap or on-save normalisation (heading spacing, list markers/renumbering, blank lines, table padding; fenced code untouched).
- **LaTeX render**: `$…$` and `$$…$$` rendered as styled Unicode (Greek, super/subscripts, \\frac, \\sqrt, ∑∫∞≤≥…) — no web view, no network.
- **Image input**: pick a photo, it is copied into app storage, inserted as `![](images/…)`, rendered in preview.
- **OCR (bundled small model)**: Android ML Kit bundled text-recognition model ships in the APK (Latin script); iOS uses Apple's on-device Vision OCR (en + zh-Hant). Pick an image → extracted text lands in the note.
- **Summarise (bundled model)**: on-device extractive TextRank/TF summariser inserts/replaces a `## Summary` section; if a GGUF model is loaded it tries abstractive summary first, extractive fallback.
- **Mindmap**: generated from title/headings/lists/auto-links, drawn as a scrollable tree.
- Notes CRUD + search, persisted on device; seed Econ notes; auto-link titles/aliases (longest-match-first, first occurrence, skips code), backlinks + links-out; tap a concept for a grounded local-model explanation.

## Local AI — adapted from PocketLLM
Engine design copied/adapted from [Kimi-syl/PocketLLM](https://github.com/Kimi-syl/PocketLLM): `LlamaEngine` Empty/Loading/Ready/Error state, serialized generation, chat template, token streaming, cooperative stop, GPU→CPU fallback. Android keeps PocketLLM's JNI bridge shape (`LlamaBridge` external funs); iOS keeps its ObjC++ `LlamaContext` bridge.

**llama.cpp v1.2.0** (pinned, fetched at build — 252MB source not vendored): Android CMake FetchContent builds it and links the real JNI bridge; iOS run `ios/scripts/build-llama.sh` once to build `llama.xcframework` (Metal), already wired into the Xcode project. Shared core in `native/llama_core.h`: GGUF load, chat template, sampler chain, streaming decode, stop.

## Build
- Android: open `android/` in Android Studio (AGP 8.7.3, Kotlin 2.0.21, SDK 35, min 26), run `gradle wrapper` if needed, Build APK. See android/README.md.
- iOS: open `ios/ObsidianLite.xcodeproj` in Xcode, pick your team, run on iOS 17+ device. See ios/README.md.
- Web prototype kept in `web/` (open index.html).

## License
MIT. Local-inference approach adapted from Kimi-syl/PocketLLM.
