"use strict";

const NOTES_KEY = "obsidian-lite.notes.v1";
/*
 * Local inference, adapted from Kimi-syl/PocketLLM
 * (https://github.com/Kimi-syl/PocketLLM).
 *
 * PocketLLM's LlamaEngine loads a GGUF model through llama.cpp, keeps an
 * Empty/Loading/Ready/Error state, serializes generation through one lock,
 * applies the model's chat template, streams tokens, and supports stopping.
 * PocketLLM itself uses Android/JVM JNI; a browser cannot load that native
 * library, so this port keeps the same engine shape and runs llama.cpp as
 * WebAssembly via wllama. No server and no network inference are involved:
 * the user picks a .gguf file and it stays in the tab.
 */
const WLLAMA_MODULE_URL = "https://cdn.jsdelivr.net/npm/@wllama/wllama@3.0.0/esm/index.js";
const WLLAMA_WASM_URL = "https://cdn.jsdelivr.net/npm/@wllama/wllama@3.0.0/esm/wasm/wllama.wasm";

class LocalLlamaEngine {
  constructor(onState = () => {}) {
    this.state = { kind: "empty" };
    this.onState = onState;
    this.runtime = null;
    this.queue = Promise.resolve();
    this.stopRequested = false;
  }

  setState(state) {
    this.state = state;
    this.onState(state);
  }

  get busy() {
    return this.state.kind === "loading" || this.state.kind === "generating";
  }

  async load(file, contextSize = 4096) {
    if (!file) throw new Error("Choose a .gguf model file first.");
    if (!/\.gguf$/i.test(file.name)) throw new Error("PocketLLM models are GGUF files; choose a .gguf file.");
    const run = async () => {
      this.setState({ kind: "loading", model: file.name });
      try {
        await this.unloadInternal();
        const { Wllama } = await import(WLLAMA_MODULE_URL);
        this.runtime = new Wllama({ default: WLLAMA_WASM_URL });
        const ctx = Math.min(32768, Math.max(512, Number(contextSize) || 4096));
        // PocketLLM: loadModel(path, contextSize, batchSize, threads, gpuLayers).
        // Browser equivalent: load the picked File into llama.cpp/WASM.
        await this.runtime.loadModel([file], { n_ctx: ctx });
        this.setState({ kind: "ready", model: file.name.replace(/\.gguf$/i, ""), contextSize: ctx });
      } catch (error) {
        this.runtime = null;
        this.setState({ kind: "error", message: error.message || String(error) });
        throw error;
      }
    };
    this.queue = this.queue.then(run, run);
    return this.queue;
  }

  async unloadInternal() {
    if (this.runtime?.exit) await this.runtime.exit();
    this.runtime = null;
  }

  async unload() {
    const run = async () => {
      await this.unloadInternal();
      this.setState({ kind: "empty" });
    };
    this.queue = this.queue.then(run, run);
    return this.queue;
  }

  stop() {
    this.stopRequested = true;
  }

  async generate(messages, { maxTokens = 512, temperature = 0.2, onToken = () => {} } = {}) {
    const run = async () => {
      if (!this.runtime || this.state.kind !== "ready") {
        throw new Error("Load a GGUF model in Local AI settings first.");
      }
      this.stopRequested = false;
      const readyState = this.state;
      this.setState({ kind: "generating", model: readyState.model, contextSize: readyState.contextSize });
      try {
        // wllama applies the GGUF chat template, mirroring PocketLLM's
        // applyChatTemplate + streamed token sink.
        const stream = await this.runtime.createChatCompletion({
          messages,
          max_tokens: maxTokens,
          temperature,
          stream: true
        });
        let text = "";
        for await (const chunk of stream) {
          if (this.stopRequested) break;
          const delta = chunk?.choices?.[0]?.delta?.content || "";
          if (delta) {
            text += delta;
            onToken(delta, text);
          }
        }
        return text.trim();
      } finally {
        this.setState(readyState);
      }
    };
    // PocketLLM serializes inference: one generation at a time.
    this.queue = this.queue.then(run, run);
    return this.queue;
  }
}

