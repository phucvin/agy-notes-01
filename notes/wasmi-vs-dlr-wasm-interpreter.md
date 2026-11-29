# Wasmi 2.x vs. DLR-FT/wasm-interpreter

- **Date:** 2026-11-29
- **Repositories:**
  - [wasmi-labs/wasmi](https://github.com/wasmi-labs/wasmi) (2.x release post: [Wasmi 2.0 - Engineering of the Fastest Wasm Interpreters](https://wasmi-labs.github.io/blog/posts/wasmi-v2.0/))
  - [DLR-FT/wasm-interpreter](https://github.com/DLR-FT/wasm-interpreter)
- **Related (`optrich-vm-03`):** [Integrating Wasmi 2.x and DLR-FT/wasm-interpreter with `optrich-vm-03`](https://github.com/phucvin/optrich-vm-03/blob/main/docs/other-wasm-engines.md)

Both are Rust-based, `no_std`-capable WebAssembly interpreters, but they sit at opposite ends of the interpreter design spectrum: **Wasmi 2.x** translates Wasm into an aggressively optimized custom IR for maximum portable execution speed, while **DLR-FT/wasm-interpreter** executes Wasm 2.0 bytecode **in-place** with a minimal footprint for safety-critical embedded and avionics systems.

---

## 1. Wasmi (2.x)

A production-grade, deterministic WebAssembly interpreter in Rust, widely used where JIT compilation is unavailable or undesirable (blockchain smart contracts like Stellar Soroban and Polkadot/Substrate, plugin systems like Typst and Zellij, iOS, and IoT).

### What Changed in 2.x (2.0.0 -> 2.0.x)
Wasmi 2.0 was an ~8-month engine rewrite delivering roughly a **2.2x geometric-mean speedup** over Wasmi 1.0, placing it alongside or ahead of fast portable interpreters like Wasm3, WAMR's fast-interpreter, and Wasmtime's Pulley.

- **Accumulator-based IR:** Replaces Wasmi 1.x's stack-slot operand passing with dedicated hardware-mapped accumulator registers (`ireg`, `freg32`, `freg64`), cutting redundant loads/stores between consecutive instructions.
- **Four instruction dispatch modes:**
  - *Direct-threaded* (fastest): embeds handler function pointers directly in the IR and chains handlers via tail calls.
  - *Indirect-threaded*: embeds numeric opcodes with a jump table (~10–15% slower, but noticeably smaller IR memory footprint).
  - *Switch-loop* & *Call-loop*: portable fallbacks for toolchains/targets without guaranteed tail calls.
- **Fixed 64-bit stack cells:** In 1.x, enabling SIMD widened stack cells to 128-bit globally, hurting cache density and call-boundary copies. In 2.x, cells are always 64-bit, and 128-bit SIMD values span two adjacent cells with zero overhead for non-SIMD code.
- **Lock-free `CodeMap`:** Replaces mutex-guarded function lookups with append-only buckets at stable memory addresses, enabling fast, lock-free Wasm-to-Wasm calls.
- **New user-facing features & knobs:**
  - Stable **fuel metering** and support for WebAssembly's **deterministic profile**.
  - Optional `validate` crate feature to strip validation code and shrink binary size when running pre-validated modules.
  - Updated reference types (`Ref` / `RefType`) aligned with modern Wasm specs, plus an updated `wasmi` CLI.
  - Familiar Wasmtime-inspired host API (`Engine`, `Store`, `Module`, `Instance`, `Linker`).

---

## 2. DLR-FT/wasm-interpreter (`dlr-wasm-interpreter`)

An open-source Rust WebAssembly 2.0 interpreter created by the **German Aerospace Center (DLR), Institute of Flight Systems (`DLR-FT`)** as part of research into using WebAssembly as a portable, hardware-independent binary format for safety-critical avionics (e.g., ARINC 653 hypervisors, seL4, and DO-178C certification workflows).

### Core Design & Features
- **In-place interpretation + side table:** Executes the original Wasm bytecode directly in place instead of translating to a custom IR. A single validation/decoding pass builds a compact **side table** holding precomputed branch targets and control-flow metadata—leaving the original binary untouched.
- **Minimal footprint & near-zero dependencies:** Built for `no_std` bare-metal targets using only Rust's `core`, `alloc`, and `libm`. No IR expansion means near-instant module loading and very low memory overhead.
- **Preemption & resumability:** Supports deterministic **fuel metering** that cleanly pauses and resumes execution—essential for static time-window scheduling and hardware interrupt handling in real-time embedded systems.
- **Inverted host-call control flow:** Rather than registering opaque host closures inside the core interpreter, calling a host function yields control directly back to the host caller, keeping the execution boundary explicit and auditable.
- **Spec compliance & proposals:** Targets full WebAssembly 2.0 spec testsuite compliance and includes support for shared linear memory (Threads proposal primitives).
- **Modular crate layout:**
  - `dlr-wasm-interpreter`: low-level core exposing some `unsafe` invariants (e.g., caller-maintained store/address ownership).
  - Companion crates: `dlr-wasm-interpreter-checked` (safe wrapper), `dlr-wasm-interpreter-linker`, `dlr-wasm-interpreter-interop`, and `dlr-wasm-interpreter-registry`.

---

## 3. Side-by-Side Comparison

| Dimension | Wasmi 2.x | DLR-FT/wasm-interpreter |
| :--- | :--- | :--- |
| **Primary Goal** | High-throughput portable interpretation | Minimal footprint, auditability, safety-critical embedded |
| **Execution Model** | Translates Wasm -> custom accumulator/register IR | **In-place** execution of raw Wasm bytecode + side table |
| **Dispatch** | Direct/indirect-threaded (tail calls), switch-loop, call-loop | Simple in-place bytecode dispatch loop |
| **Runtime Speed** | Very fast (among the fastest portable Wasm interpreters) | Slower (trades peak throughput for simplicity & zero IR expansion) |
| **Startup / Load Time** | Fast, but pays a translation pass + IR allocation | Near-instant (single validation + side-table pass) |
| **Memory Overhead** | Higher (stores translated IR + `CodeMap` structures) | Minimal (original bytecode + small side table) |
| **`no_std` & Dependencies** | `no_std` supported; larger crate dependency graph | `no_std` + `alloc` + `libm`; almost zero external deps |
| **Fuel & Resumability** | Fuel metering & resumable calls | Fuel metering & resumable execution designed for RTOS preemption |
| **Host Calls** | Wasmtime-style `Linker` / host function callbacks | Yields control back to host (optional linker/checked crates) |
| **API Ergonomics** | Safe, high-level, Wasmtime-compatible | Low-level core (`unsafe` invariants) + safe `-checked` wrapper |
| **Maturity & Ecosystem** | Mature, widely deployed in production (blockchain, plugins) | Research/aerospace-oriented, smaller community |
| **License** | MIT / Apache-2.0 | MIT / Apache-2.0 |

---

## 4. When to Choose Which

- **Choose Wasmi 2.x** when you want the fastest possible pure-Rust interpreter, a battle-tested Wasmtime-like API, strong ecosystem maturity, and you can afford the modest memory cost of translating Wasm to an internal IR (smart contracts, app plugins, games, general-purpose sandboxing).
- **Choose DLR-FT/wasm-interpreter** when targeting bare-metal, real-time, or safety-critical environments where minimal RAM/code footprint, near-zero dependencies, instant load times, explicit host-yield boundaries, and small auditable codebases matter more than raw execution speed.
