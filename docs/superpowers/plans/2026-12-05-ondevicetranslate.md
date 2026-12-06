# Offline Translate Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A publishable KOReader plugin that translates selected text on the device with Mozilla's tiny Bergamot models, through a bundled slimt engine.

**Architecture:** Three layers.
1. **Engine:** a C++ engine (`slimt-server`, DavidVentura/slimt @ `fdc0f98` plus our patches), statically built for arm/arm64/x64. It answers one escaped request per line.
2. **Logic modules:** pure Lua modules (protocol, langpair, catalog, models, download) that are unit-tested in Docker with busted.
3. **UI and process management:** an engine process manager driven by an injectable scheduler, plus the UI glue (popup, main), tested in the emulator and on the Kindle PW5.

**Tech Stack:** C++20/CMake/clang+lld; Docker (debian:trixie); LuaJIT + FFI (KOReader `ffi/posix_h`, libz, `ffi/sha2`); busted.

**Spec:** `docs/superpowers/specs/2026-12-05-ondevicetranslate-design.md`

## Global Constraints

- **Repo root:** this repository. The plugin lives in `ondevicetranslate.koplugin/` under it.
- **Git:** never commit or push unless the user explicitly asks (user rule). The "checkpoint" steps below are only `git add`.
- **Models:** tiny only. Model registry `https://storage.googleapis.com/moz-fx-translations-data--303e-prod-translations-data/db/models.json`; file URL = `baseUrl .. "/" .. path`; files are gzipped.
- **Released:** a model counts as released if its `releaseStatus` starts with `"Release"`. Otherwise it is shown with "(preview)".
- **Storage:** never write to `/tmp` on the device (Kindle `/var` tmpfs is 64 MB with ~18 MB free). Downloads stage in `<models>/<pair>.partial/`.
- **Models dir:** `DataStorage:getDataDir() .. "/ondevicetranslate/models"`. Settings key: `ondevicetranslate`.
- **Engine binary:** `bin/<jit.arch>/slimt-server`, with `jit.arch` ∈ {arm, arm64, x64}. `chmod +x` on first use.
- **Timeouts:** start-up must print `READY` within 30 s. A request must answer within `20 + 2 * ceil(#text / 100)` s. The engine stops after 300 s idle, and on Suspend, CloseDocument and Exit.
- **Memory estimate:** `sum(model file bytes) * 4 + 40 MiB` against `MemAvailable`. Task 10 adjusts the formula to the measured pivot number.
- **Online use:** text must never go online except through the popup's explicit Google button.
- **Platforms and versions:** no Android (hide the buttons and show "not supported" in the menu). Works on KOReader v2024.x and newer; `addToDictButtons` is optional.
- **Strings:** every user-visible string goes through `_()`.
- **Licences:** the Lua code is AGPL-3.0. The engine is GPL-2.0; its source is upstream @ `fdc0f98` plus `engine/patches/*`.

## Review Focus

1. **Awkward selected text:** newlines, backslashes, very long text (a whole page) or an empty selection. Expected: correct round-trip, a timeout that scales with length, and empty text never sent. Tests in Task 3 (escaping) and Task 7 (long-text timeout, empty).
2. **Engine missing, not executable, crashes at start or dies mid-request.** Expected: an error popup with the tail of the log, and the next request restarts the engine. Tests in Task 7.
3. **Download interrupted, cancelled, disk full or no network.** Expected: no `<pair>/` directory created, `.partial` removed, a clear message. Tests in Task 6.
4. **Book language missing or unusual** (`en-GB`, `pt_BR`, `ukr`, none, or source equal to target). Expected: normalized, falls back to the setting, and a clear "missing model" or "same language" message. Tests in Task 3.
5. **Suspend or closing the book while a translation is in flight.** Expected: the process is killed, `on_done` fires once with "cancelled", and no callback touches a closed widget. Tests in Task 7; verified on the device in Task 10.

---

## File Structure

