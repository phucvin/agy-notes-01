# ZeroLang (`zerolang.ai` / `vercel-labs/zerolang`)

- **Date:** 2026-12-21
- **Project:** [zerolang.ai](https://zerolang.ai/) · [`vercel-labs/zerolang`](https://github.com/vercel-labs/zerolang) (`v0.14.3`, Apache-2.0, ~5.9k stars)
- **Test Environment:** Linux `x86_64`, `zero v0.14.3` (13 MB) + `guest-exec-linux-x64` (1.6 MB)

## Evolution & Important Disambiguation

ZeroLang went through a major architectural pivot in 2026, so older write-ups describe a different system than `main`:

1. **May 2026 (`vercel-labs/zero` / early `v0.x`):** Started as an experimental compiled systems language for AI agents (`.0` source files, explicit `World` capabilities, JSON-native diagnostics), then briefly pivoted to a graph-native semantic database (`zero.graph` with `.0` text projections, through `v0.3.4` in June 2026).
2. **Dec 2026 (`v0.10.0`–`v0.14.3`, current):** Radically redesigned into **"the toolchain for agent-written machine code"** — **no source language, no compiler, no assembler, and no linker**. Agents author x86-64, AArch64, or WebAssembly machine code directly as instruction-framed hex bytes, while human-readable specification moves to `intent.md`.

*(Note: `zero-lang.com` is an unrelated statically typed language, and the July 2026 security preprint on "ZeroLang's LLVM IR cache" analyzed an earlier compiler-based design, not the current compiler-less machine-code toolchain.)*

---

## Core Premise & Project Model

Source code exists primarily for humans to read; if an AI agent reads and writes all code, ZeroLang treats the **executable binary image (`app`)** as the sole program artifact and source of truth. No tool in the repo assembles, synthesizes, relocates, or rewrites instructions.

### Project Directory Layout

| File / Dir | Role |
|---|---|
| `app` | One statically linked PIE ELF64 executable (`MAX_IMAGE_BYTES = 1,048,576`, `W^X`, NX stack, no `PT_INTERP` or dynamic section). |
| `intent.md` | Human-facing specification: behavior, non-goals, resource limits, and ambiguity rulings. |
| `tests/public.json` | Literal test cases (`stdin_hex`, `stdout`, `exit`, `limits`) — no expressions or test framework; digest is bound into the receipt. |
| `project.json` | Named byte ranges (`file_offset`, `capacity`, `used_length`, `allowed_edges`), placed catalog ranges, and optional `allowed_syscalls` (up to 128 canonical Linux syscall names in `v0.14.3`). |
| `exceptions.json` | Reviewed, byte-pinned verifier waivers audited against live image bytes (`zero audit`). |
| `revisions/<digest>/` | Immutable accepted images + HMAC-authenticated `receipt.json` keyed outside the project (`~/.zerolang/key` or `ZEROLANG_KEY_FILE`), supporting atomic `zero rollback`. |

### Fixed Ranges & Instruction-Framed Hex

- Code lives in **fixed-offset, fixed-capacity named ranges** so in-place edits (`zero edit` for equal-length byte replacement, `zero write` for whole-range replacement) never shift addresses or require relocation.
- Unused slack inside every range is enforced to hold **trap padding**: `0xCC` on x86-64, `00 00 20 d4` (`brk #0`) on AArch64, and `0x00` on `wasm32`.
- Hex files use one instruction per line (`<offset>: <hex bytes> ; <comment>`). Comments/labels are read-only metadata for humans and crash/profile source mapping; the verifier parses only the hex bytes.
- **Leaf ABIs:**
  - `linux-x86_64`: `rdi = const uint8_t *buf` (read-only, `0 <= rsi <= 4096`), `rsi = len`, returns `int64_t` in `rax`.
  - `linux-aarch64`: `x0 = buf`, `x1 = len`, returns `int64_t` in `x0`.

---

## Static Verification & Experimental Prover

The verifier fails closed on any property it cannot prove:

- **Dual Independent In-Process Decoders:** Every used byte is decoded by two independent decoders compiled into `zero` (`builtin-x64`, `builtin-arm64`, `builtin-wasm32`). Any disagreement on boundaries, lengths, opcodes, or registers rejects with `decoder-disagreement`. External CI oracles cross-check against Zydis (x86-64) and `wasm-tools`/Wasmtime/V8 (`wasm32`).
- **ISA Profiles (Decoding Separate from Policy):**
  - **x86-64:** `zerolang-leaf-v1`, `zerolang-func-v2`, `zerolang-simd-v1`, `zerolang-module-v1`, `zerolang-avx2-v1`, and `zerolang-avx512-v1` (verify-only).
  - **AArch64:** `zerolang-leaf-arm64-v1`, `zerolang-neon-arm64-v1` (`x18` always refused).
  - **WebAssembly:** `zerolang-wasm32-leaf-v1` (256 B slot, no SIMD, 1-page max), `zerolang-wasm32-simd-v1` (8 KiB, 16 pages), `zerolang-wasm32-wasi-v1` (`wasi_snapshot_preview1`, 256 pages), `zerolang-wasm32-browser-v1` (no imports, 256 pages).
- **Control-Flow, Bounds, Alignment & Syscall Proofs:**
  - Reducible CFG with dominators, forward abstract interpretation preserving branch length guards, bounded loop termination proofs, constant jump table checks, bounded recursion, stack/callee-saved register invariants, and **memory alignment proofs (2–64 B)** across stack, RIP-relative constants, and pointers (`v0.14.3`).
  - **Whole-ELF verification (`zero verify` / `zero verify-elf`):** Checks `W^X`, NX stack, guard gaps, CET IBT/SHSTK, AArch64 BTI/PAC, `GNU_PROPERTY_X86_ISA_1_NEEDED` + CPUID startup gate for x86-64-v2/v3, and `allowed_syscalls` (allows `syscall`/`svc #0` only when no indirect jumps/calls exist and the syscall-number register holds a statically proved allowed constant).
  - **Direct Call Contracts:** `zero verify-leaf --calls` and `zero catalog place` check preconditions and apply postconditions in O(1). `zero infer-contract` infers and verifies a `zerolang-contract-v1` signature directly from machine-code bytes.
- **Experimental SMT & Formal Proof Checking (`--experimental=prove`):**
  - `zero spec-check`, `spec-fmt`, `spec-eval`, and `zero prove` (SMT-LIB2 functional correctness for x86-64 and `wasm32`, plus `prove --smt-only` contract-free memory-bounds proving).
  - Portfolio solving (`z3` + `bitwuzla`, `--crosscheck-solver`), independent proof checking (`cvc5` Alethe proofs checked by `carcara`, and quantifier-free VC translation to **Lean 4 `bv_decide`**), and side-channel proving (`v0.14.3`).
- **Experimental Hex Indexing (`--experimental=hex-index`):** Read-only `index`, `search`, `slice`, and `--scope` over `.hex` files across x86-64, AArch64, and `wasm32`.

---

## Isolated Execution, Emulation, Fuzzing & Profiling

- **Linux `guest-exec` (static C helper):** Runs verified leaves and static ELF64 binaries inside user/pid/net/mnt/ipc/uts namespaces, Landlock, `seccomp-bpf`, `W^X` + `PROT_NONE` guard pages, external wall/CPU/RSS limits, and `ptrace` supervision.
  - Supports up to 4 hardware breakpoints/watchpoints (`--break-offset`, `--watch-addr`), per-instruction register traces (`trace-leaf` + `--predict` diffing), and crash triage (`faultClass` such as `input-oob-past-end` / `stack-guard-overflow` / `code-write-wx`, 64 B stack dump, and `--source` hex line mapping).
  - `zero run-elf` requires `--project` and verifies the image before execution unless `--unverified` is explicitly passed.
- **Built-in AArch64 Emulator & Built-in Wasm Interpreter:** `linux-aarch64` leaves/ELFs and `wasm32` modules run, trace, and fuzz on any host with zero external runtime dependencies (no Wasmtime/V8/QEMU needed).
- **Fuzzing & Profiling:** `zero fuzz` runs seeded inputs with crash shrinking (`--elf`, `--project`, or `--wasm`); `zero profile` maps `perf script` samples back to native hex lines/comments (and `zero profile --wasm` profiles on the built-in interpreter).

---

## Routine Catalog, Examples & Artifact Sizes

- **Catalog (`catalog/`):** **94 immutable, SHA-256-sealed bundles** across 10 domains (83 x86-64, 11 AArch64; **16,188 code bytes**, 375 public cases): `arena` (3), `core` (22), `geom` (6), `img` (7), `math` (11), `rast` (3), `rng` (4), `shade` (8), `sys` (19), `sys-arm64` (11). 90 verify statically without exception; 4 are pinned in `catalog/exceptions.json`.
- **Examples (`examples/`):** 25+ standalone programs including Unix coreutils (`cat`, `cut`, `dirname`, `echo`, `ln`, `ls`, `mkdir`, `nl`, `printenv`, `rev`, `rm`, `seq`, `sleep`, `sort`, `tac`, `tee`, `touch`, `tr`, `uname`, `uniq`, `wc`, `whoami`, `yes`), **`pingpong`** (standalone static PIE HTTP/1.1 server written in hex with specs and proofs), `render3d`, `ocean`, and `ocean-wasm`.
- **Measured ELF64 Size (`sum_bytes`, Linux `x86_64`, from `zerolang.ai`):**

| Toolchain | ELF64 Size |
|---|---:|
| **ZeroLang** (hand-written hex) | **254 B** |
| `clang -Os` (dynamic, stripped) | 14,520 B |
| Rust `-O` (dynamic) | 385,936 B |
| `clang -Os` (static, stripped) | 743,808 B |
| Rust `-O` (static) | 1,402,440 B |
| Go (static, default) | 1,589,410 B |

---

## Local Linux `x86_64` Trial (`v0.14.3`)

Downloaded `zero-linux-x64` (13 MB) and `guest-exec-linux-x64` (1.6 MB) from `v0.14.3` and verified all three targets end to end:

| Test | Command / Target | Result |
|---|---|---|
| Host probe | `zero host-features --json` | Detected `x86-64-v1/v2/v3` via `guest-exec`; all x86-64 profiles runnable except `avx512` (verify-only); AArch64 runnable via `arm64-emulator`. |
| x86-64 verify | `zero verify-leaf` (`leaf_sum`, 25 B, 10 insns, 1 loop) | `ok: true`, `code: "verified"`, dual-decoded via `builtin-x64`. |
| Refusal check | `zero verify-leaf --hex "0f 05 c3"` (`syscall`) | Exit 1, `code: "opcode-not-allowed"`, `violatedInvariant: "decoding"`. |
| Isolated guest run | `zero run-leaf` (`leaf_sum`, stdin `"abc"` / `616263`) | `outcome: "returned"`, `resultDec: "294"`, `isolation: { seccomp: true, namespaces: true, root: true }`, `verified: true`. |
| AArch64 emulation | `zero verify-leaf` + `run-leaf --target linux-aarch64` (8 B) | Dual-decoded via `builtin-arm64`; returned `3` on built-in emulator. |
| WebAssembly pipeline | `pack` → `validate-wasm` → `verify-wasm-leaf` → `trace` (`add.hex`, 47 B) | Packed 47 B (0 gaps), verified under `zerolang-wasm32-leaf-v1`, traced `add(2, 40) -> 42` in 4 steps / 4 fuel. |
| Static PIE project | `zero new demo-pie --template elf64-pie` → `zero verify` | Created 8.0 KB `app` + `intent.md` + `project.json` + HMAC `revisions/`; verified via authenticated receipt. |

---

## Current Gaps & Trade-offs

- **Wasm project workflow incomplete:** `new`, `create`, `write`, `edit`, `test`, `receipt`, and `rollback` do not yet support `wasm32` targets (`target-not-implemented`), though standalone `pack`, `validate-wasm`, `verify-wasm-leaf`, `trace`, `fmt`, `lint`, and `--experimental=prove` work.
- **Implementation stack:** The `zero` toolchain itself is predominantly TypeScript (~8.7 MB of source, packaged into a 13 MB Linux binary) with C (`guest-exec.c`, ~161 KB) and Zig (~134 KB) native components.
- **Comparison with other languages in `agy-notes-01`:** Unlike CleverLang, Mk-Lang, or Safe C (which keep a human-readable high-level language and compile down to native/Wasm), ZeroLang eliminates the compiler/assembler/linker trust boundary entirely and pushes verification directly onto raw machine code. The trade-off is steep authoring complexity for large programs—making ZeroLang primarily a bet on AI agents composing small, fixed-range, contract-verified and SMT-proved kernels plus a sealed routine catalog.

---

## Practical Workflow: Building a CLI App (Expression Calculator / Reducer)

ZeroLang can produce standalone, dependency-free Linux CLI binaries (static PIE ELF64), as demonstrated by the 25+ coreutils in `examples/`. The intended division of labor is: **humans define `intent.md` and literal I/O cases in `tests/public.json`, while an AI agent authors and patches the verified hex ranges.**

### Example Blueprint: Expression Calculator / Linear Reducer (`1+2*3` → `7`, `2+3b-1` → `1+3b`)

1. **Install & check host:** Install `zero` (+ `guest-exec` on Linux `x86_64`), verify with `zero host-features --json`, and load the bundled agent skill (`zero skills list` / `zero skills get <name>`).
2. **Specify behavior (`intent.md`) & literal tests (`tests/public.json`):**
   - Rule all ambiguities up front: grammar (integers, `a`–`z` vars, `+`, `-`, `*`, implicit `3b`, whitespace), canonical term order (`1+3b` vs. `3b+1`), unit/zero formatting (`1b` → `b`, all-zero → `0`), overflow, and non-zero exit on invalid/nonlinear syntax.
   - **Heap-free state:** Represent a linear expression as a fixed **`int64[27]` stack array** (slot `0` = constant, slots `1..26` = coefficients for `a`–`z`) so the static verifier can prove all memory bounds without dynamic allocation.
   - Encode concrete literal cases (`stdin_hex`, `stdout`, `exit`) in `tests/public.json`.
3. **Scaffold project & choose ABI profile:**
   - **Numeric-only (`1+2*3` → `7`):** `zero new expr-cli --template elf64-pie --intent-file intent.md --tests-file tests/public.json` (the `elf64-pie` envelope reads stdin into `(rdi, rsi)` and prints `rax` as signed decimal).
   - **Symbolic string output (`2+3b-1` → `1+3b`):** Use a multi-range profile (`zerolang-func-v2` or `zerolang-module-v1` instead of 128 B `zerolang-leaf-v1`) and declare `"allowed_syscalls": ["read", "write", "exit_group"]` in `project.json`.
4. **Decompose into fixed-capacity ranges (+ catalog reuse):**
   - `parse_expr` / `parse_term`: monotone scan over `(rdi, rsi)` with `*` tighter than `+`/`-`, accumulating into `int64[27]`.
   - `format_expr`: renders non-zero slots into a fixed stack output buffer (reusing `catalog/core/` decimal helpers via `zero catalog place`).
   - `main` / I/O wrapper: bounded `read` → reduce → `write` → `exit_group` (using `catalog/sys/` or statically proved constant `syscall` sites).
5. **Iterative agent loop per range:**
   - Check formatting & branch offsets: `zero fmt --file <r>.hex --check` and `zero lint --file <r>.hex`.
   - Verify & debug in isolation: `zero verify-leaf --file <r>.hex --calls contracts.json`, `zero run-leaf`, `zero trace-leaf` (use `zero offset propose` before length-changing `zero edit` patches).
   - Commit verified range to image: `zero write --project expr-cli --range <id> --leaf-file <r>.hex`.
6. **Whole-binary verification, testing, fuzzing & rollback:**
   - `zero verify --project expr-cli --json` (checks `W^X`, NX stack, alignment, syscall allowlist, and all ranges).
   - `zero test --project expr-cli` (runs `tests/public.json` in `guest-exec` and verifies the HMAC receipt).
   - `zero run-elf --elf expr-cli/app --project expr-cli --stdin "2+3b-1"` and `zero fuzz --elf expr-cli/app --source <r>.hex --iterations 2000 --seed 1`.
   - Optionally SMT-prove core kernels with `zero --experimental=prove prove ...`; manage versions via `zero receipt`, `zero revisions`, and `zero rollback --to <digest>`.
7. **Run standalone:** `printf '2+3b-1' | ./expr-cli/app` → `1+3b`.

---

## Deep Dive: `examples/ocean-wasm` (WebAssembly + WebGPU)

[`examples/ocean-wasm`](https://github.com/vercel-labs/zerolang/tree/main/examples/ocean-wasm) (authored in PRs `#596` and `#602` by `@ctate`, with no compiler or assembler) pairs a **5,970-byte** (`3,144` B gzipped) hand-authored `wasm32-browser` module (`src/wasm32/ocean.hex` → `ocean.wasm`) with a 136-line WebGPU raymarching shader (`ocean.wgsl`) and a static `index.html`:

- **Architecture:** Zero host imports, fixed `256`-page (`16 MiB`) linear memory, `14` functions, `v128` SIMD (`f32x4`). Exports `memory`, `prepare(time_sec)`, `step_frame(w, h, time_ms, flags)`, and `buffer_table_ptr()` (returning `0x485140`, which holds 9 `(offset, byteLength)` GPU upload descriptors for uniforms, two `256×256` FFT wave cascades + slopes/Jacobians, `32×32` conservative block height bounds, and two baked static LUTs).
- **Performance & parity:** `5.47 ms` median `step_frame` on 1 Xeon vCPU (Node/V8); `~8.4 ms` on Apple M1 Chrome WebGPU holding **60 fps** at `1080×1080` and `1080×1920`. Matches native x86-64 `examples/ocean` at `51.29 dB` PSNR (`f32`) / `49.66 dB` PSNR (`f16`), with `0` differing bytes across all 4.46 MB of GPU upload buffers on the 10-second loop wrap (`t = 0 ms` vs. `t = 10,000 ms`).
- **Four verification layers:**
  1. `zero fmt` / `zero lint-offsets` / `zero lint` (offset rulers, comments, and no drift between `ocean.hex` and committed `ocean.wasm`).
  2. `zero validate-wasm --target wasm32-browser --require-padded` (zero imports, 5-byte padded LEB128 headers, fixed 16 MiB memory).
  3. `zero verify-wasm-leaf --target wasm32-browser` — statically proves **safety & termination** (not visual/physics correctness): **2,391 / 2,391** dual-decoded instructions (`builtin-wasm32`), **23 / 23** bounded loops, **138** memory ops proved in-bounds, `0` indirect calls, `maxStackDepth: 5`.
  4. `specs/buffer_table_ptr.spec.json` (`zerolang-spec-v1` asserting `ptr == 4739392`) + `tests/ocean-wasm.test.ts` (loop wrap & visual parity).

---

## Hands-On `wasm32-browser` Trial: 529-Byte Conway's Game of Life (`life.hex` → `life.wasm`)

Hand-authored a `128×128` toroidal Conway's Game of Life module directly in framed hex (`life.hex`) and ran it through the full `zero v0.14.3` Wasm verification pipeline:

- **Memory layout (2 fixed pages = 131,072 B, 0 imports):** `0x00000..0x03fff` `gridA` (current `u8` grid), `0x04000..0x07fff` `gridB` (next `u8` grid), `0x08000..0x17fff` `rgba` (`128×128` `u32` RGBA framebuffer for zero-copy `ImageData` rendering).
- **Exports (5 functions):** `clear()`, `set_cell(x, y, v)`, `get_cell(x, y)`, `render(alive, dead) -> pop`, `step(alive, dead) -> pop`.
- **Verification results:**
  - `zero fmt --check` (`format-ok`), `zero lint-offsets` (`offsets-match`), `zero lint` (`lint-clean`).
  - `zero pack`: **529 bytes** (`383` code bytes), `0` gaps, `sha256:7037bb8c522fcfede86fdd53796549b39ba02133a8e82381489becb024955ade`.
  - `zero validate-wasm --target wasm32-browser --require-padded`: `valid`.
  - `zero verify-wasm-leaf --target wasm32-browser`: **`verified`** — `198 / 198` dual-decoded instructions (`builtin-wasm32`), `5 / 5` bounded loops, `18 / 18` memory ops proved in-bounds, `0` indirect calls, `maxStackDepth: 4`.
  - **Semantic tests:** `zero trace --invoke get_cell` traced in 11 steps/fuel; Node V8 passed Blinker period-2 oscillation, RGBA framebuffer writes, and full 512-step toroidal Glider wraparound.
- **Verifier takeaway:** `verify-wasm-leaf` initially rejected `((y & 127) << 7) | (x & 127)` as `memory-out-of-bounds` because its abstract interpreter does not bound `i32.or`; replacing that single byte (`0x72` `i32.or` → `0x6a` `i32.add`) let interval analysis prove all 18 memory ops in-bounds with zero size change.