const SEED_NOTES = [
  {
    id: "gdp",
    title: "GDP",
    aliases: ["Gross Domestic Product"],
    body: `# GDP

**GDP** is the total value added produced within an economy during a period.

Exports can be larger than the contribution to GDP because imported inputs are deducted and only local value added counts. Re-exports also need care: the full re-export value is not local production.

GNI differs from GDP because GNI includes net factor income from abroad. The visible trade balance is only one part of expenditure and trade.

> Production location decides GDP; ownership and income flows matter for GNI.`
  },
  {
    id: "gni",
    title: "GNI",
    aliases: ["Gross National Income"],
    body: `# GNI

**GNI** starts with GDP and adds net factor income received from abroad, then subtracts factor income paid abroad.

A foreign airline paying rent for premises in Hong Kong contributes to Hong Kong GDP because the rental service is produced there. Whether the income stays with residents affects GNI.

Value added is still the production measure underneath both concepts.`
  },
  {
    id: "value-added",
    title: "Value Added",
    aliases: ["value added"],
    body: `# Value Added

**Value added** is output value minus intermediate consumption.

If a firm exports goods but uses imported raw materials, GDP counts only the firm's value added, not the full export value. The same logic applies to re-exports: local transport, storage and trading margins may count, but the imported goods themselves were not produced locally.

This is why GDP is a production measure rather than a sales total.`
  },
  {
    id: "re-exports",
    title: "Re-exports",
    aliases: ["re-exports", "re-export"],
    body: `# Re-exports

**Re-exports** are goods imported and then exported again, often with little or no transformation.

Their full value should not be counted as local GDP. Only local value added, such as logistics and trading services, is local production.

Re-exports can make the visible trade balance look large even when local production is much smaller.`
  },
  {
    id: "visible-trade",
    title: "Visible Trade",
    aliases: ["visible trade balance", "visible trade"],
    body: `# Visible Trade

The **visible trade balance** is exports of goods minus imports of goods.

It includes re-exports, so it is not the same as GDP. Imported inputs and goods produced in earlier years also mean export value can exceed current local value added.

GNI is broader in a different way because it follows residents' income rather than only goods trade.`
  }
];

function escapeHtml(value) {
  return String(value)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#039;");
}

function escapeRegExp(value) {
  return String(value).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

function normalise(value) {
  return String(value || "").trim().toLowerCase();
}

function noteTerms(note) {
  return [note.title, ...(note.aliases || [])]
    .map((term) => String(term || "").trim())
    .filter(Boolean);
}

function buildTermIndex(notes, currentNote) {
  const ownTerms = new Set(noteTerms(currentNote).map(normalise));
  const byTerm = new Map();

  for (const note of notes) {
    if (note.id === currentNote.id) continue;
    for (const term of noteTerms(note)) {
      const key = normalise(term);
      if (!key || ownTerms.has(key) || byTerm.has(key)) continue;
      byTerm.set(key, { term, note });
    }
  }

  // Longest first: "visible trade balance" must win over "visible trade".
  return [...byTerm.values()].sort((a, b) => b.term.length - a.term.length);
}

function findAutoLinks(note, notes) {
  const terms = buildTermIndex(notes, note);
  const textWithoutCode = String(note.body || "")
    .replace(/```[\s\S]*?```/g, " ")
    .replace(/`[^`]*`/g, " ")
    .replace(/\[[^\]]*\]\([^)]*\)/g, " ");
  const found = [];
  const seen = new Set();

  for (const { term, note: target } of terms) {
    if (seen.has(target.id)) continue;
    const pattern = new RegExp(`(?<![\\p{L}\\p{N}_])${escapeRegExp(term)}(?![\\p{L}\\p{N}_])`, "iu");
    if (pattern.test(textWithoutCode)) {
      seen.add(target.id);
      found.push(target);
    }
  }
  return found;
}

function autoLinkText(escapedText, terms, linkedIds) {
  if (!terms.length) return escapedText;
  const alternatives = terms.map(({ term }) => escapeRegExp(escapeHtml(term))).join("|");
  const pattern = new RegExp(`(?<![\\p{L}\\p{N}_])(${alternatives})(?![\\p{L}\\p{N}_])`, "giu");
  const byNormalisedTerm = new Map(terms.map((entry) => [normalise(entry.term), entry]));

  return escapedText.replace(pattern, (match) => {
    const entry = byNormalisedTerm.get(normalise(match));
    if (!entry || linkedIds.has(entry.note.id)) return match;
    linkedIds.add(entry.note.id);
    return `<a href="#" class="auto-link" data-note-id="${escapeHtml(entry.note.id)}" data-concept="${escapeHtml(match)}">${match}</a>`;
  });
}

function renderInline(text, terms, linkedIds) {
  const placeholders = [];
  const protect = (html) => {
    const token = `\u0000${placeholders.length}\u0000`;
    placeholders.push(html);
    return token;
  };

  let working = String(text);
  working = working.replace(/`([^`]+)`/g, (_, code) => protect(`<code>${escapeHtml(code)}</code>`));
  working = working.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+|mailto:[^\s)]+)\)/g, (_, label, url) =>
    protect(`<a href="${escapeHtml(url)}" target="_blank" rel="noreferrer">${escapeHtml(label)}</a>`)
  );

  working = escapeHtml(working);
  working = autoLinkText(working, terms, linkedIds);
  working = working
    .replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>")
    .replace(/__([^_]+)__/g, "<strong>$1</strong>")
    .replace(/(^|[^*])\*([^*\n]+)\*/g, "$1<em>$2</em>")
    .replace(/(^|[^_])_([^_\n]+)_/g, "$1<em>$2</em>");

  return working.replace(/\u0000(\d+)\u0000/g, (_, index) => placeholders[Number(index)] || "");
}

