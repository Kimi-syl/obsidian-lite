# Obsidian Lite v0.1

Markdown notes that link themselves — plus tap-to-explain from a local model, with **no server**.

Open `index.html` in a browser (or serve the folder with any static file server for the smoothest module/WASM loading). Notes are stored in `localStorage`.

## Features

- **Markdown rendering** — headings, bold/italic, lists, tables, blockquotes, inline code and fenced code blocks.
- **Notes CRUD + search** — create, edit, delete; title, aliases and body are searchable. Everything persists in `localStorage`.
- **Auto-linking** — mentions of other notes' titles/aliases become links automatically, no `[[ ]]` needed.
  - Longest match first (`visible trade balance` beats `visible trade`)
  - First occurrence per concept per note only
  - Skips code blocks, inline code, existing links, and the note's own title/aliases
- **Backlinks + links out** — shown under every note.
- **Tap-to-explain** — tap an auto-linked concept and a local model explains it using only that note and its linked/backlinked notes, quoting the exact line it used, and saying so if the notes don't cover it.
- **Seed notes** — GDP, GNI, Value Added, Re-exports and Visible Trade cross-link each other so the idea verifies immediately.

Deliberately cut from v0.1: graph view, plugins, sync, accounts, embeddings/vector search.

## Local AI: adapted from PocketLLM

The local-inference design is copied/adapted from **[Kimi-syl/PocketLLM](https://github.com/Kimi-syl/PocketLLM)**:

- PocketLLM runs **GGUF models locally with llama.cpp**; Obsidian Lite does the same in the browser.
- PocketLLM's `LlamaEngine` keeps an **Empty / Loading / Ready / Error** state, **serializes generation** so one inference runs at a time, applies the model's **chat template**, **streams tokens**, and supports stopping. `LocalLlamaEngine` in `app.js` mirrors that shape.
- The one necessary adaptation: PocketLLM loads llama.cpp through Android/JVM **JNI**, which a browser cannot load. Here llama.cpp runs as **WebAssembly** via [wllama](https://github.com/ngxson/wllama), loaded from CDN, and you pick a `.gguf` file from disk.

There is **no server and no OpenAI-compatible endpoint configuration**: pick a small GGUF model under **Local AI**, tap **Load model**, then tap any auto-linked concept. The model file and your notes stay in the browser tab; nothing is sent anywhere for inference. (The wllama JS/WASM runtime itself is fetched from the jsDelivr CDN on first model load.)

Tips:

- Small quantized instruct models (roughly 0.5B–3B, Q4) are the practical browser range.
- Context size defaults to 4096; lower it if loading runs out of memory.
- Multi-threaded WASM needs cross-origin isolation headers (COOP/COEP) from your static host; without them it still runs single-threaded.

## Files

| File | Purpose |
| --- | --- |
| `index.html` | Page structure |
| `style.css` | Styling (light/dark via `prefers-color-scheme`) |
| `app.js` | Notes, markdown, auto-linker, backlinks, `LocalLlamaEngine` |

No build step, no framework, no platform-specific features.

## License

MIT — see [LICENSE](LICENSE). Local-inference approach adapted from Kimi-syl/PocketLLM; llama.cpp/WASM runtime by wllama.