```
ondevicetranslate.koplugin/              repo root
  LICENSE (AGPL-3.0)  README.md
  engine/Dockerfile                     trixie: clang lld cmake armhf-cross qemu-user luajit lua-busted
  engine/toolchains/{arm,arm64,x64}.cmake
  engine/patches/0001-armv7-neon-compat.patch   (exists)
  engine/patches/0002-server-mode.patch
  engine/build.sh                       build.sh <arch>  -> ondevicetranslate.koplugin/bin/<arch>/slimt-server
  engine/smoke.sh                       protocol smoke test per arch (qemu for foreign arches)
  ondevicetranslate.koplugin/
    _meta.lua  main.lua  popup.lua
    protocol.lua  langpair.lua  catalog.lua  models.lua  download.lua  engine.lua
    catalog-snapshot.json
    bin/{arm,arm64,x64}/slimt-server
  spec/helper.lua                       package.path setup + logger/gettext stubs
  spec/{protocol,langpair,catalog,models,download,engine}_spec.lua
  spec/fixtures/                        registry.json (trimmed), hello.txt.gz, fake-server.sh
  tools/test.sh                         runs busted in the Docker image
  tools/fetch-model.py                  PC download helper (stdlib only)
  tools/package.sh                      -> dist/ondevicetranslate.koplugin-<version>.zip
```

The tests use KOReader's real `base/ffi/posix_h.lua` and `base/ffi/sha2.lua` from a local KOReader checkout (`base/ffi`), mounted read-only at `/koreader/base/ffi`.

---

### Task 1: Engine `slimt-server` builds for 3 architectures

**Files:**
- Create: `engine/Dockerfile`, `engine/toolchains/{arm,arm64,x64}.cmake`, `engine/patches/0002-server-mode.patch`, `engine/build.sh`, `engine/smoke.sh`
- Reuse: `engine/patches/0001-armv7-neon-compat.patch`, `engine/armhf.cmake` (move it to `toolchains/arm.cmake`)

**Interfaces:**
- Produces: `ondevicetranslate.koplugin/bin/<arch>/slimt-server`, a static, stripped binary.
  - **CLI:** `slimt-server --server --root <dir> --model <file> --vocabulary <file> --shortlist <file> [--follow-root <dir> --follow-model … --follow-vocabulary … --follow-shortlist …] [--encoder-layers N] [--decoder-layers N]`
  - **Protocol, stdout:** first line `READY` or `ERR <msg>`. Then, per stdin line, one line `OK <escaped>` or `ERR <escaped>`.
  - **Escaping:** `\` → `\\`, LF → `\n`; CR is dropped. Exits 0 on stdin EOF.

- [ ] **Step 1:** Write `engine/smoke.sh <arch>`. It feeds three lines to the binary, using qemu-arm for arm and native execution for the others:
  1. `Hello world.`
  2. `First line.\nSecond line.` (literal backslash-n)
  3. `Back\\slash test.`

  It asserts that line 1 of the output is `READY`, followed by 3 lines that start with `OK ` and contain Cyrillic (`[А-Яа-яІіЇїЄєҐґ]`). It also checks the error path: a missing model path must print a first line starting with `ERR`.
- [ ] **Step 2:** Run `engine/smoke.sh arm`. Expected: FAIL (no binary yet).
- [ ] **Step 3:** Write `0002-server-mode.patch` against `app/main.cc`:
  - Add a `--server` flag.
  - In server mode: build `Model`(s) inside try/catch (printing `ERR <what>` and exiting 1 on failure); print `READY` and flush; loop `std::getline(std::cin)`; unescape; translate through the `Blocking` service, using `pivot()` when follow is set; escape; print `OK …` and flush; on exception print `ERR …`.
  - If `--encoder-layers` and `--decoder-layers` were not given, read `enc-depth: N` and `dec-depth: N` from the model file (simple byte search for those keys) and apply them.
- [ ] **Step 4:** Write `engine/build.sh <arch>`:
  - Clone `https://github.com/DavidVentura/slimt` @ `fdc0f98` recursively into `engine/.src/` (cached), then `git apply` the patches.
  - Configure with `-DCMAKE_BUILD_TYPE=Release -DUSE_NEON=ON (arm/arm64) -DBUILD_SHARED=OFF -DCMAKE_POLICY_VERSION_MINIMUM=3.5` and the toolchain file. The toolchain carries the flags: `-ffp-contract=off`; arm adds `-march=armv7-a -mfpu=neon -mfloat-abi=hard -mthumb`; all link with `-static -fuse-ld=lld`.
  - Build the `slimt_cli` target, `llvm-strip` it, and copy it to `bin/<arch>/slimt-server`.
  - Platforms: arm64 and arm build in a `--platform linux/arm64` container; x64 builds in a `--platform linux/amd64` container.
