# Obsidian Lite for iOS

Native SwiftUI port of Obsidian Lite: Markdown notes that link themselves,
plus tap-to-explain from a local GGUF model. **No server.**

- **Deployment target: iOS 17.0.** No newer APIs are used.
- Notes persist as JSON in Application Support; first launch seeds the five
  Econ notes (GDP, GNI, Value Added, Re-exports, Visible Trade).
- Auto-linking: longest match first, first occurrence per concept per note,
  skips code, existing links and the note's own title/aliases; backlinks and
  links-out under every note.
- Tap an underlined concept → the local model explains it using only that
  note and its linked/backlinked notes, quoting the exact line, and saying
  so if the notes don't cover it.

## Build

Open `ObsidianLite.xcodeproj` in Xcode, pick your team under
Signing & Capabilities, and run on a device or simulator (iOS 17+).
The project is hand-written (no asset catalog, no storyboards); the shared
`ObsidianLite` scheme is included.

## Local AI: adapted from PocketLLM

The local-inference design is copied/adapted from
**[Kimi-syl/PocketLLM](https://github.com/Kimi-syl/PocketLLM)**:

- `LlamaEngine.swift` mirrors PocketLLM's `LlamaEngine`: Empty / Loading /
  Ready / Error state, serialized generation, chat template, streamed
  tokens, cooperative stop, GPU-offload gating with CPU retry.
- `LlamaBridge.h` is PocketLLM's iOS Objective-C++ bridge interface over
  llama.cpp (vision/mmproj entry points trimmed — explanation is text-only),
  exposed to Swift through `ObsidianLite-Bridging-Header.h`.
- Pick a `.gguf` model under **Local AI**; it is copied into the app
  container and loaded from there. Small quantized instruct models
  (roughly 0.5B–3B, Q4) are the practical on-device range.

### ⚠️ llama.cpp is not vendored yet

`LlamaBridge.mm` is an honest stub: loading a model fails with a clear
error instead of pretending. Everything else — notes, linking, rendering,
the explain prompt, engine state/serialization/streaming/stop — is real and
drives the bridge interface. To make inference real, follow the
`TODO(vendor llama.cpp)` steps at the top of `LlamaBridge.mm`: build the
llama.cpp XCFramework (Metal), add it to the target, and drop in
PocketLLM's bridge implementation behind the unchanged header.

## Files

| File | Purpose |
| --- | --- |
| `ObsidianLite/ObsidianLiteApp.swift` | App entry, store + engine injection |
| `ObsidianLite/ContentView.swift` | List/detail/edit/search, GGUF model picker |
| `ObsidianLite/NoteStore.swift` | Note model, JSON persistence, seed notes |
| `ObsidianLite/AutoLink.swift` | Longest-first auto-linker, backlinks |
| `ObsidianLite/MarkdownView.swift` | Simple Markdown renderer |
| `ObsidianLite/ExplainView.swift` | Grounded explain prompt + sheet |
| `ObsidianLite/LlamaEngine.swift` | PocketLLM-style local engine |
| `ObsidianLite/LlamaBridge.h/.mm` | PocketLLM bridge interface / stub |
| `ObsidianLite/ObsidianLite-Bridging-Header.h` | Swift ↔ ObjC++ bridge |
| `ObsidianLite/Info.plist` | Bundle info, Files-app model drop-in |

## License

MIT — see [../LICENSE](../LICENSE). Local-inference approach adapted from
Kimi-syl/PocketLLM.
