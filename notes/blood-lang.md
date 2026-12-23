# Blood (`blood-lang.org` / `anomalyco/blood`)

- **Date:** 2026-12-23
- **Project:** [blood-lang.org](https://blood-lang.org/) · [`anomalyco/blood`](https://github.com/anomalyco/blood) (`v0.0.19`, MIT license, ~5.1k stars)
- **Test Environment:** Linux `x86_64` (Ubuntu 24.04), `blood 0.0.19`, `clang-19` / `wasm-ld-19`, Node.js v22.23.5
- **Status:** Early pre-alpha — breaking changes expected before 1.0, ownership checker has known gaps, and cryptography/TLS are unaudited (not for production).

---

## Core Language Features

Blood is a self-hosting systems programming language compiling to native code and WebAssembly, combining compile-time memory safety, typed effects, built-in verification, and a batteries-included standard ecosystem:

- **Memory safety without GC or lifetimes:** Compile-time ownership checking (`compiler/own/`) with no garbage collector and no Rust-style lifetime annotations.
- **Typed effects & DI (`needs` / `provide` / `fails`):** Functions declare capabilities (`needs { std.sys.Fs, std.sys.Clock }`) and error sets (`fails { std.sys.IoError }`). Callers and tests swap implementations at compile time via `provide` (e.g., `std.sys.MemFs`, `std.sys.Clock.Fixed`, fault-injecting `SimDisk`/`SimFs`, or `Tasks.Deterministic`).
- **Refinement types (`where`):** Value constraints live in the type system (e.g., `type Month = u8 where self >= 1 && self <= 12`). Invalid literals fail at compile time; `.check` validates dynamic values at runtime.
- **Built-in verification:**
  - **Property-based testing:** `std.Tape` generates seeded random inputs and shrinks failures to minimal reproductions (with `--replay` tokens).
  - **Model checking:** The `verify` library exhaustively explores finite state spaces and returns the shortest counterexample path if an invariant fails.
- **Structured concurrency:** Scoped tasks with `race`, parallelism, and timeouts, plus deterministic simulation in tests.
- **Compile-time metaprogramming (`@derive`):** Calls Blood functions at compile time to generate JSON codecs, CLI parsers, Structure-of-Arrays (`std.SoA`), SQL row mappers, and HTTP routers/clients (`@derive(http.Api)`).
- **Incremental checks & tests:** Body-only edits reuse callers' type checks, and `blood test` skips unaffected tests (citing ~0.2s for a one-line edit in Blood's own 3.6M-line codebase).
- **Batteries-included monorepo:** Unified `blood` CLI (build, check, lint, test, bench, profile, package manager, LSP) and first-party packages for GPU native UI (`ui`, `ui.web`, `tui`), databases (`sql`, `bsqlite`, `pg`, `redis`, `kv`), networking (`http`, `grpc`, `jsonrpc`, `otel`), formats (`toml`, `yaml`, `csv`, `cbor`, `msgpack`, `proto`), compression (`zstd`, `gzip`, `lz4`, `xz`, `snappy`), `regex`, `image`, `audio`, and reference CLIs (`bgrep`, `bfd`, `bjq`).

---

## Reported Benchmarks & WebAssembly Size (`bench/wasm/`)

On `blood-lang.org`, Blood reports native speedups against established tools on specific workloads (2.37× vs. `ripgrep` on a 50 MB regex log search, 15× vs. `jq`, 1.42× vs. `simdjson`, 1.38× vs. `libdeflate`, 1.40× vs. `fast_float`, 1.23× vs. `libjpeg-turbo`).

For WebAssembly, `bench/wasm/README.md` compares a 6-workload freestanding module (`csv_parse`, `csv_count`, `regex_teddy`, `json_ndjson`, `blake3_4mb`, `sha256_4mb`; SIMD on, 0 host imports, Blood 0.0.18 vs. Rust 1.100.1 with `lto="fat"`, `codegen-units=1`, `panic="abort"`, stripped):

| Build | Blood raw | Rust raw | Blood gzip | Rust gzip |
|---|---:|---:|---:|---:|
| Speed (`opt-level=3`) | **228,558 B** | 255,238 B | **70,195 B** | 95,585 B |
| Size (`--opt z` / `opt-level="z"`) | **154,361 B** | 200,803 B | **56,040 B** | 74,777 B |
| Size + `wasm-opt -Oz` | **140,377 B** | 175,300 B | **52,093 B** | 71,464 B |

---

## Live Linux `x86_64` Trial: Minimal `fib` WebAssembly Module

### Toolchain Note
`blood 0.0.19` emits LLVM 19+ IR syntax (e.g., `getelementptr nuw i8, ptr ...`), which fails under Ubuntu 24.04's default Clang 18 (`error: expected type`). Installing `clang-19` and `lld-19` and placing `clang -> clang-19` / `wasm-ld -> wasm-ld-19` on `PATH` resolved this cleanly. (Note also that WebAssembly release builds enforce ThinLTO and reject `--lto full`.)

