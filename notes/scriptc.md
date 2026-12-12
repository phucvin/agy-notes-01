# scriptc (`scriptc.dev` / `vercel-labs/scriptc`)

- **Website:** https://scriptc.dev/ (docs: https://scriptc.dev/docs, Node compatibility: https://scriptc.dev/compatibility)
- **Repository:** https://github.com/vercel-labs/scriptc (Apache-2.0 license, experimental `v0.5.2`)
- **Date:** 2026-12-12

## Overview

**scriptc** is an experimental, open-source **TypeScript/JavaScript-to-native and WebAssembly AOT compiler** built by **Vercel Labs**. Rather than embedding a JS VM, it uses TypeScript's type checker (`es2025` + `@types/node` + project declarations) to lower ordinary TS/JS—and imported `npm` packages—into a concrete Typed IR, then emits **LLVM 22 IR** linked against a modular C runtime pack.

- **Self-hosted compiler:** `scriptc` is written in TypeScript (`packages/compiler`) and compiles itself into a standalone native CLI binary (`~111 MB` including bundled compiler, LLVM helper, runtime pack, and `tsc-ts`).
- **Tiny static binaries & fast boot:** Pure static TypeScript executables are ~85–375 KB (`boot-empty` ~4.3 ms / 2.3 MiB RSS on Apple Silicon) with zero Node.js dependency at runtime.
- **No runtime JS engine tier (since v0.3):** `scriptc` v0.2 had a `--dynamic` mode backed by an embedded QuickJS engine; **v0.3 removed `--dynamic` and the embedded engine**. All application and package code now compiles natively into a **two-tier native runtime** (typed static C structs + a checked-dynamic `ScrDyn` native runtime), with optional **Node islands** (`libnode`) for packages/APIs that genuinely require Node.js. QuickJS is retained only for build-time `comptime()` evaluation and vendored `libregexp`/`libunicode`.
- **Broad target & Node.js surface:** Native executables for macOS (arm64/x64), Linux (arm64/x64, glibc & musl), and Windows (x64); WASI Preview 1 `.wasm` executables & reactors; static libraries for iOS and Android arm64; cross-compilation via Zig. Native C runtime covers `node:fs`, `node:http`/`https`/`net`/`tls` (mbedTLS), `node:sqlite`, `node:crypto` (libsodium + `mlkem-native`), `zlib`/`brotli`/`zstd`, `node:worker_threads`, `fetch`, and `node:readline`.
- **Verification & zero-cost discipline:** Differential testing against Node.js 24 (byte-for-byte stdout/stderr/exit parity), AddressSanitizer + RC leak audits (`--sanitize`), libFuzzer targets for all external-byte parsers, ThreadSanitizer for worker threads, and a CI **zero-cost gate** ensuring compatibility fixes leave typed programs byte-identical.

## Compilation Pipeline & Execution Tiers

```text
TypeScript / JavaScript (+ npm packages)
         │
         ▼
TypeScript parser & type checker (separate process; comptime via QuickJS)
         │
         ▼
Lowering & validated Typed IR  ──► --emit=ir (.ir.json / binary SCEI)
         │                         --emit-lowered / --from-lowered
         ▼
LLVM 22 IR                     ──► --emit=llvm (.ll)
         │
         ▼
LLVM 22 helper (partitioned    ──► --emit=asm (.s) / --emit=obj (.o)
parallel opt + cross-partition     optional PGO (--profile-generate)
summary inlining)
         │
         ▼
Precompiled C runtime pack     ──► native executable / .wasm / static .a
+ linker (clang / lld / zig)
```

### Three-Tier Execution Model

1. **Static Native Tier (`core-static`):** Typed TS/JS compiles directly to unboxed LLVM scalars (`i32`/`double`), fixed-layout C structs for records/classes, monomorphized generics, tagged unions, and direct calls—zero VM, zero boxing, zero type guards.
2. **Checked-Dynamic Native Tier (`dynamic-tier` / `ScrDyn`):** Handles `unknown`, `any`, `JSON.parse`, untyped JS, and dynamic property/method access **natively without a JS VM** via NaN-boxed/refcounted `ScrDyn` values (`SCR_DYN_NULL`, `BOOL`, `NUM`, `STR`, `ARR`, `OBJ`, `UNDEF`, `BYTES`, `FUNC`, `HANDLE`, `PROMISE`, `TYPED_REF`, `PROXY`, `BIGINT`, `SYMBOL`). Checked casts (`as T`) invoke compiler-emitted validation walkers (`sc_dc_*`) that throw Node-shaped `TypeError`s on mismatch.
3. **Node Islands (`libnode`, optional):** For npm packages or Node APIs that cannot compile natively, an executable can embed a Node.js island (`libnode`). Package JS travels inside the binary, extracts lazily on first use into `$XDG_CACHE_HOME/scriptc/node-islands/<digest>/`, and persists Node 24's module compile cache beside it (e.g., loading the `typescript` package drops from ~205 ms to ~102 ms warm; zero cost if the island is never entered).

