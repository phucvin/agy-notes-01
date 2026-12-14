# TinyScript (`tinyscript.tinyactors.dev`) — Evaluation & Shared-Realm Multi-Module AOT Prototype

- **Date:** 2026-12-14
- **Project:** [tinyscript.tinyactors.dev](https://tinyscript.tinyactors.dev/) · [`tinyactors-dev/tinyactors` (`tinyscript/`)](https://github.com/tinyactors-dev/tinyactors/tree/main/tinyscript) (v0.1.0, MIT)
- **Prototype Repo:** [`phucvin/tinyscript-shared-heap-aot`](https://github.com/phucvin/tinyscript-shared-heap-aot) (`d2e7f40`)
- **Test Environment:** Linux `aarch64`, `tinyscript v0.1.0`, `Node v26.14.0`, `Bun v1.4.5`, `Zig 0.14.0`

## Overview & Architecture

TinyScript is a zero-JIT, freestanding **C11** JavaScript and erasable-TypeScript runtime built for high-density untrusted sandboxing, plus an AOT compiler to standalone WebAssembly:

- **Ultra-dense realms:** ~497 B per empty isolated session (~3.38 µs switch time) with full snapshot/offload (`session.offload()` / `engine.reload()`) to hibernate to disk at 0 B RAM.
- **Fuel-metered & zero ambient I/O:** Explicit fuel across bytecode and RegExp (`DONE | EFFECT | YIELD`) prevents event-loop freezes and ReDoS. No OS/filesystem/network access; all external I/O goes through one CBOR host protocol (`tinyscript:host`).
- **Dual targets:**
  1. **Register bytecode (`.tsb`)** for the zero-JIT C11 VM (lowers numeric code to unboxed `f64` register ops even on inferable untyped JS).
  2. **WebAssembly (`.wasm`)** with **no WASI** — only one import (`tinyscript_host.service`) — compiled directly to WASM instructions rather than interpreting JS inside WASM.
- **Conformance without tzdata/ICU bloat:** Claims 99.8% strict-mode test262 (49,697 / 49,774; 100% of active subset excluding `document.all` and sloppy `eval`), including full `Temporal` and ECMA-402 `Intl` (English tables built in; extra locales/time zones supplied on demand by the host).

---

## Local Benchmarks & Size Measurements (`aarch64` Linux)

### Binary & Compiled Output Sizes

| Artifact | Raw Size | Gzipped | Notes |
|---|---:|---:|---|
| `tinyscript` CLI (default) | 13 MB | — | Embeds full + core WASM runtimes |
| `tinyscript` CLI (`--no-wasm`) | 4.8 MB | — | Bytecode VM + compiler only |
| `fib.tsb` (bytecode) | **283 B** | **209 B** | Unboxed `f64` register bytecode |
| `fib-nolink.wasm` (`--no-link`) | **487 B** | **316 B** | Guest module only (runtime separate) |
| `sieve.tsb` / `sieve-nolink.wasm` | 4.3 KB / 7.2 KB | 1.8 KB / 2.9 KB | Sieve up to 500k |
| `hello.tsb` / `hello-nolink.wasm` | 6.9 KB / 11.4 KB | 3.1 KB / 4.7 KB | Uses `Intl` + `Temporal` |
| `json_work.tsb` / `json_work-nolink.wasm` | 10.8 KB / 17.3 KB | 4.4 KB / 6.6 KB | 5k orders JSON + RegExp |
| `*-core.wasm` (`--runtime core`) | **3.11–3.14 MB** | **1.01–1.03 MB** | Standalone WASM, no `eval`/compiler |
| `*-full.wasm` (default `--target wasm`) | **5.03–5.06 MB** | **1.58–1.59 MB** | Standalone WASM, keeps `eval` |

*(Note: v0.1.0 standalone `.wasm` sizes are larger than the earlier Dec 2026 blog numbers due to full `Temporal` + ECMA-402 `Intl` landing.)*

### Startup, Memory & Runtime Performance

**Cold CLI Startup & Peak RSS (`1 + 1`)**

| Runtime | Cold Startup (median, 7 runs) | Peak RSS |
|---|---:|---:|
| `tinyscript -p '1+1'` | **6.08 ms** | **4.32 MB** (`3.07 MB` on `fib.tsb`) |
| `bun -e 'console.log(1+1)'` | 22.49 ms | 18.23 MB |
| `node -e 'console.log(1+1)'` | 177.66 ms | 42.09 MB |

**End-to-End CLI Execution (median of 5 runs)**

| Workload | `tinyscript` (`.ts`) | `tinyscript` (`.tsb`) | `tinyscript` (`-core.wasm` CLI) | `node v26` (`.ts`) | `bun v1.4` (`.ts`) |
|---|---:|---:|---:|---:|---:|
| `fib(32)` | 1191.1 ms | 1198.5 ms | 1173.5 ms | 651.8 ms | **121.0 ms** |
| `sieve(500k)` | 285.8 ms | 258.3 ms | 237.7 ms | 632.0 ms | **59.6 ms** |
| `json_work` (5k orders) | 257.9 ms | 222.3 ms | 297.1 ms | 722.7 ms | **90.2 ms** |

**Warm In-Process on Node v26 V8 (`fib(32)`):**
- Node V8 native JS/TS warm: **111.5 ms**
- TinyScript `fib-core.wasm` warm on V8 WASM: **94.7 ms** (**~15% faster than V8 JIT JS**, 36.8 ms one-time WASM init)

---

## Multi-Module Runtime Sharing (Default Behavior)

| Runtime Mode | Share Binary/Engine Across Lazy Modules? | Share One Live JS Heap Across Separately Compiled Modules? |
|---|:---:|:---:|
| **Default `--no-link` WASM** | **Yes** — compile `tinyscript-runtime-core.wasm` once into a `WebAssembly.Module`, instantiate per guest module | **No** — `tools/wasm-runtime/runtime.c` binds one `static struct ta_host` per `WebAssembly.Instance` |
| **C Runtime (`libtinyscript.a`)** | **Yes** — one `ta_tinyscript_engine` opens many `.tsb` programs & sessions from a shared allocator (~497 B/session) | **No** for `.tsb` (1 program per session); **Yes** from source text via `tinyscript:host` + `tinyscript:compiler`/`eval` |

---

## Prototype: Shared-Realm Multi-Module AOT WASM Linking

We prototyped **Option 2 (Shared-Realm Multi-Module AOT Linking)** on `tinyscript-0.1.0-src` + `tinyscript-runtime-core.wasm` (compiler-free) — requiring **zero changes to `emit.c`** by leveraging TinyScript's existing `linked` image subsystem (`src/linked.c`, `TA_LINKED_BASE = 0x60000000..0x7F000000`, `ta_linked_closure_new`, `ta_linked_call`).

### Key Changes (~210 lines across 3 files)

1. **`src/runtime.h`** (+5 lines):
   - Added `external_linked_call` callback on `ta_tinyscript_executor` and declared `ta_linked_register_aot()`.
2. **`src/linked.c`** (+67 lines):
   - Added `ta_linked_register_aot()` to register a precompiled linked image into `state->linked` at its `literal_base` and attach a `ta_linked_instance` to `guest_realm = 0` (the shared primary realm).
   - Added an AOT dispatch hook in `ta_linked_call()` so calling a closure created in a lazily loaded module routes directly into `state->external_linked_call` (AOT WASM) instead of the bytecode interpreter.
3. **`tools/wasm-runtime/runtime.c`** (+140/-62 lines):
   - Replaced single-module fields in `ta_host` with `ta_host_module modules[16]`.
   - Added 16 indirect-table `call` placeholders and exported `ta_wasm_host_load_module(ptr, len, literal_base)`, `ta_wasm_host_call_slot_for(mod_id)`, `ta_wasm_host_bind_module(mod_id)`, and `ta_wasm_host_enter_module(mod_id)`.
   - Wired `ta_host_external_linked_call()` to switch `ta_host.active` + `state->module`, invoke the target module's AOT `tinyscript.call`, and restore caller state on return.
   - Updated `ta_host_push_globals()` and `ta_host_poll_collect()` to root **all** loaded modules' globals and shadow stacks during GC.
   - Mapped `ta_link_imports()`'s rewritten `TA_INTRINSIC_LINKED_FUNCTION` / `TA_INTRINSIC_LINKED_CALL_FRAME` slots back to their original intrinsic IDs in `ta_host_fill_slots()`.

### Verified 3-Module Shared-Heap Test Results

Using **one** live `tinyscript-runtime-core.wasm` instance (3.2 MB raw) and 3 separately compiled `--no-link` AOT `.wasm` modules:

| Module | `literal_base` | `.wasm` Size | Lazy Load Time | Shared-Heap Operation |
|---|---:|---:|---:|---|
| `app.wasm` (mod 0) | `0x0` | **8.9 KB** | startup | Created `{ tag: "from-app", items: [1,2,3], total: 0 }`; ran `state.items.map(mod1Closure)` and `JSON.stringify(state)` |
| `math_plugin.wasm` (mod 1) | `0x60000000` | **9.0 KB** | **6.8–13.1 ms** | Mutated mod 0's `state.items.push(4)` in place, attached `"enriched-by-math-plugin"`, returned AOT closure `(x) => { callCount++; return x * 10 + 5; }` |
| `formatter_plugin.wasm` (mod 2) | `0x60100000` | **7.5 KB** | **6.1–7.6 ms** | Called mod 1's AOT closure directly (`fn(100) === 1005`), combined string literals from all 3 modules into `state.formatted` |

- Passed both normal mode (`GC stress=0`) and **`ta_wasm_host_stress(1)`** (forcing moving GC on every single intrinsic call across all 3 modules).
- Final `JSON.stringify(state)` from Module 0:
  `{"tag":"from-app","items":[15,25,35,45],"total":120,"plugin1":"enriched-by-math-plugin","formatted":"mod2|from-app|enriched-by-math-plugin|fn(100)=1005"}`

### Remaining Work to Productionize
- **Auto-relocating `literal_base`:** Eliminate manual per-module `--literal-base` coordination (either via load-time literal-offset rebasing in `ta_wasm_host_load_module` or a runtime-supplied base global).
- **Module unloading:** Add `ta_wasm_host_unload_module(mod_id)` to reclaim slot metadata/globals/shadow stack when unreachable.
- **Guest-initiated lazy `import()`:** Wire a `tinyscript:host` request (e.g. `module.load`) so guest modules can lazily load and receive another AOT module's exports on the shared heap.