### Measured `fib(n: u64) -> u64` Sizes
Compiled with `blood build --target wasm32-unknown-unknown --emit cdylib` (no `wasm-opt`), verified in Node.js (`0` host imports, `fib(10) = 55`, `fib(50) = 12586269025`):

| Variant | Build flags | Raw size | Gzip (`gzip -9 -n`) |
|---|---|---:|---:|
| Iterative (checked overflow) | `--release` (default `-O3`) | **2,551 B** | **1,326 B** |
| Iterative (checked overflow) | `--release --opt z` | **1,927 B** | **1,141 B** |
| Iterative (`@overflow(wrap)`) | `--release --opt z` | **1,842 B** | **1,109 B** |
| Recursive (checked overflow) | `--release` (default `-O3`) | **2,520 B** | **1,305 B** |
| Recursive (checked overflow) | `--release --opt z` | **1,894 B** | **1,123 B** |

**Baseline breakdown (~1.8–1.9 KB raw):** Every freestanding Blood `cdylib` Wasm module exports its minimal runtime alongside user symbols: `memory`, `__wasm_call_ctors`, `blood_alloc`, `blood_free`, and `__blood_last_trap_ptr`.

---

## Compilation Pipeline & Dual-Backend Architecture

Blood's self-hosting compiler (`compiler/`) uses a persistent, content-addressed workspace store (`.blood/`) and an incremental query engine:

1. **Store & Query Engine (`store_v2/`, `query/`, `codec/`):** Tracks definitions by content hash so body-only edits reuse callers' type checks and skip unaffected tests.
2. **Front End (`syntax/`, `ingest/`, `resolve/`, `rewrite/`):** Lexing, parsing, store ingestion, name resolution, and syntactic rewrites.
3. **Types, Effects, Derives & Comptime (`check/`, `derive/`, `eval/`, `comptime/`):** Type/effect checking and compile-time execution (in the interpreter or via a cached native library).
4. **CFG, Ownership, Prover & BIR (`cfg/`, `own/`, `prove/`, `bir/`, `ir/`):** Control-flow graph construction, compile-time ownership checks, refinement-type/contract proving, and lowering to **BIR** (Blood's typed, verified intermediate representation).
5. **Layout, Codegen & Linking (`codegen/`, `emit/`, `llvm/`, `asm/`, `link/`, `dev/`, `dev_arm64/`, `dev_x64/`):**
   - **LLVM Backend (Release & WebAssembly):** Does **not** link `libLLVM` into the compiler binary. Instead, it emits sharded **LLVM 19+ IR (`.ll`)** text (inspectable via `--emit ir`) plus runtime glue (e.g., `compiler/llvm/runtime/freestanding.blood` and `wasm.blood` for `wasm32`), compiles shards with **Clang** (`-flto=thin` for release/Wasm), and links with **LLD** (`wasm-ld` or the platform linker).
   - **Direct Per-Function Dev Backend (`asm/`, `dev/`, `dev_x64/`, `dev_arm64/`):** Bypasses LLVM and full relinking for fast `--dev` / test iteration.

### Deep Dive: Per-Function Relocatable Machine Code (`dev` Backend)

- **Direct BIR → Machine Code (`compiler/asm/`):** Custom instruction encoders and lowerers (`x64.blood` / `lower_x64.blood`, `arm64.blood` / `lower_arm64.blood`) plus direct ELF64/Mach-O64 object emission (`obj_elf64.blood`, `obj_macho64.blood`).
- **Self-Contained Relocatable Units (`compiler/dev/unit.blood`):** Each function is compiled into an independent, content-addressed unit with private `Code`, `Rodata`, and `Data` segments (so literal edits cannot break unchanged callers) and explicit `Reloc` fixups (`Rel32`, `Call32`, `Abs64`, `Slot32`/GOT-relative) targeting:
  - `Local { segment, offset }` — internal branches/constants.
  - `Function(Entry { id, abi, slot })` — other Blood functions keyed by content hash, ABI hash, and stable dispatch slot.
  - `Import { provider: Runtime | System, name }` — C/OS/runtime symbols.
- **Fast Execution Without Full Relinking:**
  - **Resident JIT worker (`dev/worker.blood`, `dev/wx.blood`):** Keeps an isolated worker process alive (30s idle timeout) with an executable code arena (`mmap` on Linux; `MAP_JIT` + `pthread_jit_write_protect_np` + `sys_icache_invalidate` on macOS). Only edited function units are re-emitted, relocated, and patched into dispatch slots.
  - **Incremental binary patching (`dev_arm64/incremental.blood`, `dev_x64/elf.blood`):** Reserves per-function code slots with slack capacity in dev binaries; edits patch bytes in place (or allocate a larger slot and update the dispatch table pointer if a function outgrows its slot), re-sign only modified Mach-O pages (`codesig.blood`), and commit via atomic rename.
- **Hybrid LLVM Fallback (`provider` / `bridges.blood`):** Functions not lowered by the dev backend (plus the standard runtime) live in a cached LLVM-compiled companion library loaded via `dlopen`. Dev-compiled and LLVM-compiled functions call across generated ABI bridges seamlessly.