- [ ] **Step 5:** Run `engine/build.sh arm && engine/smoke.sh arm`, then the same for arm64 and x64. Expected: PASS for all three; `file` reports a statically linked binary.
- [ ] **Step 6:** Checkpoint: `git add engine ondevicetranslate.koplugin/bin`.

### Task 2: Lua test harness

**Files:**
- Create: `spec/helper.lua`, `tools/test.sh`, `.busted`

**Interfaces:**
- Produces: `tools/test.sh [spec-file…]`. It runs `busted --lua=luajit --helper=spec/helper.lua` inside the `engine/Dockerfile` image, with the repo mounted at `/w` and KOReader's `base/ffi` at `/koreader/base/ffi`.
- `spec/helper.lua` prepends `/w/ondevicetranslate.koplugin/?.lua;/koreader/base/?.lua` to `package.path`. It stubs `package.loaded.logger` (dbg/info/warn/err as no-ops), `package.loaded.gettext` (identity function) and `package.loaded.json` (a small pure-Lua JSON with `encode(t)` and `decode(s)`; vendor `dkjson` into `spec/`).

- [ ] **Step 1:** Write `spec/smoke_spec.lua`, asserting that `require("ffi/sha2").sha256("abc")` equals `"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"`.
- [ ] **Step 2:** Run `tools/test.sh spec/smoke_spec.lua`. Expected: PASS. Then delete `smoke_spec.lua`.
- [ ] **Step 3:** Checkpoint: `git add spec tools/test.sh .busted`.

### Task 3: `protocol.lua` and `langpair.lua`

**Files:**
- Create: `ondevicetranslate.koplugin/protocol.lua`, `ondevicetranslate.koplugin/langpair.lua`, `spec/protocol_spec.lua`, `spec/langpair_spec.lua`

**Interfaces:**
- `Protocol.escape(s) -> string`, `Protocol.unescape(s) -> string`
- `Protocol.parseLine(line) -> kind, payload`, where kind ∈ {"READY", "OK", "ERR", "?"} and payload is the unescaped text.
- `LangPair.normalize(code) -> string|nil`: lower-case, cut at `-` or `_`, map 3-letter aliases `eng→en ukr→uk rus→ru pol→pl ces→cs deu→de fra→fr spa→es`, and return nil for ""/nil.
- `LangPair.resolve(src, tgt, installed, available) -> result`. `installed` and `available` are sets keyed by `"xx-yy"`. The result is one of:
  - `{kind="same"}`
  - `{kind="direct", pairs={"src-tgt"}}`
  - `{kind="pivot", pairs={"src-en","en-tgt"}}`
  - `{kind="missing", missing={…}}`
  - `{kind="unavailable"}`

- [ ] **Step 1:** Write the tests:
  - **Round trip:** `unescape(escape(s)) == s` for `"a\nb"`, `"a\\nb"` (literal backslash-n), `"c:\\x\\"`, `"кирилиця"`, and 10 000 × `"x"`. The escaped form never contains LF. A CR is dropped.
  - **parseLine:** `"READY"` → READY; `"OK Привіт\\nсвіт"` → OK with `"Привіт\nсвіт"`; `"ERR boom"` → ERR with `"boom"`; `"garbage"` → `"?"`.
  - **normalize:** `"en-GB"`→`"en"`, `"pt_BR"`→`"pt"`, `"UKR"`→`"uk"`, `""`→nil, nil→nil.
  - **resolve:**
    - `("en","en")` → same.
    - `("en","uk")` with en-uk installed → direct.
    - `("ru","uk")` with ru-en and en-uk installed and no ru-uk → pivot `{"ru-en","en-uk"}`.
    - `("ru","uk")` with only en-uk installed and ru-en available → missing `{"ru-en"}`.
    - `("en","uk")` with nothing installed and en-uk available → missing `{"en-uk"}`.
    - `("en","de")` with nothing available → unavailable.
- [ ] **Step 2:** Run `tools/test.sh spec/protocol_spec.lua spec/langpair_spec.lua`. Expected: FAIL (modules missing).
- [ ] **Step 3:** Implement both modules. resolve prefers a direct model over a pivot; when building `missing`, prefer listing the direct pair if it's available.
- [ ] **Step 4:** Run the tests. Expected: PASS.
- [ ] **Step 5:** Checkpoint: `git add`.

### Task 4: `catalog.lua` and snapshot

