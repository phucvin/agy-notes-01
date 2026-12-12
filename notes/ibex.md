# Ibex (`ibex.expo.dev` / `expo/ibex`)

- **Website:** https://ibex.expo.dev/ (agent overview: https://ibex.expo.dev/llms.txt)
- **Repository:** https://github.com/expo/ibex (MIT license, pre-1.0 `standalone-v0.1.1`)
- **Date:** 2026-12-12

## Overview

Ibex is an open-source, embeddable, **JIT-less TypeScript/JavaScript VM** built by **Expo** in Rust (with a small C `musttail` dispatch kernel) to pair directly with Rust and power **Exact** (https://exact.expo.dev/) across iOS, Android, macOS, and the web.

- **Footprint:** ~2.7–2.8 MiB stripped PGO VM binary (~1.2–1.8 MiB minimal arm64 release, ~4 MiB cold RAM), App Store–compliant on iOS (no JIT).
- **Single-pass TS compilation:** Compiles `.ts`, `.tsx`, and `.js` directly via Oxc (no bundler or `tsc`).
- **Benchmarks (Apple M5 Ultra, reported by Expo):**
  - **V8 Benchmark Suite v7 (`bench-v8`, higher is faster):** Ibex AOT **6,882**, Ibex interpreter **6,552** vs. Hermes 5,191, V8 JIT-less 4,587, JSC JIT-less 3,255, QuickJS 2,963, Boa 565 (full-JIT reference: Bun 93,038, Node.js 74,813).
  - **Rust ↔ JS boundary (`ibex-seam`, 10,000 5-field objects, lower is faster):** Push **197 µs** (`RowWriter`, 28× faster than `rusty_v8`), Pull **58.3 µs** (`ArrayView`, 16× faster than V8) with zero JSON serialization.
- **Security & agent sandboxing:** Frozen intrinsics, per-package capability grants (zero ambient FS/network/env/`eval`), uncatchable fuel/memory/timeout limits, ~20–25 µs isolated realm resets/checkpoints/rollback, 99.98% ES2024 on `tc39/test262`, and formal proofs (Verus, Lean 4, CBMC, Z3).

## Four-Tier Compilation Ladder

1. **Bytecode Interpreter (`.ibc`):** Compact, verifiable, OTA-shippable register bytecode; instant startup, iOS-safe.
2. **General TS/JS Native AOT (`--aot` / `ibex-aot`):** Lowers `.ibc` to C11 compiled by Clang `-O3` running inside the same VM and GC.
3. **Ibex TypeScript (`.ibx.ts` / `ibex-ts`):** Strict, statically verified TS subset compiling to standalone C11 (zero VM, zero GC, `< 100 KiB`), plain JS, or Wasm—typically within ~10–20% of C/Rust.
4. **Rust:** Direct Rust code sharing records, strings, and buffers zero-copy via `ibex-seam`.

## How `.ibc` v2 Bytecode Works

Implemented in `crates/ibex-bc/src/` (`format.rs`, `pack_meta.rs`, `opcode.rs`, `spec.rs`, `verify.rs`, `disasm.rs`).

- **Zero-copy `mmap`-able container (`IBC0`, v2):** Fixed 68-byte header with section offsets for string pool (ASCII/UTF-16/WTF-8), `f64` constants, pre-packed object/array literal templates (`NewObjectWithBuffer`/`NewArrayWithBuffer`), compact 12-byte `SmallFuncMeta` records (with 28-byte overflow table), concatenated code streams, sparse varint exception tables, optional debug `(pc, line, col)` tables, and optional capability manifest (`CapManifest`).
- **Register-based, variable-width ISA:** Virtual registers `r0..rN` hold 64-bit NaN-boxed values. Compact v2 `*8` narrow opcodes (`Jmp8`, `GetById8`, `IncAndJLessN8`, `NewClosure0_8`), numeric-specialized ops (`AddN`, `AddI8N`), fused loop ops (`IncAndJLessN8`), fixed-arity calls (`Call0..3`, `CallProp0..2`, `CallThis0..2`), and explicit per-function inline cache slots (`ic#N` into 4-entry PICs).
- **Two-stage lazy verification:**
  1. **Stage 1 (eager `O(1)` at load):** Header, table bounds, string/exception pools, and capability manifest (backed by Lean-certified Laser Stage 1 + Verus checks).
  2. **Stage 2 (lazy per-function on first call):** Register bounds (`< num_regs`), jump/handler targets on valid instruction boundaries, no fallthrough without terminator, cell/register type discipline, and allowed `CallBuiltin` IDs.

### Example `.ibc` Disassembly

For:
```js
function sum(n) {
  let s = 0;
  for (let i = 0; i < n; i++) s += i;
  return s;
}
console.log(sum(100));
```

`ibex` compiles `sum(n)` into **45 bytes** with automatic numeric loop versioning (`JTypeOf8` guard + 2-instruction inner loop):

```asm
fn#5 "sum" (regs=4, params=1, ics=0, upvals=0, bytes=45):
  0000: LoadZero r1                   ; s = 0
  0002: LoadZero r2                   ; i = 0
  0004: Mov r3, r0                    ; limit = n
  0007: JTypeOf8 r3, tag=131, -> 27   ; if typeof(n) !== "number", jump to generic fallback
  0011: JLessN8 r2, r3, -> 17         ; if i < n, enter fast numeric loop
  0015: Jmp8 -> 43
  0017: AddN r1, r1, r2               ; [FAST LOOP] s += i
  0021: IncAndJLessN8 r2, r3, -> 17   ; ++i; if i < n goto 17
  0025: Jmp8 -> 43
  0027: JLess8 r2, r0, -> 33          ; [GENERIC FALLBACK] full JS `<`
  0031: Jmp8 -> 43
  0033: AddN r1, r1, r2
  0037: AddI8N r2, r2, 1
  0041: Jmp8 -> 27
  0043: Ret r1
```

## How AOT Works (`--aot` vs. `.ibx.ts`)

Both AOT tiers emit **C11 compiled by Clang `-O3`** (`-ffp-contract=off -fno-fast-math`, no JIT):

### 1. General TS/JS Native AOT (`--aot`, `ibex-aot`, LLP 0004 / 0005.006)
- Lowers verified `.ibc` → C11 sharing `dispatch_abi.h` verbatim.
- Bytecode registers become C locals (`uint64_t r0..rN` or unboxed `int64_t`/`int32_t`/`double` in hot loops). Because `ibex-heap` is a moving generational copying GC, only **live potentially-pointer registers** are spilled to `fp->regs` around GC safepoints (pure numeric loops have zero safepoints).
- **Fuel-chunked multi-tier loops:** For `sum(n)`, `ibex-aot` automatically emits:
  1. Exact `int64_t`/`int32_t` fuel-chunked loop (guarded by `<= 2^53` for IEEE-754 exactness)—inner `for` loop is branch-free and vectorizable by Clang `-O3`.
  2. Fuel-chunked `double` loop (for sums > `2^53`).
  3. Unboxed `double` loop (negative/fractional bounds).
  4. Generic JS fallback (`ibex_slow_lt`).
- **OSR & mixed-mode interop:** Each `FuncExecMeta` has a nullable `aot_fn` pointer; AOT and `.ibc` functions call each other transparently. If fuel runs out mid-loop, AOT re-boxes locals, spills live regs to `fp->regs`, sets `vm->cur_ip`, and returns `DISPATCH_BUDGET` for exact interpreter resume.
- **Selective AOT:** `--aot-select <manifest|auto>` + `--aot-text-budget-kb <N>` compiles only the hottest functions up to an exact `__TEXT` cap.

### 2. Ibex TypeScript AOT (`.ibx.ts`, `ibex-ts`, LLP 0020 / 0020.027)
- Compiles a strict, statically verified TS subset via a pure-Rust Typed IR to standalone C11 (`ibx_impl_nf_*` unfueled + `ibx_impl_*` fueled for VM seam calls), plain ESM JS, or Wasm.
- For `sum(n: i32): f64`, the generated C11 has **zero VM state, zero GC, zero NaN-boxing, and zero type guards**:

```c
IBX_FN uint32_t ibx_impl_nf_0_sum(int32_t l_0, double *ibx_out, const char **ibx_msg) {
    (void)ibx_msg;
    double l_1 = 0.0;
    for (int64_t iv = 0; iv < (int64_t)l_0; iv += 1) {
        l_1 = l_1 + (double)(int32_t)iv;
    }
    *ibx_out = l_1;
    return IBX_OK;
}
```

| Dimension | General `--aot` (`ibex-aot`) | Ibex TS `.ibx.ts` (`ibex-ts`) |
|---|---|---|
| **Runtime needed** | Full `VmState`, `CallFrame`, GC heap | None (standalone C11, zero VM/GC) |
| **Signature** | `(VmState *vm, CallFrame *fp, uint64_t *out_ret)` | `(int32_t n, double *out, const char **msg)` |
| **Guards / spills** | Multi-tier guards + safepoint register spills | Zero guards, plain C scalars/buffers |
| **Overflow semantics** | IEEE-754 `double` | Exact-or-trap by default, or explicit wrapping (`| 0`, `ibx_i32_add`) |

## Ibex TS Strictness, Types & JS Interop

- **Strictness:** No `any`, `var`, `==`/`!=`, TS `enum`, classes/prototypes, `try`/`catch`, unchecked `as`/`!`, bare heap strings, or implicit numeric coercions. Integer `+`/`-`/`*` are exact-or-trap; bare `/` and `%` on `i32`/`u32` are forbidden (use `idiv`/`imod`/`udiv`/`umod` or wrapping `| 0` / `>>> 0` / `Math.imul`). Exported kernels must be `no-alloc`. Optional `certify("no-alloc", "bounds-eliminated", "no-trap", "terminates", "bit-exact", ...)` profiles are checked by a built-in DBM/Farkas/Z3 verifier using `requires`/`ensures`/`invariant`/`decreases`.
- **Supported types:**
  - Scalars: `boolean`, `void`, `i32`, `u32`, `i53`, `i64`, `u64`, `f64`, `Brand<T, Tag>`, `Ranged<T, Lo, Hi>`.
  - 128-bit SIMD: `f32x4`, `i32x4`, `u8x16`.
  - All 10 `TypedArray`s wrapped in aliasing/ownership modes `In<T>`, `Out<T>`, `InOut<T>`.
  - Zero-copy views & PODs: `Bytes`, `BytesView`, `StrSlice`, immutable flat `Value<T>` structs & tagged unions, `ValueArray<T>`, `StructView<Row>`, `SlabView<Row>`, `ViewBundle<T>`, `FixedArray<T, N>`, scratch arenas (`U8Arena`, etc.), sealed ROM tables (`u8Table`, `comptimeI32Table`), and byte-frame `function*` state machines.
- **JS → `.ibx.ts` (SEAM v3):** Direct ESM `import { fn } from "./kernel.ibx.ts"`. Under `ibex run` / default `ibex build`, runs as verified JS in `.ibc`; under `ibex build --aot`, app-owned leaves compile to `-O3` C11 with zero-copy `TypedArray` pointer extraction, runtime aliasing checks (throwing `RangeError` on overlapping writable buffers), fuel/deadline propagation, and trap-to-`RangeError` bridging.
- **`.ibx.ts` → JS (vice versa):** **Disallowed by design** (`no-vm-boundary`). Kernels can only call other `.ibx.ts` functions (including static function-pointer params) and `@ibex/prelude` / `@ibex/std/*`. Dynamic host interaction uses inversion of control (returning result structs or yielding via `function*` state machines).

## Ibex vs. `scriptc` (Vercel Labs)

Based on `llp/0021-surpassing-scriptc.research.md` (comparing `ibex3-aot` against `vercel-labs/scriptc` v0.5.1 on Apple Silicon):

- **Core architectural contrast:**
  - **`scriptc`:** Static-first (`tsc` → Typed IR → C/LLVM) using **reference-counted C structs** with no JS VM by default (~85–375 KB tiny static binaries). For dynamic JS or untyped npm packages, it falls back under `--dynamic` to an embedded `quickjs-ng` (~3 MB total).
  - **Ibex:** VM-first with a **4-tier ladder** (`.ibc` interpreter → `--aot` C11 inside the same generational GC VM → `.ibx.ts` zero-VM/zero-GC certified C11 kernels → Rust via `ibex-seam`), plus capability security, deterministic fuel/OSR, ~20–25 µs realm resets, OTA `.ibc` updates, and formal verification.
- **Where Ibex dominates:**
  - **Dynamic JS & real npm packages:** `scriptc --dynamic` drops into `quickjs-ng`, whereas Ibex beats `quickjs-ng` by ~3.8× in interpreter mode and wins **15/17** canonical JS benchmarks in `ibex3-aot` (`j1-1shape` 7.7×, `j1-4shape` 6.6×, `j4-schema` 3.6×, `j7-u8-16m` **311×**, `m-call*` 7.4×–24.4×, `m-alloc-*` 2.5×–3.7×).
  - **Zero-copy Rust integration & sandboxing:** `ibex-seam` (no JSON), capability lockdown, resumable fuel, and OTA bytecode on iOS.
- **Where `scriptc` wins (against untyped `ibex3-aot`):**
  - **Tiny static binaries:** ~85–375 KB for pure static TS vs. ~1.35–2.3 MiB for `ibex3-aot` (though `.ibx.ts` standalone binaries are `< 100 KiB`).
  - **Strictly typed TS compute without rewriting to `.ibx.ts`:** Because `scriptc` compiles normal TS types directly to unboxed C/LLVM structs/ints, `scriptc` beat untyped `ibex3-aot` on `ts-fib38` (50 ms vs. 195 ms), `ts-tak` (1.4 ms vs. 4.4 ms), `ts-mutual-calls`, and `ts-vec3-structs` (1 ms vs. 11 ms)—which motivated `LLP 0021.004` (`int64_t` loop/recursion specialization, transitive inlining, scalar replacement) and `.ibx.ts` kernels.

## Local Exploration Notes

- Cloned `expo/ibex` to `/home/user/ibex`.
- Downloaded prebuilt `standalone-v0.1.1` Linux ARM64 CLI & stubs into `/home/user/ibex/bin/` (runs TS and `.ibx.ts` out of the box; `--emit-c` generates C11 even without `clang` installed).
- Reference `.ibx.ts` kernels in repo: `bench/coding-harness/kernels/sse_frame.ibx.ts` (certified SSE parser), `bench/v02-kernels/spatial-hash-broadphase.ibx.ts` (2D physics), `bench/v02-kernels/audio-biquad-fft.ibx.ts`, `bench/coding-harness/kernels/myers_diff.ibx.ts`.