function splitTableRow(line) {
  return line.trim().replace(/^\||\|$/g, "").split("|").map((cell) => cell.trim());
}

function isTableDivider(line) {
  return /^\s*\|?\s*:?-{3,}:?\s*(\|\s*:?-{3,}:?\s*)+\|?\s*$/.test(line);
}

function renderMarkdown(note, notes) {
  const terms = buildTermIndex(notes, note);
  const linkedIds = new Set();
  const lines = String(note.body || "").replace(/\r\n?/g, "\n").split("\n");
  const html = [];
  let i = 0;

  while (i < lines.length) {
    const line = lines[i];

    if (!line.trim()) { i += 1; continue; }

    if (/^```/.test(line)) {
      const code = [];
      i += 1;
      while (i < lines.length && !/^```/.test(lines[i])) code.push(lines[i++]);
      i += 1;
      html.push(`<pre><code>${escapeHtml(code.join("\n"))}</code></pre>`);
      continue;
    }

    const heading = line.match(/^(#{1,6})\s+(.+)$/);
    if (heading) {
      const level = heading[1].length;
      html.push(`<h${level}>${renderInline(heading[2], terms, linkedIds)}</h${level}>`);
      i += 1;
      continue;
    }

    if (/^\s*([-*_])(?:\s*\1){2,}\s*$/.test(line)) {
      html.push("<hr>");
      i += 1;
      continue;
    }

    if (line.includes("|") && i + 1 < lines.length && isTableDivider(lines[i + 1])) {
      const headers = splitTableRow(line);
      i += 2;
      const rows = [];
      while (i < lines.length && lines[i].includes("|") && lines[i].trim()) {
        rows.push(splitTableRow(lines[i++]));
      }
      html.push(`<table><thead><tr>${headers.map((cell) => `<th>${renderInline(cell, terms, linkedIds)}</th>`).join("")}</tr></thead><tbody>${rows.map((row) => `<tr>${headers.map((_, index) => `<td>${renderInline(row[index] || "", terms, linkedIds)}</td>`).join("")}</tr>`).join("")}</tbody></table>`);
      continue;
    }

    if (/^\s*>\s?/.test(line)) {
      const quote = [];
      while (i < lines.length && /^\s*>\s?/.test(lines[i])) quote.push(lines[i++].replace(/^\s*>\s?/, ""));
      html.push(`<blockquote>${quote.map((part) => `<p>${renderInline(part, terms, linkedIds)}</p>`).join("")}</blockquote>`);
      continue;
    }

    if (/^\s*[-*+]\s+/.test(line)) {
      const items = [];
      while (i < lines.length && /^\s*[-*+]\s+/.test(lines[i])) items.push(lines[i++].replace(/^\s*[-*+]\s+/, ""));
      html.push(`<ul>${items.map((item) => `<li>${renderInline(item, terms, linkedIds)}</li>`).join("")}</ul>`);
      continue;
    }

    if (/^\s*\d+[.)]\s+/.test(line)) {
      const items = [];
      while (i < lines.length && /^\s*\d+[.)]\s+/.test(lines[i])) items.push(lines[i++].replace(/^\s*\d+[.)]\s+/, ""));
      html.push(`<ol>${items.map((item) => `<li>${renderInline(item, terms, linkedIds)}</li>`).join("")}</ol>`);
      continue;
    }

    const paragraph = [line.trim()];
    i += 1;
    while (
      i < lines.length &&
      lines[i].trim() &&
      !/^(#{1,6})\s+/.test(lines[i]) &&
      !/^```/.test(lines[i]) &&
      !/^\s*>\s?/.test(lines[i]) &&
      !/^\s*[-*+]\s+/.test(lines[i]) &&
      !/^\s*\d+[.)]\s+/.test(lines[i])
    ) {
      paragraph.push(lines[i++].trim());
    }
    html.push(`<p>${renderInline(paragraph.join(" "), terms, linkedIds)}</p>`);
  }

  return html.join("\n");
}

function getBacklinks(note, notes) {
  return notes.filter((candidate) =>
    candidate.id !== note.id && findAutoLinks(candidate, notes).some((target) => target.id === note.id)
  );
}

function buildExplainPrompt(concept, targetNote, contextNotes) {
  const context = contextNotes
    .map((note) => `## ${note.title}\n${note.body}`)
    .join("\n\n---\n\n");
  return `Explain "${concept}" for a student, using only the notes below. Quote the exact line you used. If the notes don't cover it, say so clearly instead of guessing.\n\nTarget note: ${targetNote.title}\n\n${context}`;
}

function loadJson(key, fallback) {
  try {
    const raw = localStorage.getItem(key);
    return raw ? JSON.parse(raw) : fallback;
  } catch {
    return fallback;
  }
}

function saveJson(key, value) {
  localStorage.setItem(key, JSON.stringify(value));
}

function slugify(title, notes) {
  const base = normalise(title).replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "") || "note";
  let id = base;
  let suffix = 2;
  while (notes.some((note) => note.id === id)) id = `${base}-${suffix++}`;
  return id;
}