## How Typed IR (`scriptc-ir`) & Partitioned LLVM Builds Work

Implemented in `packages/compiler/src/ir/` and `native/llvm-codegen/`.

- **Serializable, fail-closed IR envelope (`format: "scriptc-ir"`, `irVersion: 17`, `runtimeAbi: 54`):**
  - Canonical UTF-8 JSON (`--emit=ir`, encoding `NaN`/`±Inf`/`-0` as `{"$nonfinite": ...}`) plus a compact binary form (`SCEI` header + `SCIR` payload) for same-release tooling.
  - Declares explicit `capabilities` (`core-static`, `classes`, `records`, `unions`, `closures`, `exceptions`, `async`, `generators`, `dynamic-tier`, `key-order-variants`, `workers`, `ffi`, `wasm`, `library-mode`) and enforces exact runtime ABI compatibility via the link-time symbol `scr_runtime_abi_v54`.
  - Decodes `module.functions` in ~2 MiB chunks so compiler-scale IR never materializes as a single host string; rejects unknown fields/discriminants/capabilities fail-closed (`SC3010`–`SC3014`).
- **Incremental backend iteration:** `--emit-lowered` snapshots the validated IR, sources, warnings, and Node islands; `--from-lowered` rebuilds byte-identically without re-running `tsc` or lowering.
- **Parallel partitioned LLVM codegen:** Programs > 128 KiB of LLVM IR are split into 8–64 power-of-two partitions (grouped by source file). In `release`/`speed` modes, each partition optimizes in parallel and emits a function summary; a serial ThinLTO-style import pass pulls small cross-partition callees for inlining, then partitions re-optimize and emit objects in parallel with per-partition caching. Executables with ≥ 4 MiB of code align segments to 2 MiB for transparent huge pages.
- **Profile-guided optimization (PGO):** `--profile-generate` instruments executables; hot profiled calls double the cross-partition inlining limit (capped below LLVM's 10×–100× defaults to bound build memory). Linux x64 `--optimization=speed` runtime packs ship with a committed PGO profile.

## Static Tier vs. Dynamic Tier Codegen (`sum(n)` Example)

For the same `sum(n)` benchmark used in [`notes/ibex.md`](ibex.md):

```ts
function sum(n: number): number {
  let s = 0;
  for (let i = 0; i < n; i++) s += i;
  return s;
}
console.log(sum(100));
```

### 1. Typed TypeScript (`sum.ts` → Static Tier)

`scriptc` proves `n` and `i` are signed 32-bit integers and emits an unboxed `@sc_f_sum.i32(i32) -> double` specialization with zero guards, zero RC, and zero exception checks:

```llvm
define internal double @sc_f_sum.i32(i32 %p_sc_l_n_0.i32) align 64 #0 {
entry:
  %sc_l_n_0 = alloca i32
  %sc_l_s_0 = alloca double
  %sc_l_i_0 = alloca i32
  ...
loop.b2:
  %t6 = load double, ptr %sc_l_s_0
  %t7 = load i32, ptr %sc_l_i_0
  %t8 = sitofp i32 %t7 to double
  %t9 = fadd double %t6, %t8
  store double %t9, ptr %sc_l_s_0
  br label %loop.u3
loop.u3:
  %t10 = load i32, ptr %sc_l_i_0
  %t13 = add nsw i32 %t10, 1
  store i32 %t13, ptr %sc_l_i_0
  br label %loop.c1
}
```

LLVM 22 compiles `@sc_f_sum.i32` (with `n = 100` propagated) into a 13-instruction unrolled AArch64 loop:

```asm
sc_f_sum.i32:
  movi  d0, #0
  movi  d1, #0
  mov   w8, #1
  fmov  d2, #2.00000000
.LBB0_1:
  ucvtf d3, w8
  fadd  d0, d0, d1
  add   w8, w8, #2
  fadd  d1, d1, d2
  cmp   w8, #101
  fadd  d0, d0, d3
  b.ne  .LBB0_1
  ret
```

### 2. Untyped JavaScript (`sum_js.js` → Dynamic Tier)

Even without type annotations, `scriptc` compiles `sum(n)` 100% natively (reporting `SC6101`: *"a `for` loop over `any`, because the file is untyped JavaScript"*). The parameter `n` becomes a NaN-boxed `ScrDyn` pointer with an inline tag-check fast path (`0xFFFA` / `SCR_DYN_NUM`) and a slow fallback to `@scr_js_compare` + exception unwinding (`@scr_exc_active` / `@scr_unwind_raise`) and RC retain/release:

```llvm
define internal double @sc_bf_sum(ptr %p_sc_l_n_0) align 64 #0 {
loop.c1:
  %t0 = load double, ptr %sc_l_i_0
  %t1 = load ptr, ptr %sc_l_n_0
  %t2 = call ptr @sc_rc_retain_dyn(ptr %t1) nounwind
  ; inline NaN-box / SCR_DYN_NUM fast path -> fcmp olt double %t0, %t21
  ; slow path:
  %t27 = call zeroext i1 @scr_js_compare(ptr %t26, ptr %t5, ptr @sc_lit_lt) nounwind
  %t28 = load i32, ptr %exc.cell
  %t29 = icmp ne i32 %t28, 0
  br i1 %t30, label %exc.u12, label %exc.k13
```

| Dimension | Static Tier (`sum.ts`) | Dynamic Tier (`sum_js.js`) |
|---|---|---|
| **Value representation** | Unboxed LLVM `i32` / `double` / C structs | NaN-boxed + refcounted `ScrDyn` (`ptr`) |
| **Guards & RC** | Zero guards, zero RC in numeric loops | Per-op tag checks, RC retain/release, slow runtime calls |
| **Exceptions** | Elided when proven `NoThrow` | Checked via `@scr_exc_active` + `@scr_unwind_raise` |
| **Diagnostics** | Silent (optimal) | `SC6101` / `SC6107` warning (`--strict` makes it an error) |

## Memory Model, Concurrency, Contracts & Ecosystem Interop

### Memory Management
- **Reference counting + cycle collector:** Acyclic values free immediately on last release; a cycle collector runs at defined collection points. On main-thread exit, the OS reclaims remaining heap (freed explicitly under `--sanitize` or `SCRIPTC_EXIT_FREE=1`).
- **Compiler-proven arenas:** When `scriptc` proves a group of objects (e.g., a tree built recursively and only read by its caller) is released together, it allocates them in an arena and frees them in bulk with no per-object RC/cycle overhead.
- **Explicit regions (`@scriptc/experimental` `LifetimeRegion`):** Lets long-running apps (servers, watch-mode compilers) allocate `ProgramLifetime` objects per request/build (including across `await`s) and bulk-free the region once no external references remain.

### Concurrency & Zero-Copy Threading
- **Async/await & event loop:** Non-escaping `async` functions/generators compile to **stackless coroutines**; more complex suspending cases (and debug/library/worker/Windows builds) use **stackful fibers**. Native event loop uses `kqueue` (macOS) / `epoll` (Linux).
- **Worker threads (`@scriptc/threads`):** Supports `node:worker_threads`. Calling `publish(graph)` freezes an object graph so workers share it **by reference (zero-copy)** instead of structured cloning; `@scriptc/experimental` `InternTable` shares interned published values across threads.

### Contract Types (`@scriptc/types`)
Type-only imports (`import type`)—completely erased under Node.js, statically proven by `scriptc` at build time:
- `NoThrow<T>`: Eliminates post-call exception checks.
- `Int32` / `Int32[]`: Stores values/elements as native 32-bit signed integers.
- `Immutable<T>`: Promotes literal module constants to immortal data (no RC, no tracing).
- `Acyclic`: Omits cycle-collector header; freed purely by RC.
- `ProgramLifetime`: Immortal from construction (zero RC, never freed unless inside a `LifetimeRegion`).

### npm Packages, Type Patches, FFI & Wasm
- **npm compilation:** Compiles ESM & CommonJS packages (including `esbuild` bundles and CJS require cycles) into the binary using Node resolution + a `scriptc` export condition. Packages with unsupported cold code still build via **deferred sites** that throw at runtime if reached (audited via `scriptc coverage`).
- **Built-in native packages:** `undici` (5/7/8), `fs-extra` (8–11), `@hono/node-server` (2.x), `graceful-fs`, and Node-builtin polyfill aliases (`readable-stream`, `safe-buffer`, `inherits`, etc.).
- **Type patches (`scriptc types patch`):** Because `scriptc` trusts `.d.ts` declarations and checks values at runtime, wrong upstream declarations throw `TypeError` with a suggested `scriptc types patch <pkg> "<Path>" "| undefined"` command written to `package.json`.
- **Native FFI (`--ffi`):** Links C/C++ static `.a` archives directly against `declare function` signatures described in a JSON manifest.
- **WebAssembly (`SCRIPTC_TARGET=wasm32-wasi --lib --profile`):** Produces WASI Preview 1 reactors with typed exports, synchronous `scriptc` host callback imports, and zero-overhead linear memory ABI.

## `scriptc` vs. Ibex (Expo)

Comparing `vercel-labs/scriptc` (v0.5.1/v0.5.2) and `expo/ibex` (`ibex3-aot`, `llp/0021-surpassing-scriptc.research.md` on Apple Silicon):

- **Architectural philosophy:**
  - **`scriptc`:** **Static-first AOT compiler** (`tsc` → Typed IR → LLVM 22 → native/Wasm) with RC + arenas, zero JS VM, checked-dynamic `ScrDyn` fallback for untyped JS, and optional `libnode` islands. Targets CLI tools, servers, Node.js apps, Wasm reactors, and native libraries.
  - **Ibex:** **VM-first JIT-less runtime** with a 4-tier ladder (`.ibc` bytecode interpreter → `--aot` C11 inside the same generational copying GC VM → `.ibx.ts` zero-VM/zero-GC certified C11 kernels → Rust via `ibex-seam`). Targets embedded/mobile apps (iOS OTA `.ibc` updates) and sandboxed agent workloads (capability security, deterministic resumable fuel, ~20–25 µs realm resets, formal proofs).
- **Where `scriptc` wins:**
  - **Tiny static binaries:** ~85–375 KB for pure static TS vs. ~1.35–2.3 MiB for `ibex3-aot` (though Ibex `.ibx.ts` standalone kernels are `< 100 KiB`).
  - **Strictly typed TS compute out of the box:** Without rewriting into a restricted dialect like `.ibx.ts`, `scriptc` compiles normal TS types directly to unboxed LLVM scalars/structs—beating untyped `ibex3-aot` on `ts-fib38` (50 ms vs. 195 ms), `ts-tak` (1.4 ms vs. 4.4 ms), `ts-mutual-calls` (`~0 ms` vs. 12 ms), and `ts-vec3-structs` (1 ms vs. 11 ms).
  - **Node.js & npm ecosystem breadth:** Native C implementations of `node:http`/`https`/`tls`/`sqlite`/`worker_threads`/`fs`, built-in `undici`/`fs-extra`/`@hono/node-server`, CJS/ESM npm compilation, and `libnode` islands.
- **Where Ibex wins:**
  - **Dynamic JS, untyped objects & allocations:** In canonical JS benchmarks (`bench/workloads.mjs`), `ibex3-aot` beat `scriptc 0.5.1 (-O speed)` on **15 / 17** workloads (`j1-1shape` 7.7×, `j1-4shape` 6.6×, `j4-schema` 3.6×, `j7-u8-16m` **311×**, `m-call*` 7.4×–24.4×, `m-alloc-*` 2.5×–3.7×) because Ibex's generational copying GC + inline caches outperform `ScrDyn` boxing and RC on untyped JS.
  - **Sandboxing, OTA & Rust integration:** Capability manifests, deterministic fuel/OSR, ~20–25 µs realm checkpoints/resets, OTA `.ibc` bytecode on iOS, zero-copy Rust↔JS `ibex-seam`, and 99.98% `test262` ES2024 compliance.

## Local Exploration Notes

- Cloned `vercel-labs/scriptc` to `/home/user/scriptc`.
- Downloaded prebuilt `v0.5.2` standalone Linux ARM64 archive into `/home/user/scriptc/bin/` (`bin/scriptc` + bundled LLVM 22 helper, `runtime-linux-arm64-gnu`, and `tsc-ts`).
- Verified `scriptc build --emit=ir|llvm|asm` and `scriptc coverage --explain-dynamic` on typed `sum.ts` (static `@sc_f_sum.i32` → 13-instruction AArch64 loop) and untyped `sum_js.js` (native dynamic-tier `@sc_bf_sum` with `SC6101` warning).
