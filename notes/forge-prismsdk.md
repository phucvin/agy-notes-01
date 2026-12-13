# Forge (`forge.prismsdk.dev` / `0xtlt/forge`)

- **Website:** https://forge.prismsdk.dev/
- **Repository:** https://github.com/0xtlt/forge
- **Ecosystem:** Built alongside [Prism](https://prismsdk.dev/) (cross-platform native UI framework in Rust)
- **Tested version:** `v0.2.0` on Linux `aarch64-unknown-linux-gnu` (`rustc 1.100.1`, 2026-12-13)

## Overview

**Forge** is an open-source, experimental drop-in replacement Rust codegen backend (`librustc_codegen_forge.so`), build cache, and all-in-one Cargo wrapper that replaces LLVM with a native Rust backend (supporting SIMD targets like AVX-512 and NEON) while retaining an optional `--llvm` fallback.

- **Drop-in `cargo` wrapper:** Run `forge build`, `forge run`, `forge test`, etc. in place of `cargo`.
- **Content-addressed build store:** Caches compiled crate units in `~/.forge/store` (local BLAKE3 store or S3-backed), allowing reuse across `cargo clean`, projects, and git worktrees.
- **Bundled developer tooling:** Consolidates features of `cargo-watch` (`forge watch`), `cargo-nextest` (`forge test --fast`), `cargo-bloat` (`forge size`), `cargo-audit` (`forge audit`), `cargo-udeps` (`forge unused`), `cargo-outdated` (`forge outdated`), `forge timings`, `forge cross`, `forge dist`, and `forge docker`.
- **Strict verification flag:** `--no-llvm-fallback` (`FORGE_NO_LLVM_FALLBACK=1`) fails the build instead of silently falling back to LLVM.
- **Maturity:** Early-stage and fast-moving; reviewers recommend testing alongside `forge build --llvm` before relying on it for mission-critical production builds.

## Local Setup Notes (Linux `aarch64`)

1. Install Forge (`v0.2.0` prebuilt binary + `librustc_codegen_forge.so`):
   ```bash
   curl --proto '=https' --tlsv1.2 -fsSL https://raw.githubusercontent.com/0xtlt/forge/main/install.sh | sh
   ```
2. Install matching Rust toolchain (`1.100.1` required by `v0.2.0`'s prebuilt `librustc_codegen_forge.so`) and a C linker (`gcc`, `libc6-dev`):
   ```bash
   curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain 1.100.1
   sudo apt-get install -y gcc libc6-dev
   ```
3. Run setup & health check:
   ```bash
   export PATH="$HOME/.cargo/bin:$HOME/.forge/bin:$PATH"
   forge setup && forge doctor
   # Forge works (0 warnings).
   ```

## Hands-On Test: Native Build, Caching & LLVM Comparison

Tested on a small single-crate Rust binary (`forge-demo`, edition 2024) running a Sieve of Eratosthenes up to 1,000,000 (`78,498` primes), `fib(50)`, and 2 unit tests:

| Command / Mode | Compile Time | Sieve Runtime (`<= 1,000,000`) | Notes |
| --- | --- | --- | --- |
| `forge build` / `forge run` (debug) | `0.89s` | `56.93ms` | 1 unit compiled & added to `~/.forge/store` |
| `forge test` | `1.09s` | — | 2/2 unit tests passed |
| `forge run --release` (cold) | `0.69s` | `7.49ms` | Native Forge backend (no LLVM) |
| `cargo clean && forge build --release` (cache hit) | `0.16s` | — | `1 unit from the store (485.5 kB copied; 0.5 s of rustc skipped), 0 compiled` |
| `cargo clean && cargo run --release` (LLVM, cold) | `1.54s` | `3.92ms` | Standard `rustc` + LLVM |

**Takeaways:**
- Cold `--release` compile was ~2.2× faster than LLVM (`0.69s` vs `1.54s`), and a post-`cargo clean` rebuild restored from `~/.forge/store` in `0.16s`.
- On this tight-loop sieve benchmark, LLVM's `--release` binary executed ~1.9× faster (`3.92ms` vs `7.49ms`), reflecting the typical compile-speed vs. peak-optimization tradeoff of a non-LLVM backend.
- Note: When `~/.forge/store` and `target/` are on different filesystems, Forge disables reflinks and copies artifacts instead (configurable via `forge store config set --project <path>`).

## Hands-On Test: Compiling to WebAssembly (Zero LLVM)

### Requirements for Pure-Forge Wasm (`--no-llvm-fallback`)
- Without `panic = "abort"` (or `-Ctarget-feature=+exception-handling`), Forge delegates Wasm unwinding units to LLVM:
  ```text
  forge: error: wasm32 units without -Cpanic=abort or -Ctarget-feature=+exception-handling use LLVM, and --no-llvm-fallback forbids that
  ```
- Adding `panic = "abort"` under `[profile.release]` in `Cargo.toml` and installing the Wasm targets enables pure-Forge Wasm codegen:
  ```bash
  rustup target add wasm32-unknown-unknown wasm32-wasip1
  forge cross wasm32 build --release --no-llvm-fallback
  forge cross wasi build --release --no-llvm-fallback
  ```

### Wasm Results (`--release`)

| Target | Backend | Cold Build | Cache Hit (`~/.forge/store`) | Output Size |
| --- | --- | --- | --- | --- |
| `wasm32-unknown-unknown` | Forge (`--no-llvm-fallback`) | `1.73s` | `0.13s` | `38 KB` |
| `wasm32-wasip1` | Forge (`--no-llvm-fallback`) | `0.76s` | `0.13s` | `82 KB` |
| `wasm32-wasip1` | LLVM (`cargo build --release`) | `1.15s` | — | `87 KB` |

Both Forge Wasm outputs were verified as valid WebAssembly v1 binaries (`00 61 73 6d 01 00 00 00`), with `wasm32-wasip1` slightly smaller (`82 KB` vs `87 KB`) and faster to compile cold (`0.76s` vs `1.15s`) than LLVM.