function initApp() {
  let notes = loadJson(NOTES_KEY, null);
  if (!Array.isArray(notes) || notes.length === 0) {
    notes = structuredClone(SEED_NOTES);
    saveJson(NOTES_KEY, notes);
  }
  let currentId = notes[0]?.id;
  let explainedId = null;

  const $ = (id) => document.getElementById(id);
  const listEl = $("note-list");
  const searchEl = $("search");
  const editorEl = $("editor");
  const explainPanel = $("explain-panel");

  const engine = new LocalLlamaEngine((state) => {
    const status = $("model-status");
    if (!status) return;
    status.textContent =
      state.kind === "loading" ? `Loading ${state.model} into llama.cpp/WASM…` :
      state.kind === "ready" ? `Ready: ${state.model} · context ${state.contextSize} · local, no server` :
      state.kind === "generating" ? `Generating locally with ${state.model}…` :
      state.kind === "error" ? `Model error: ${state.message}` :
      "No model loaded. Pick a small GGUF model; inference runs in this browser tab, with no server.";
  });

  $("load-model").addEventListener("click", async () => {
    try {
      await engine.load($("model-file").files[0], $("context-size").value);
    } catch (error) {
      $("model-status").textContent = `Model error: ${error.message || error}`;
    }
  });
  $("unload-model").addEventListener("click", () => engine.unload());

  function currentNote() {
    return notes.find((note) => note.id === currentId) || notes[0];
  }

  function renderChips(element, linkedNotes, emptyText) {
    element.innerHTML = linkedNotes.length
      ? linkedNotes.map((note) => `<button type="button" class="chip" data-open-note="${escapeHtml(note.id)}">${escapeHtml(note.title)}</button>`).join("")
      : `<span class="muted">${escapeHtml(emptyText)}</span>`;
  }

  function render() {
    const query = normalise(searchEl.value);
    const visible = notes.filter((note) =>
      !query || normalise(`${note.title} ${(note.aliases || []).join(" ")} ${note.body}`).includes(query)
    );
    listEl.innerHTML = visible.length
      ? visible.map((note) => `
          <button type="button" class="note-link ${note.id === currentId ? "active" : ""}" data-open-note="${escapeHtml(note.id)}">
            ${escapeHtml(note.title)}
            <small>${escapeHtml((note.aliases || []).join(", ") || "No aliases")}</small>
          </button>`).join("")
      : `<p class="muted">No notes match.</p>`;

    const note = currentNote();
    if (!note) return;
    currentId = note.id;
    $("note-title").textContent = note.title;
    $("note-aliases").textContent = (note.aliases || []).length ? `Aliases: ${note.aliases.join(", ")}` : "";
    $("note-body").innerHTML = renderMarkdown(note, notes);
    renderChips($("links-out"), findAutoLinks(note, notes), "No outgoing auto-links yet.");
    renderChips($("backlinks"), getBacklinks(note, notes), "No backlinks yet.");
  }

  function openNote(id) {
    if (!notes.some((note) => note.id === id)) return;
    currentId = id;
    editorEl.classList.add("hidden");
    render();
    window.scrollTo({ top: 0, behavior: "smooth" });
  }

  async function explain(concept, targetId) {
    const target = notes.find((note) => note.id === targetId);
    if (!target) return;
    explainedId = target.id;

    const linked = findAutoLinks(target, notes);
    const backlinks = getBacklinks(target, notes);
    const contextById = new Map([[target.id, target]]);
    for (const note of [...linked, ...backlinks]) contextById.set(note.id, note);
    const prompt = buildExplainPrompt(concept, target, [...contextById.values()]);

    explainPanel.classList.remove("hidden");
    $("explain-title").textContent = `Explain: ${concept}`;
    $("explain-body").innerHTML = `<p>Generating locally in this browser tab…</p>`;
    explainPanel.scrollIntoView({ behavior: "smooth", block: "nearest" });

    try {
      const answer = await engine.generate([
        { role: "system", content: "You explain concepts only from the user's notes and quote the exact supporting line." },
        { role: "user", content: prompt }
      ], {
        maxTokens: 512,
        temperature: 0.2,
        onToken: (_delta, partial) => {
          const partialNote = { id: "__explain__", title: "__explain__", aliases: [], body: partial };
          $("explain-body").innerHTML = renderMarkdown(partialNote, notes);
        }
      });
      if (!answer) throw new Error("The local model returned no explanation text.");
      const answerNote = { id: "__explain__", title: "__explain__", aliases: [], body: answer };
      $("explain-body").innerHTML = renderMarkdown(answerNote, notes);
    } catch (error) {
      $("explain-body").innerHTML = `
        <p><strong>Local explanation unavailable.</strong></p>
        <p>${escapeHtml(error.message || String(error))}</p>
        <p>Load a small GGUF model under Local AI. The grounded prompt is:</p>
        <pre><code>${escapeHtml(prompt)}</code></pre>`;
    }
  }

  document.addEventListener("click", (event) => {
    const autoLink = event.target.closest(".auto-link");
    if (autoLink) {
      event.preventDefault();
      explain(autoLink.dataset.concept || autoLink.textContent, autoLink.dataset.noteId);
      return;
    }
    const opener = event.target.closest("[data-open-note]");
    if (opener) openNote(opener.dataset.openNote);
  });

  searchEl.addEventListener("input", render);

  $("new-note").addEventListener("click", () => {
    const note = {
      id: slugify("Untitled note", notes),
      title: "Untitled note",
      aliases: [],
      body: "# Untitled note\n\nWrite here. Mention GDP or value added and it will auto-link."
    };
    notes.unshift(note);
    currentId = note.id;
    persistNotes();
    render();
    $("edit-note").click();
  });

  $("edit-note").addEventListener("click", () => {
    const note = currentNote();
    if (!note) return;
    $("edit-title").value = note.title;
    $("edit-aliases").value = (note.aliases || []).join(", ");
    $("edit-body").value = note.body;
    editorEl.classList.remove("hidden");
    editorEl.scrollIntoView({ behavior: "smooth", block: "nearest" });
  });

  $("cancel-edit").addEventListener("click", () => editorEl.classList.add("hidden"));

  editorEl.addEventListener("submit", (event) => {
    event.preventDefault();
    const note = currentNote();
    if (!note) return;
    note.title = $("edit-title").value.trim() || note.title;
    note.aliases = $("edit-aliases").value.split(",").map((alias) => alias.trim()).filter(Boolean);
    note.body = $("edit-body").value;
    persistNotes();
    editorEl.classList.add("hidden");
    render();
  });

  $("delete-note").addEventListener("click", () => {
    const note = currentNote();
    if (!note || !confirm(`Delete "${note.title}"?`)) return;
    notes = notes.filter((candidate) => candidate.id !== note.id);
    if (notes.length === 0) notes = structuredClone(SEED_NOTES);
    currentId = notes[0].id;
    persistNotes();
    render();
  });

  $("close-explain").addEventListener("click", () => explainPanel.classList.add("hidden"));
  $("open-explained").addEventListener("click", () => {
    if (explainedId) openNote(explainedId);
  });

  render();
}

if (typeof document !== "undefined") {
  document.addEventListener("DOMContentLoaded", initApp);
}

if (typeof module !== "undefined" && module.exports) {
  module.exports = {
    SEED_NOTES,
    buildExplainPrompt,
    findAutoLinks,
    getBacklinks,
    renderMarkdown,
    LocalLlamaEngine
  };
}
