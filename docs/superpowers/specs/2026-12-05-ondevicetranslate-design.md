# Offline Translate: KOReader plugin design

Date: 2026-12-05
Status: awaiting approval

## Intent

Readers who use KOReader on e-ink devices often read in a language they don't fully know. KOReader's built-in translation calls Google Translate over the internet. Wi-Fi on these devices is often off, slow to connect, or unavailable, and some readers don't want their text sent to Google at all.

This plugin translates selected text **entirely on the device**. It uses Mozilla's Firefox Translations (Bergamot) neural models and a small C++ engine (slimt). It will be **published** as a standalone plugin on GitHub and announced on MobileRead. It is not a KOReader PR.

Feasibility is already proven on a Kindle Paperwhite 5 (2× Cortex-A53 in 32-bit mode, 474 MB RAM, about 166 MB free with KOReader open). These numbers were measured with a static armhf build of the engine:

| Model | Model load | Per sentence | Peak RAM |
|---|---|---|---|
| en-uk tiny (17 MB) | ~1.9 s warm, 3.0 s cold | ~0.28 s | 86–98 MB |
| en-uk base-memory (31.6 MB) | ~4.2 s | ~0.82 s | 118–133 MB |

## Goals

1. Add a **"Translate offline"** button to the highlight menu. Add it to the dictionary popup too when the running KOReader supports it.
2. Show the result in the plugin's **own popup**.
3. Let users **download models on the device** from a menu. The list is built from Mozilla's live model registry, and each language pair shows its size.
4. Support **installing models without Wi-Fi**: copy files from a PC.
5. Make the second and later translations fast: **under ~1 s for a sentence** with a tiny model on a PW5-class device.
6. Ship **prebuilt engine binaries**, so users only unzip the plugin.

## Non-goals (v1)

- Changing or replacing KOReader's Google translation. The user chose approach B; see Approaches.
- Offline translation for booktranslate.koplugin, "translate current page", or any built-in entry point other than the two buttons in Goal 1.
- Android. The engine would need an NDK build and Android's executable-location rules. It's a later version.
- Running the engine on a macOS host. Developers use the Linux Docker emulator.
- Training models, or offering models that aren't in Mozilla's registry.
- Non-tiny models (base, base-memory). Pairs without a tiny model aren't offered in v1.
- Choosing translation quality settings (beam size and so on). The engine's defaults are used.

## Anti-goals (a failure even if it "works")

- **KOReader becomes unstable.** This includes a freeze while translating, KOReader being killed for lack of memory, and a stuck helper process that drains the battery.
- **Text silently goes online.** The offline button must never fall back to Google on its own. Going online is only ever an explicit button in the popup.
- **Google translation breaks**, or the plugin breaks KOReader when its hooks are missing. The plugin must degrade by hiding its buttons, never by crashing.
- **Downloads that can corrupt a model**, for example a half-written file that is later treated as a valid model.

## Constraints