**Files:**
- Create: `ondevicetranslate.koplugin/catalog.lua`, `ondevicetranslate.koplugin/catalog-snapshot.json` (today's `models.json`, unchanged), `spec/catalog_spec.lua`, `spec/fixtures/registry.json`
- The fixture is trimmed from the real registry: en-uk (tiny with null status plus base-memory Release), uk-en (tiny Release), en-de (base only), and one tiny with `"Release Desktop"`.

**Interfaces:**
- `Catalog.URL` (the registry URL above)
- `Catalog.parse(registry) -> catalog`, where `catalog = {generated=string, pairs={["en-uk"]=entry,…}}` and

  ```
  entry = {pair, src, tgt, preview=bool, size=<model uncompressedSize>,
           files = {model={url, sha256, size}, vocab={url}, shortlist={url}}}
  ```

  Tiny only.
- `Catalog.load(cache_path, snapshot_path) -> catalog, source`, where source ∈ {"cache", "snapshot"}. Reads the cache first; falls back to the snapshot on a missing or corrupt cache.
- `Catalog.store(cache_path, raw_json) -> true|nil, err`. Validates by parsing first.
- `Catalog.available(catalog) -> set`
- `Catalog.groupBySource(catalog) -> { {src=, entries={…sorted by tgt}}, … }`, sorted by src.

- [ ] **Step 1:** Write the tests:
  - en-uk entry: `preview==true`, `size==17141051`, and `files.model.url == baseUrl.."/models/en-uk/spring-2024_J4QWVDPJQdOGbUB0xfzj1Q/exported/model.enuk.intgemm.alphas.bin.gz"`. The base-memory entry is ignored.
  - uk-en: `preview==false`. The "Release Desktop" entry: `preview==false`.
  - en-de is absent.
  - load: with a missing cache → source "snapshot"; with a corrupt cache ("{") → "snapshot"; with a valid cache → "cache".
  - store: rejects `"not json"` and leaves an existing cache untouched.
- [ ] **Step 2:** Run the tests. Expected: FAIL.
- [ ] **Step 3:** Implement. Use `require("json")` for decoding. In KOReader that's rapidjson's `json`; the test helper stubs it.
- [ ] **Step 4:** Run the tests. Expected: PASS. Also run a test that parses the real `catalog-snapshot.json` and expects exactly 67 pairs.
- [ ] **Step 5:** Checkpoint: `git add`.

### Task 5: `models.lua`

**Files:**
- Create: `ondevicetranslate.koplugin/models.lua`, `spec/models_spec.lua`

**Interfaces:**
- `Models.scan(dir) -> { ["en-uk"] = {pair, dir, model, vocab, shortlist, bytes} }`
  - A pair directory matches `^%l%l%l?%-%l%l%l?$` and contains `model*.bin`, `vocab*.spm` and `lex*.bin`. The paths are basenames.
  - It skips `*.partial` and incomplete directories.
- `Models.delete(dir, pair) -> true|nil, err`
- `Models.partialDir(dir, pair) -> string`

Use `lfs` (KOReader has `libs/libkoreader-lfs`; in tests, `require("lfs")` from the Debian `lua-filesystem` package). Wrap it as `local lfs = require("libs/libkoreader-lfs")`, falling back to `require("lfs")` via pcall.

- [ ] **Step 1:** Write the tests, using temp dirs from `os.tmpname`:
  - A complete en-uk directory → scanned with the right basenames and `bytes` = sum of the sizes.
  - `en-uk.partial` → skipped.
  - A directory missing its lex file → skipped.
  - A directory called `notes` → skipped.
  - A manual copy without `manifest.json` → included.
  - `delete` removes the directory and its files; a second delete returns nil plus an error.
- [ ] **Step 2:** Run the tests. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run the tests. Expected: PASS.
- [ ] **Step 5:** Checkpoint: `git add`.

### Task 6: `download.lua`

**Files:**
- Create: `ondevicetranslate.koplugin/download.lua`, `spec/download_spec.lua`, `spec/fixtures/hello.txt.gz` (gzip of `"hello offline\n"`)

**Interfaces:**
- `Download.gunzip(src_path, dst_path) -> true|nil, err`
  - Streaming, 64 KiB chunks. FFI declares `inflateInit2_`, `inflate`, `inflateEnd` and `z_stream` (guarded with pcall so it doesn't clash with KOReader's own cdefs), using `ffi.loadlib("z", 1)` in KOReader or `ffi.load("z")` elsewhere.
  - `windowBits = 31`. Fails on a truncated or corrupt stream (`Z_BUF_ERROR` or `Z_DATA_ERROR` before `Z_STREAM_END`).
- `Download.sha256File(path) -> hex`, using `ffi/sha2` on the whole file read as one string.
- `Download.install(entry, models_dir, opts) -> true|nil, err`. `opts` fields:
  - `fetch(url, dst_path) -> true|nil, err`; the default uses `socket.http` with `ltn12.sink.file` and `socketutil` timeouts.
  - `free_bytes(dir) -> number|nil`; the default is `ffiutil.df`.
  - `json_encode`.
  - `on_progress(step_text)`, optional.

  Steps:
  1. Refuse if `free_bytes < 2.5 * (sum of compressed sizes, estimated as entry.size * 1.6)` or when free space is unknown.
  2. Remove a stale `.partial`, then mkdir it.
  3. For each file, fetch `<name>.gz`, gunzip it to `<name>`, and delete the `.gz`.
  4. Check the model's sha256 against `entry.files.model.sha256`.
  5. Write `manifest.json` (entry plus `installed_at`).
  6. `os.rename(partial, final)`.

  On any failure, recursively remove `.partial` and return nil plus an error. If the final directory already exists, remove it first, only after verification succeeds.

- [ ] **Step 1:** Write the tests:
  - gunzip of the fixture gives `"hello offline\n"`; a truncated fixture (first 10 bytes) → nil plus an error.
  - sha256File of the fixture's output equals the known hash (compute it in the test with `sha2.sha256`).
  - install with a fake `fetch` that copies gzip fixtures and a matching sha → `<dir>/en-uk/` contains 3 files plus `manifest.json`, and there is no `.partial`.
  - A sha mismatch → nil, no `en-uk/`, no `.partial`.
  - fetch failing on the second file → same cleanup.
  - `free_bytes` returning 1000 → refuses before fetching (the fake fetch is never called).
- [ ] **Step 2:** Run the tests. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run the tests. Expected: PASS.
- [ ] **Step 5:** Checkpoint: `git add`.

### Task 7: `engine.lua`: process manager

**Files:**
- Create: `ondevicetranslate.koplugin/engine.lua`, `spec/engine_spec.lua`, `spec/fixtures/fake-server.sh`
- `fake-server.sh` behaviour by mode (`$1`):
  - `ok`: prints READY, then for each line echoes `OK <line reversed?>`; plain `OK <line>` is fine.
  - `slow`: sleeps before READY.
  - `die`: prints READY, then exits on the first line.
  - `err`: prints `ERR bad model`.
  - `hang`: prints READY, then never answers.

**Interfaces:**
- `Engine.new{binary, log_path, scheduler, poll_interval=0.05, startup_timeout=30, idle_timeout=300} -> engine`
  - `scheduler = {scheduleIn=function(sec, fn) end, unschedule=function(fn) end}`. In KOReader this is UIManager. In tests it's a loop-driven fake that runs due callbacks while sleeping with `ffi.C.poll(nil, 0, ms)`.
- `Engine.buildArgs(spec) -> {string…}`
  - `spec = {key=string, models={ {dir, model, vocab, shortlist}, [2]={…} }}`.
  - Gives `--server --root dir --model … --vocabulary … --shortlist …`, plus `--follow-*` for `models[2]`.
- `engine:translate(spec, text, on_done) -> handle`
  - `on_done(ok, result_or_err)` is called exactly once. `handle:cancel()` kills the process and calls `on_done(false, "cancelled")`.
  - Empty or whitespace-only text calls `on_done(false, "empty")` without spawning anything.
  - Restarts the process if `spec.key` differs from the running one.
  - Request timeout: `20 + 2 * math.ceil(#text / 100)`.
- `engine:stop()` sends SIGTERM, then SIGKILL after 1 s, then `waitpid`; a pending request gets `on_done(false, "cancelled")`.
- `engine:isRunning() -> bool`
- `Engine.logTail(path, n) -> string`

**Spawn details:**
- Use `ffi/posix_h` cdefs plus `pipe`/`fork`/`execv` (build argv as `const char*[]`).
- In the child: `dup2` the pipes onto 0 and 1, `open(log, O_WRONLY|O_CREAT|O_APPEND)` onto 2, close fds 3–1023, `execv`, and `_exit(127)` if exec fails.
- In the parent: set `O_NONBLOCK` on the read end, and read with `C.read` into a line buffer.
- Writes are blocking; requests are small.
- Reap with `waitpid(pid, WNOHANG)`; treat EOF or reaping as "died".

- [ ] **Step 1:** Write the tests, all against `fake-server.sh`:
  - `ok`: two sequential translations → `on_done(true, …)` in order; the process is reused (same pid).
  - Changing `spec.key` → a new pid.
  - `err` → `on_done(false, msg)`, where msg contains "bad model".
  - `die` → `on_done(false, msg)`, msg contains the log tail, and the next translate succeeds after restarting with `ok`.
  - `hang` with the request timeout overridden to 1 s → `on_done(false, "timeout")` and the process is killed.
  - `slow` with `startup_timeout=1` → `on_done(false, "timeout")`.
  - `cancel()` while `hang` → `on_done(false, "cancelled")` exactly once, and nothing running.
  - Empty text → `on_done(false, "empty")` with nothing spawned.
  - A missing binary → `on_done(false, …)` mentioning exit code 127 or "not found".
  - `stop()` while pending → cancelled exactly once.
  - Text with newlines and a 5 000-character text round-trip correctly.
  - Idle: `idle_timeout=1`, after a translation, the process is gone after about 1.5 s of scheduler time.
- [ ] **Step 2:** Run the tests. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run the tests. Expected: PASS.
- [ ] **Step 5:** Add an integration test, tagged `real`, that uses `bin/arm64/slimt-server` (native in the arm64 test container) with en-uk tiny from `/w/.models/en-uk` (downloaded by `tools/fetch-model.py` in Task 9; skipped if absent). It translates "Hello world." and expects Cyrillic output. Run `tools/test.sh -t real`. Expected: PASS.
- [ ] **Step 6:** Checkpoint: `git add`.

### Task 8: UI: `popup.lua`, `main.lua`, `_meta.lua`

**Files:**
- Create: `ondevicetranslate.koplugin/_meta.lua`, `ondevicetranslate.koplugin/popup.lua`, `ondevicetranslate.koplugin/main.lua`

**Interfaces:**
- Consumes all modules above.
- `Popup.progress(on_cancel) -> widget`: an InfoMessage-like box with a Cancel button.
- `Popup.result{source, translation, src, tgt, on_google, on_languages}`: a TextViewer with title `"Offline translation  src → tgt"`, text = translation, then a separator line, then the source; buttons Copy / Languages… / Google ↗.
- `Popup.error(msg)`
- `main.lua`: `OnDeviceTranslate = WidgetContainer:extend{name="ondevicetranslate", is_doc_only=true}`
  - `init`:
    - On Android, only register the menu (showing "not supported").
    - Otherwise, call `self.ui.highlight:addToHighlightDialog("13_translate_offline", fn)`. `fn` returns `{text=_("Translate offline"), callback=function() self:translate(this.selected_text.text); this:onClose() end}`.
    - If `self.ui.dictionary and self.ui.dictionary.addToDictButtons`, add `{id="translate_offline", text=_("Translate offline"), menu_text=_("Translate offline"), callback=function(popup) self:translate(popup.word) end}`.
    - Call `self.ui.menu:registerToMainMenu(self)`.
  - `OnDeviceTranslate:translate(text)`:
    1. Resolve languages. Source = per-book override (`doc_settings` key `ondevicetranslate_src`), else `LangPair.normalize(ui.doc_props.language)`, else `settings.source_lang`. Target = per-book override, else `settings.target_lang`, else `normalize(Translator:getTargetLanguage())`.
    2. `LangPair.resolve` against `Models.scan` and `Catalog.available`.
    3. Messages:
       - same: `_("Source and target language are the same.")`
       - missing: `_("Missing model(s): %1")`, with a Download button that runs the download flow for those pairs.
       - unavailable: `_("No offline model for %1 → %2.")`
    4. Memory guard (see Global Constraints): a ConfirmBox, Continue / Cancel.
    5. `Popup.progress` → `engine:translate` → `Popup.result` or `Popup.error`.
  - **Download flow:** `Trapper:wrap` + `Trapper:dismissableRunInSubprocess(function() return Download.install(entry, dir) end, _("Downloading %1…"))`. Calls `NetworkMgr:runWhenOnline` first. Afterwards it re-scans the models.
  - **Menu:** `menu_items.offline_translation`, with `sorting_hint="tools"` and items in the order spec §10 gives.
    - "Download models…" opens a submenu per source language (`Catalog.groupBySource`). Each entry reads `"en → uk · 17 MB · (preview) · ✓ installed"`. Tapping downloads it, or offers to delete it if installed.
    - "Refresh model list" fetches `Catalog.URL` with `socket.http` inside a dismissable subprocess, then `Catalog.store`.
    - "Install from a computer…" shows `_("Copy a model folder (for example en-uk) containing model.*.bin, vocab.*.spm and lex.*.bin into:\n%1\nUse tools/fetch-model.py from the plugin's GitHub page to download one.")`.
  - **Events:** `onSuspend`, `onCloseDocument`, `onExit` and `onCloseWidget` → `self.engine:stop()`.
  - **Binary:** `self.plugin_dir .. "/bin/" .. jit.arch .. "/slimt-server"`; run `os.execute("chmod +x " .. quoted)` once per session.

- [ ] **Step 1:** Implement the three files.
- [ ] **Step 2:** Run `luajit -bl` (bytecode compile) on every `.lua` in the plugin, inside Docker. Expected: no syntax errors. Run `tools/test.sh`. Expected: all specs still pass.
- [ ] **Step 3:** Checkpoint: `git add`.

### Task 9: Packaging, PC helper, docs

**Files:**
- Create: `tools/fetch-model.py`, `tools/package.sh`, `README.md`, `LICENSE` (AGPL-3.0 text), `ondevicetranslate.koplugin/LICENSE-engine` (GPL-2.0 text plus source pointer)

**Interfaces:**
- `fetch-model.py <src-tgt> [--out DIR]`
  - Downloads the registry (or `--registry FILE`), picks the tiny entry, and writes `<out>/<src-tgt>/{model,vocab,lex}` decompressed. It verifies the model's sha256.
  - `--list` prints the pairs, sizes and preview marks.
  - Exits 1 for a pair with no tiny model.
- `package.sh <version>` → `dist/ondevicetranslate.koplugin-<version>.zip`, containing `ondevicetranslate.koplugin/` with all 3 binaries; specs and the engine sources are excluded.
- README: what it is, install steps, how to download on the device and from a PC, supported devices, measured speed and RAM (the PW5 numbers), limitations (tiny-model quality, no Android, preview pairs), licences and engine source.

- [ ] **Step 1:** Run `python3 tools/fetch-model.py --list | grep -c .`. Expected: 67. Run `python3 tools/fetch-model.py en-uk --out .models`. Expected: 3 files, sha OK.
- [ ] **Step 2:** Run `tools/package.sh 0.1.0`, then `unzip -l`. Expected: `bin/arm/slimt-server`, `bin/arm64/slimt-server`, `bin/x64/slimt-server`, the `.lua` files and the snapshot; no `spec/`.
- [ ] **Step 3:** Checkpoint: `git add`.

### Task 10: Device acceptance on the Kindle PW5 and pivot memory

Device access: SSH to the Kindle (KOReader SSH server, port 2222), `scp -O`.

- [ ] **Step 1:** Unzip the package into `/mnt/us/koreader/plugins/`, restart KOReader, then run `tail /mnt/us/koreader/crash.log`. Expected: no plugin errors.
- [ ] **Step 2:** On the device, use Tools → Offline translation → Download models… → en → uk. Expected: `<data>/ondevicetranslate/models/en-uk/` with 3 files plus a manifest.
- [ ] **Step 3:** Highlight a sentence in an English book and tap "Translate offline". Expected: Ukrainian in the popup, the first translation in ≤ ~3 s, the second ≤ ~1 s, and `ps` showing one `slimt-server`.
- [ ] **Step 4:** Suspend and resume. Expected: no `slimt-server` running.
- [ ] **Step 5:** **Pivot:** download ru-en, then translate Russian text to uk while sampling the process's `VmHWM` from `/proc/<pid>/status`. Write the measured peak into the README. If `measured > 4*sum + 40 MiB`, change the Global Constraints formula in `main.lua` so it matches the measurement plus 10 %.
- [ ] **Step 6:** Checkpoint `git add`, and report the results to the user.
