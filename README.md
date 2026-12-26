# agy-notes-01
Notes and artifacts from conversations with Antigravity

## Notes

- [`notes/writership.md`](notes/writership.md) — Architecture, evaluation, and industry parallels for [`phucvin/Writership`](https://github.com/phucvin/Writership).
- [`notes/old-original-repos.md`](notes/old-original-repos.md) — Summaries, evaluations, industry parallels, and continuation challenges for 15 original `phucvin` repositories (linking to `Writership`).
- [`notes/wasm-memory-models.md`](notes/wasm-memory-models.md) — WebAssembly memory models (WasmGC cross-module sharing, Multi-Memory, Memory Control, MS-Wasm/CHERI, Linear/Ownership) compared with `optrich-vm-02`.
- [`notes/ms-wasm.md`](notes/ms-wasm.md) — MS-Wasm overview, linear-memory threat model, standardization/adoption status, and why it isn't in production.
- [`notes/unkernel-fib40-benchmark.md`](notes/unkernel-fib40-benchmark.md) — Naive recursive `fib(40)` benchmarks (Go, GCC, Fil-C, Node.js, Python) on `pithings/unkernel` vs. laptops/cloud VMs and architectural takeaways.
- [`notes/rust-wasm-code-splitting.md`](notes/rust-wasm-code-splitting.md) — Code splitting and lazy function loading options for Rust-compiled Wasm modules in a customizable non-browser Wasm engine (lazy JIT, stripped code store, `wasm-split`, PIC dynamic linking) with pros and cons.
- [`notes/code-splitting-vs-optrich-vm-03.md`](notes/code-splitting-vs-optrich-vm-03.md) — Comparison of Wasm code-splitting options (lazy JIT, stripped code store, `wasm-split`, `dylink.0` PIC) vs. `optrich-vm-03`'s segmented memory for runtime composition, lazy loading over the wire, and caching unchanged modules/functions.
- [`notes/wasmi-vs-dlr-wasm-interpreter.md`](notes/wasmi-vs-dlr-wasm-interpreter.md) — Overview and comparison of Wasmi 2.x (accumulator IR, threaded dispatch) and `DLR-FT/wasm-interpreter` (minimal in-place Wasm 2.0 interpreter with side table for safety-critical/avionics).
- [`notes/agy-swarm-research-prototype-prompts.md`](notes/agy-swarm-research-prototype-prompts.md) — 14 ready-to-use `/swarm` prompts for parallel research, competing prototypes, and quantitative verification (covering Wasm VMs/HCA/code-splitting, shared-heap TS/JS-to-Wasm AOT, JIT-less TS, lifetime-free verified languages, zero-LLVM codegen, native UI cores, and systems tools).
- [`notes/host-controlled-wasm-alloc-vs-segmem.md`](notes/host-controlled-wasm-alloc-vs-segmem.md) — Deep dive into host-controlled linear-memory allocation (HCA) for Wasm and comparison against `segmem-vm-01`'s segmented memory model.
- [`notes/dartnative.md`](notes/dartnative.md) — How `DartNative/dartnative` works (Zero engine, main-thread AOT Dart + synchronous FFI, Yoga, real native views) and options for Server-Driven UI (declarative JSON/Protobuf, pure-Dart interpreters like `dart_eval`, and CodePush).
- [`notes/native-shell-nsh.md`](notes/native-shell-nsh.md) — Native Shell (`nsh.dev`, `longbridge/nsh` v0.8.0) Linux arm64 setup, two-thread Rust/QuickJS architecture, platform backends (Linux/GPUI/TUI/Web/iOS/Android), Apple Liquid Glass styling, and WebAssembly bundle sizes.
- [`notes/cleverlang.md`](notes/cleverlang.md) — CleverLang (Beta v0.1) core pillars (`law`/`proof`, second-class borrows, `Secret<T>`, capability budgets), Wasm engine trade-offs vs. Rust/C, AI-rewrite thesis, and project ideas (systems, everyday tools, games).
- [`notes/ibex.md`](notes/ibex.md) — Expo's Ibex (`ibex.expo.dev` / `expo/ibex`) JIT-less TypeScript VM: four-tier compilation ladder, `.ibc` v2 bytecode & disassembly, `--aot` vs. `.ibx.ts` generated C11, Ibex TS type system/strictness, and JS ↔ `.ibx.ts` SEAM v3 interop.
- [`notes/scriptc.md`](notes/scriptc.md) — Vercel Labs' `scriptc` (`scriptc.dev` / `vercel-labs/scriptc` v0.5.2) AOT TypeScript/JS-to-native & Wasm compiler: `tsc` → Typed IR → partitioned LLVM 22 pipeline, static vs. checked-dynamic (`ScrDyn`) native tiers + `libnode` islands, RC/arena/`LifetimeRegion` memory model, `@scriptc/types` contracts, and head-to-head comparison with Ibex.
- [`notes/forge-prismsdk.md`](notes/forge-prismsdk.md) — Forge (`forge.prismsdk.dev` / `0xtlt/forge` v0.2.0) zero-LLVM Rust codegen backend & shared BLAKE3 build store: Linux arm64 setup, native compile/cache/runtime benchmarks vs. LLVM, and pure-Forge Wasm (`wasm32-unknown-unknown` & `wasm32-wasip1`) builds with `--no-llvm-fallback`.
- [`notes/mk-lang.md`](notes/mk-lang.md) — Mk-Lang (`zerodayokay/Mk-Lang`, `mk 0.12.0`) overview, Linux arm64 trial, deterministic schedule replay (`std.sim`), closure/callback patterns (`const fn`, `Cell[int]`, `AtomicInt`), and unified dynamic callables via `interface` + `gen dyn.Of`.
- [`notes/safe-c-project.md`](notes/safe-c-project.md) — Safe C Project (`safe-c-project/safe-c`) overview (`safecc`/`safec++`), `safec.h` ownership/borrowing annotations (`_Owned`, `_Take`, `_View`), and 3-way comparison with Mk-Lang and CleverLang.
- [`notes/tinyscript.md`](notes/tinyscript.md) — TinyScript (`tinyscript.tinyactors.dev` v0.1.0) zero-JIT C11/AOT-Wasm evaluation, Linux arm64 size/performance benchmarks vs. Node/Bun, and a working shared-realm multi-module AOT Wasm lazy-loading prototype.
- [`notes/zerolang.md`](notes/zerolang.md) — ZeroLang (`zerolang.ai` / `vercel-labs/zerolang` v0.14.3) agent-written machine-code toolchain (x86-64, AArch64, Wasm32): May→Dec 2026 pivot, dual-decoder static verifier, `guest-exec` isolation, 94-bundle catalog, experimental SMT/Lean 4 prover, and live Linux `x86_64` trial.
- [`notes/agent-rewrite-to-wasm-assembly.md`](notes/agent-rewrite-to-wasm-assembly.md) — Feasibility of AI agents rewriting high-level modules into Wasm/assembly, rewrite strategies (Rust/C/Zig-to-Wasm, direct synthesis, superoptimization), and industry behavioral verification options (differential fuzzing, shadow traffic, symbolic/SMT, Alive2, SAW).
- [`notes/goose-lang.md`](notes/goose-lang.md) — The Goose programming language (`aardappel/goose`): heapless compiler-managed data stacks, inline layouts, two-mode enums, relative refs, benchmarks, and a deep dive into limitations (what is difficult vs. impossible).
- [`notes/blood-lang.md`](notes/blood-lang.md) — Blood (`blood-lang.org` / `anomalyco/blood` v0.0.19) overview, typed effects & verification, live Linux `x86_64` `fib` Wasm size measurements, LLVM 19 IR pipeline, and per-function relocatable machine-code dev backend.
- [`notes/jz.md`](notes/jz.md) — JZ / JavaScript Zero (`jz.js.org` / `dy/jz`) AOT JS-to-Wasm compiler: pipeline (`subscript` → `jzify` → type inference → `watr`), 4-layer memory management (bump alloc, `$__esc` arena/loop rewind, precise sliding compaction, `memory.fixed`) with JS/WAT examples, NaN-boxed closures & mutable cells, and multi-module composition.
- [`notes/compose-proto-wasm-ui.md`](notes/compose-proto-wasm-ui.md) — Driving and live-patching Android Jetpack Compose UIs from hand-written UI-thread Wasm/WAT using zero-parsing scan-and-index/append-only Protobuf messages via a native C/Rust host FFI.

## Skills

- [`skills/agy-notes`](skills/agy-notes/SKILL.md) — Save, update, and continuously push conversation notes or skills into `phucvin/agy-notes-01`.
  - Install globally: `cp -r skills/agy-notes ~/.gemini/config/skills/`
- [`skills/disk-cleanup`](skills/disk-cleanup/SKILL.md) — Read-only disk usage, cache, package, and clean git repo audit & safe cleanup workflow for Linux.
  - Install globally: `cp -r skills/disk-cleanup ~/.gemini/config/skills/`
- [`skills/puter-cli-login`](skills/puter-cli-login/SKILL.md) — Install, patch, and log in to Puter CLI (`puter-sh`) on headless/remote machines by printing the browser auth URL and replaying the loopback callback locally.
  - Install globally: `cp -r skills/puter-cli-login ~/.gemini/config/skills/`
- [`skills/agy-remote-control-keepalive`](skills/agy-remote-control-keepalive/SKILL.md) — Set up periodic keep-alive scheduling for `agy remote-control start` (systemd user timer, cron, container loop, or `/schedule`) with sleep/wake behavior guidance.
  - Install globally: `cp -r skills/agy-remote-control-keepalive ~/.gemini/config/skills/`