- **Memory:** the device can have as little as ~166 MB free with KOReader open, so a tiny model's ~100 MB is significant.
- **Temp space:** `/tmp` on Kindle is the 64 MB `/var` tmpfs, often with only ~18 MB free. Never stage downloads or models there.
- **Storage:** user storage is FAT32. Kindle uses `/mnt/us` and Kobo uses `/mnt/onboard`. Binaries run from there, since KOReader itself does. FAT has no execute bit, so on other filesystems the plugin must `chmod +x` its binary on first run.
- **Cancel during a request:** KOReader's Lua UI runs on a single thread. While a translation runs, the UI must stay responsive and cancellable.
- **Old devices:** the plugin targets KOReader v2024.x and newer. `ReaderHighlight:addToHighlightDialog` exists there. `ReaderDictionary:addToDictButtons` is newer (KOReader PR #15184), so the plugin checks for it before calling it.
- **Licences:** the slimt engine is GPL-2.0 (no "or later"). KOReader is AGPL-3.0. Model weights are distributed by Mozilla; no separate licence statement was found, and the README should say so honestly.
- **Upstream engine bugs:** upstream slimt (jerinphilip) gives wrong output with Mozilla's models and doesn't stop at end-of-sentence. The working base is **github.com/DavidVentura/slimt** (main @ `fdc0f98`), the fork behind the Offline Translator Android app.

## Approaches considered

| | Approach | Trade-off | Chosen? |
|---|---|---|---|
| A | Add "Offline" as an engine behind KOReader's existing Translator, so all built-in translation uses it | Widest reach, but replaces an internal KOReader function that future versions can break | No |
| **B** | **A separate "Translate offline" button with its own popup** | **Most robust across KOReader versions and leaves Google untouched. Other entry points stay online-only.** | **Yes (user's choice)** |
| C | Like A, but start the engine fresh for every translation | Simplest, but every translation waits ~2 s for the model to load | No |

Approach B was chosen by the user. The persistent background engine described under A is kept, because it's independent of where the button lives and it's what makes Goal 5 possible.

## Design

### 1. Engine: `slimt-server`, patched fork of DavidVentura/slimt

Patches on top of `fdc0f98`, published as a public fork for GPL compliance:

1. **armv7 build fixes.** Shims for the AArch64-only NEON intrinsics `vdivq_f32` and `vaddvq_f32`. Done and verified on the PW5.
2. **Server mode.** A new `--server` flag. In this mode the program loads the model(s) once and then loops:
   - It reads one request per line from stdin. Text is UTF-8, with `\` escaped as `\\` and newlines as `\n`.
   - It writes one response line to stdout, escaped the same way, and flushes.
   - Responses start with a status prefix: `OK <text>` or `ERR <message>`.
   - It exits cleanly on EOF.
   - On start-up it prints `READY` once the model is loaded, or `ERR <message>` if loading failed.
3. **Read the model's own config.** The engine reads `enc-depth` and `dec-depth` from the `special:model.yml` entry inside the model file, so base-memory models (4 decoder layers) work without flags. Explicit command-line flags still override it.
4. **Pivot.** The existing `--follow-*` options chain two models through English, for example ru→en→uk. Server mode must support this.

Builds are made by a Docker script in the plugin repo (`tools/build-engine.sh`). They are statically linked with clang + lld, so they don't depend on the device's glibc. Each binary is stripped.

| Directory | Target | Covers |
|---|---|---|
| `bin/arm/` | armv7-a, NEON, hard-float, static | Kindle (all ABIs, since it's static), Kobo, PocketBook, reMarkable 1/2 |
| `bin/arm64/` | aarch64, static | 64-bit Linux e-readers |
| `bin/x64/` | x86_64, static | Desktop Linux and the Docker emulator |

At runtime the plugin picks the binary by LuaJIT's `jit.arch` ("arm", "arm64", "x64"). Because the binaries are static, the device's userland doesn't matter.

### 2. Plugin layout: `ondevicetranslate.koplugin/`

| File | Responsibility |
|---|---|
| `_meta.lua` | Name and description |
| `main.lua` | Registers the buttons and menu, owns settings, and handles suspend, resume and close events |
| `catalog.lua` | Model registry: fetch, cache, a bundled snapshot, and choosing which model to offer for each pair |
| `download.lua` | HTTPS download, gzip inflate through zlib FFI, SHA-256 check, atomic install |
| `models.lua` | Scans installed models and checks they're complete |
| `engine.lua` | Starts and stops the `slimt-server` process, and handles the line protocol with timeouts and cancel |
| `popup.lua` | The result popup |
| `bin/<arch>/slimt-server` | Engine binaries |
| `catalog-snapshot.json` | Registry snapshot used when the device is offline |

### 3. Models and catalog

- **Source:** `https://storage.googleapis.com/moz-fx-translations-data--303e-prod-translations-data/db/models.json`. Each file's URL is `baseUrl + "/" + files.<kind>.path`. Files are gzipped. The model entry carries `uncompressedSize` and `uncompressedHash` (SHA-256).
- **Which model to offer per pair:** the `tiny` model, which covers 67 of 118 pairs. All 67 use the same three files (model, vocab, shortlist). **Tiny only (user's decision, 2026-12-05).** Pairs without a tiny model (en↔de/fr/es/it/ja/zh…) are not listed in v1. They're a candidate for a later version, which would need the separate source/target vocab layout and a test run across the other architectures.
- **Freshness:** the catalog is cached in the plugin's data directory. "Refresh list" re-fetches it. Without network, the cached copy is used, or failing that the bundled snapshot.
- **Release status:** the registry uses `Release`, `Release Desktop`, `Release Android`, `Nightly` and none. Any value starting with "Release" counts as released. Anything else (en→uk tiny, for example) is shown with a small "(preview)" mark, not hidden. *(My call.)*

### 4. On-device download

- It runs in a KOReader subprocess with a dismissable progress message, so the UI stays responsive and the user can cancel.
- It downloads each of the three files (model, vocab, shortlist) to `<models>/<pair>.partial/` on user storage.
- It inflates gzip with zlib's `inflateInit2` (windowBits 31). The plugin declares this through FFI itself; KOReader already ships libz.
- It checks the model's SHA-256 against `uncompressedHash`, using KOReader's `ffi/sha2`. Only the model file has a hash in the registry. For the vocab and shortlist files, a successful gzip inflate (whose built-in CRC check passed) plus a non-zero size is the integrity check.
- Only when all files are present and verified does it rename `.partial` to `<models>/<pair>/` and write `<pair>/manifest.json`. The manifest records the registry entry, the version and the date.
- If the download fails or is cancelled, it deletes `.partial`. It never leaves a half-installed directory that looks valid.
- Before downloading, it checks free space on user storage (about 2.5× the compressed size) and refuses with a clear message if there isn't enough.
- **Default location:** `<KOReader data dir>/ondevicetranslate/models/`.

### 5. Installing from a PC (no Wi-Fi)

- `models.lua` treats any `<models>/<src>-<tgt>/` directory containing `model.*.bin`, `vocab*.spm` and `lex*.bin` as installed. A manifest is optional, so manually copied models just work.
- A menu entry, "Install from a computer…", shows the exact folder path to copy into and explains how to fetch a model.
- The repo ships `tools/fetch-model.py` (Python 3 standard library only). It downloads a pair's three files and decompresses them into a folder ready to copy over USB. The README documents it. Making this script was my call; the user asked for a PC path only if on-device download weren't possible.

### 6. Background engine process

- **Start:** lazily, on the first translation. It uses KOReader's FFI POSIX primitives (`pipe`, `fork`, `dup2`, `execl`, `poll`, `waitpid`, `kill`) with two pipes, one for stdin and one for stdout. stderr goes to a log file in the plugin data directory.
- **One process per language direction.** Changing the pair restarts it.
- **Waiting for a reply:** the plugin polls the stdout pipe without blocking, from `UIManager:scheduleIn` ticks, so the UI stays live and the popup's "Translating…" message has a working Cancel. Cancel kills the process; the next translation restarts it.
- **Timeouts:** start-up must reach `READY` within 30 s. Each request must answer within 20 s plus 2 s per 100 characters. On timeout, kill the process and show an error.
- **Shutdown:** on `Suspend`, on `CloseDocument`, on exit, and after 5 minutes idle. Freeing the RAM matters more than keeping the model warm. SIGTERM, then SIGKILL after 1 s, then `waitpid`.
- **Memory guard:** before starting, read `MemAvailable` from `/proc/meminfo`. If it's below the estimated need, warn the user and let them continue or cancel. The estimate starts at (sum of model file sizes × 4 + 40 MB): about 108 MB for one tiny model, against 98 MB measured. Pivot memory (two models in one process) **must be measured on the PW5** during the build, and the formula adjusted to match. If a pivot doesn't fit in ~166 MB, the popup should say so instead of offering it. *(My call; reviewer flagged.)*
- **Crash handling:** if the process dies unexpectedly, show the last lines of its log in the error message and restart on the next request.

### 7. Choosing the language pair

- **Source language:** the book's language from its metadata (KOReader's `Translator:getDocumentLanguage()`), else the plugin's own setting.
- **Target language:** the plugin's own setting. Its default is KOReader's translator target language (`Translator:getTargetLanguage()`).
- **Which model(s) to run:**
  1. A direct `src-tgt` model, if installed.
  2. Otherwise, a pivot through English, if both `src-en` and `en-tgt` are installed.
  3. Otherwise, the popup says which model(s) are missing and offers "Download…", which takes the user straight to that pair.
- No automatic language detection in v1. Without book metadata, the plugin's setting is used.

### 8. Buttons

- Highlight menu: `addToHighlightDialog("13_translate_offline", …)`, labelled "Translate offline". Pressing it translates `this.selected_text.text` and closes the highlight menu, the same way the built-in Translate button does.
- Dictionary popup: if `ReaderDictionary.addToDictButtons` exists, add `{ id = "translate_offline", … }` to translate the looked-up word or phrase. Otherwise, skip it quietly.
- No gesture/Dispatcher action in v1. KOReader has no lasting text selection when a gesture fires, so such an action has no clear input. *(My call; reviewer flagged.)*

### 9. The popup

This is a KOReader `TextViewer`-style window:

```
┌──────────────────────────────────────┐
│ Offline translation  en → uk     [×] │
├──────────────────────────────────────┤
│ The doctor's assistant hesitated…    │  ← source, small and grey
│                                      │
│ Помічник лікаря завагався, а потім   │  ← translation, normal size
│ передав їй лист…                     │
├──────────────────────────────────────┤
│ [Copy]   [Languages…]   [Google ↗]   │
└──────────────────────────────────────┘
```

- **Copy** puts the translation on the clipboard.
- **Languages…** changes the source and target for this book and retranslates.
- **Google ↗** calls KOReader's built-in online `Translator:showTranslation`. This is the only way text goes online, and only on an explicit tap.

### 10. Menu

Main menu → Tools → **Offline translation**:

- Translate to: `<language>`
- Source language: Book language (default) / `<language>`
- Download models… (pairs grouped by source language, showing size and installed state)
- Installed models (delete, size)
- Install from a computer…
- Refresh model list
- About (engine version, licence, source link)

### 11. Settings

`G_reader_settings` key `ondevicetranslate`:

```
{ target_lang, source_lang_override, models_dir, catalog_fetched_at }
```

Per-book language overrides are stored in the book's settings (`doc_settings`).

## Testing

- **Unit tests (busted, KOReader `spec/` style):**
  - Catalog: choosing tiny, falling back to the smallest model, the preview mark.
  - Model scanning: complete, incomplete and `.partial` directories.
  - Line-protocol escaping, round-tripped.
  - Picking a pair, including the pivot case.
  - gzip inflate and the SHA-256 check, against a small fixture.
- **Engine:** a smoke test in Docker that runs `slimt-server` for each architecture. The armv7 one runs under qemu. It translates fixed sentences and checks for `OK` responses with non-empty Ukrainian (Cyrillic) output, plus the `READY` and `ERR` paths.
- **Device (Kindle PW5 over SSH):**
  - Install the plugin zip.
  - Download en-uk tiny on the device.
  - Translate from a highlight. Check the first-request and later-request times against the numbers above.
  - Check that suspend kills the process: no `slimt-server` running after the device wakes.
  - Check `crash.log` stays clean.
- **Emulator:** the existing koreader-novnc Docker setup, with the x64 binary.

## Release and packaging

- **Repo:** a public `ondevicetranslate.koplugin` repo on the user's personal GitHub (asxelot), with the patched slimt fork alongside it. Nothing is created or pushed until the user says so.
- **Release:** a GitHub Release zip containing `ondevicetranslate.koplugin/` with all three binaries (about 3 MB each) and no models.
- **README:** install steps, how to download a model on the device or from a PC, supported devices, the known quality limits of tiny models, and the licence position.
- **Licences:** the plugin's Lua code is AGPL-3.0. The binaries are GPL-2.0, with the exact source commit linked from About and the README.

## Calls I made (for the user to check)

- Repo name and personal account; plugin under AGPL-3.0.
- Platforms: arm, arm64 and x64 Linux; no Android in v1.
- The armv7 engine fix is saved in `engine/patches/0001-armv7-neon-compat.patch`, with the cross-build `engine/armhf.cmake` and `engine/Dockerfile`.
- A background engine process that is killed on suspend and after 5 minutes idle.
- A PC helper script, even though on-device download works.
- Pivot through English for non-English pairs (memory to be measured on the device).
- No gesture action in v1.
- Release-status rule ("Release*" = released, otherwise "(preview)").
- The Google button in the popup as the only online path.
- Menu placement under Tools.

## Left to the builder

- Exact UI wording and translations (use `_()` everywhere).
- Popup styling details, fonts and sizes.
- Exact poll interval, as long as the UI stays responsive.
- How `tools/build-engine.sh` is organized internally.
- Unit test structure and fixtures.
