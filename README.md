# Obsidian Lite v0.1

Standalone Android (Kotlin/Compose) + iOS (SwiftUI, iOS 17+) markdown notes that link themselves, with tap-to-explain from a local GGUF model. No server, no accounts, no sync.

## Features
- Notes CRUD + search, persisted on device; seed Econ notes (GDP, GNI, Value Added, Re-exports, Visible Trade)
- Markdown render: headings, bold/italic, lists, code, blockquotes (iOS also tables)
- Auto-link titles/aliases: longest-match-first, first occurrence per concept, skips code/links/own title; backlinks + links-out
- Tap a linked concept: grounded explanation using only linked notes, quoting the exact line, saying if not covered

## Local AI — adapted from PocketLLM
Engine design copied/adapted from [Kimi-syl/PocketLLM](https://github.com/Kimi-syl/PocketLLM): `LlamaEngine` Empty/Loading/Ready/Error state, serialized generation, chat template, token streaming, cooperative stop, GPU→CPU fallback. Android keeps PocketLLM's JNI bridge shape (`LlamaBridge` external funs); iOS keeps its ObjC++ `LlamaContext` bridge.

**Honest status:** llama.cpp itself is not vendored yet. Native bridges are stubs that fail model load with a clear error — no fake inference. Vendoring steps are in `android/README.md` and `ios/README.md` (add llama.cpp submodule/XCFramework, drop in PocketLLM's JNI/ObjC++ implementation).

## Build
- Android: open `android/` in Android Studio (AGP 8.7.3, Kotlin 2.0.21, SDK 35, min 26), run `gradle wrapper` if needed, Build APK. See android/README.md.
- iOS: open `ios/ObsidianLite.xcodeproj` in Xcode, pick your team, run on iOS 17+ device. See ios/README.md.
- Web prototype kept in `web/` (open index.html).

## License
MIT. Local-inference approach adapted from Kimi-syl/PocketLLM.
