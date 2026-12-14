# AGY Swarm Prompts for Research & Prototyping

*Date: 2026-11-29 (updated 2026-12-14)*

Example `/swarm` prompts designed for parallel research, competing prototypes, and quantitative verification in Antigravity (`agy`).

## Anatomy of a Good Research & Prototype Swarm Prompt

Give the swarm coordinator four concrete elements:

1. **Core problem & non-negotiable constraints** — frame the problem space without prescribing a pre-existing solution.
2. **Parallel research tracks** — prior art, design-space trade-offs, and failure modes.
3. **Competing or staged prototypes** — small, runnable spikes in isolated workspaces (`share`/`branch`) to test hypotheses with real code.
4. **Evaluation harness & deliverables** — benchmarks, adversarial/correctness tests, and a final recommendation memo.

---

## 14 Example Prompts

### 1. Zero-Copy Multi-Module Wasm-Like VM for C/Rust (Clean-Slate `optrich-vm-03` Equivalent)

```text
/swarm Research and prototype a WebAssembly-inspired virtual machine that lets normal C, C++, and Rust modules compose at runtime with zero-copy shared memory—without putting a tracing garbage collector in the VM and without the serialization/copy overhead of the Wasm Component Model.

Constraints:
- Host memory safety is mandatory: buggy or out-of-bounds guest code must trap cleanly and never corrupt the host. (Guest-to-guest isolation is out of scope.)
- Normal C/Rust memory layouts (structs, unions, slices, memcpy, pointers) must work naturally without forcing users to rewrite idiomatic code.

How to organize the swarm:
1. Research track (parallel):
   - Survey the memory-model design space: shared linear memory vs. flat handle-indexed allocations vs. fat/capability pointers vs. WasmGC/Component Model. Analyze pointer representation, UAF/double-free trapping, and bounds-check cost.
   - Survey the compilation strategy: compiling standard wasm32 bytecode vs. lowering LLVM IR directly to a custom pointer/handle representation.
2. Prototype track (build 2 competing minimal prototypes in separate workspaces):
   - Prototype A: A minimal bytecode VM with flat handle-based allocations + a tiny compiler/lowering pass from LLVM IR (or C) that passes pointers across two modules with zero copies.
   - Prototype B: A linear-memory or fat-pointer alternative tested on the same workload.
3. Verification & Benchmark track:
   - Build a 2-module C + Rust interop test (e.g., producer allocates a struct/buffer, consumer mutates/filters it in place, plus negative tests verifying OOB and use-after-free trap cleanly).
   - Benchmark memory-access overhead and cross-module call latency for both approaches.

Deliverables:
- `docs/design-space.md` comparing architectures and trade-offs.
- Runnable prototypes with `make test` and `make bench`.
- A final recommendation on which memory model and compiler pipeline to carry forward, with concrete numbers.
```

---

### 2. Local-First Sync Engine (CRDT vs. Rebase-Log over SQLite)

```text
/swarm Research and prototype a local-first sync engine backed by SQLite for collaborative structured records (JSON-like documents / tables) that supports offline edits, sub-10ms local writes, and deterministic multi-device convergence.

How to organize the swarm:
1. Research track (parallel):
   - Compare state-based CRDTs, operation-based CRDTs (e.g., Automerge/Yjs/LWW-Element-Map), and server-sequenced rebase logs (e.g., Replicache/Linear-style).
   - Analyze storage amplification, tombstone compaction, schema migrations, and conflict semantics for nested maps and ordered lists.
2. Prototype track (parallel):
   - Prototype A: Hybrid Logical Clock (HLC) + column-level LWW CRDT sync over SQLite.
   - Prototype B: Client mutation log + server-authoritative rebase/confirmation loop over SQLite.
3. Verification & Chaos track:
   - Build a deterministic multi-client simulator that drops, reorders, and duplicates sync packets while 5 simulated devices edit offline and reconnect.
   - Measure convergence correctness, SQLite DB size growth after 50k edits, and local write p99 latency.

Deliverables:
- Comparison report with storage/latency tables and failure modes.
- Runnable prototypes + chaos test suite verifying 100% convergence across 100 random seeds.
```

---

### 3. Zero-Copy Columnar Query Engine for Raw NDJSON Logs

```text
/swarm Research and prototype a fast CLI query engine that runs filter + group-by + aggregation queries directly over multi-gigabyte raw NDJSON log files without a pre-ingestion step, targeting >1 GB/s scan throughput on a single machine.

How to organize the swarm:
1. Research track (parallel):
   - Investigate structural indexing (simdjson-style tape/bitmask parsing), lazy field extraction, and speculative schema inference for semi-structured JSON.
   - Compare execution models: vectorized columnar batches vs. compiled/specialized filter pipelines vs. mmap + parallel chunk scanning.
2. Prototype track (parallel):
   - Prototype A: Parallel mmap chunker + SIMD/fast structural scan that only parses referenced JSON keys into columnar batches, then runs vectorized aggregations.
   - Prototype B: Streaming row-oriented parser with early-exit predicate pushdown on raw byte slices before full JSON decoding.
3. Benchmark track:
   - Generate a 1 GB realistic NDJSON dataset (nested fields, varying schemas, high- and low-selectivity queries).
   - Benchmark throughput (MB/s), peak RSS, and query latency against `jq` and `duckdb` (if installed) across 5 representative queries.

Deliverables:
- Architecture & bottleneck analysis (`docs/analysis.md`).
- Both runnable prototypes + reproducible benchmark harness and results table.
```

---

### 4. Deterministic Simulation Testing (DST) Harness for Distributed Systems

```text
/swarm Research and prototype a FoundationDB/TigerBeetle-style Deterministic Simulation Testing (DST) framework in Rust (or Go) that runs a multi-node networked service inside a single-threaded, seed-controlled event loop with fault injection.

Core goal: Given any 64-bit seed, a failing distributed test must reproduce the exact interleaving of timers, packets, disk flushes, and node crashes 100% of the time.

How to organize the swarm:
1. Research track:
   - Study how DST engines abstract time, PRNG, networking, and durable storage (fsync reordering, partial writes, crash recovery) without making production service code unreadable.
   - Identify common sources of non-determinism (HashMap iteration order, threads, wall-clock calls, OS allocators) and mitigation patterns.
2. Prototype track:
   - Build the core deterministic runtime (virtual clock, seeded RNG, simulated network with partitions/jitter/packet loss, simulated crashable disk).
   - Implement a small stateful distributed protocol on top of it (e.g., a 3-node primary-backup or Raft-lite replicated key-value store) with 2 intentional subtle bugs hidden in a test branch.
3. Verification track:
   - Write linearizability / invariant checkers and a seed fuzzer that runs 1,000 simulated hours in seconds.
   - Verify: (a) the fuzzer finds the planted bugs automatically, (b) re-running the failing seed reproduces the exact trace, and (c) fixing the bugs yields 0 invariant violations across 5,000 seeds.

Deliverables:
- Design doc on deterministic runtime ergonomics and pitfalls.
- Runnable DST framework, example replicated KV service, and fuzzer/reproducer CLI.
```

---

### 5. Sub-Millisecond Sandboxed Plugin Runtime for Untrusted User Code

```text
/swarm Research and prototype a multi-tenant sandbox for running untrusted user-submitted functions (e.g., HTTP request transformers / webhook handlers) with <2ms cold start, <5MB memory overhead per isolate, and strict CPU/memory/syscall limits.

How to organize the swarm:
1. Research track (parallel):
   - Compare isolation backends on Linux: Wasm (Wasmtime/Wasmi), embedded JS (QuickJS/V8 isolates), Linux namespaces + seccomp-bpf, and eBPF/uBPF.
   - Evaluate cold-start latency, snapshot/restore tricks, host-call boundary overhead, and escape surface for each.
2. Prototype track (build 2 working sandboxes in parallel):
   - Prototype A: Wasm-based isolate runner with fuel-based CPU metering, memory caps, and pre-initialized instance pooling/snapshotting.
   - Prototype B: QuickJS (or seccomp+fork-server) isolate runner with equivalent resource limits and host-API bindings.
3. Security & Benchmark track:
   - Write an adversarial guest suite (infinite loops, allocation bombs, forbidden syscalls/file access, stack overflow) and verify clean termination without crashing the host.
   - Benchmark cold start, warm invocation latency, host-call throughput, and memory per 100 concurrent isolates.

Deliverables:
- Security & performance comparison matrix.
- Both runnable prototypes + adversarial test suite + benchmark report.
```

---

### 6. Content-Addressed Incremental Build System with Automatic Dependency Tracing

```text
/swarm Research and prototype a lightweight, Bazel/Nix-inspired build tool that caches build steps by content hash and automatically discovers undeclared file dependencies (so incremental builds stay hermetic without verbose manual dependency lists).

How to organize the swarm:
1. Research track (parallel):
   - Compare dependency-discovery mechanisms on Linux: `ptrace`/`seccomp` syscall interception, `LD_PRELOAD` interposition, FUSE virtual filesystem, and Linux mount namespaces/overlayfs.
   - Compare CAS (content-addressed storage) layouts, early-cutoff rebuild algorithms (Build Systems à la Carte / Adapton / Salsa), and remote-cache protocol simplicity.
2. Prototype track (parallel):
   - Prototype A: Minimal DAG build runner + local CAS + `LD_PRELOAD` (or `strace`/ptrace) file-access tracer that records exact read/write sets and detects undeclared reads.
   - Prototype B: Pure explicit-manifest CAS runner with early-cutoff hashing (skips downstream rebuilds when an output's content hash is unchanged).
3. Verification & Benchmark track:
   - Test both on a synthetic 200-file C/C++ project (including generated headers and intentional undeclared-dependency traps).
   - Measure clean build overhead, no-op rebuild time, single-file edit rebuild time, and cache-hit correctness.

Deliverables:
- Trade-off memo on tracing overhead vs. hermeticity guarantees.
- Runnable prototypes + test corpus + rebuild benchmark table.
```

---

### 7. Hybrid Local Code Search Engine (<50ms over 500k LOC, No GPU)

```text
/swarm Research and prototype a local CLI code search engine that combines exact/regex search, AST-aware structural queries, and lightweight semantic ranking—targeting <50ms query latency and <500MB RAM on a 500k-LOC repository on CPU only.

How to organize the swarm:
1. Research track (parallel):
   - Investigate trigram inverted indexes (Zoekt/Google Code Search style), tree-sitter symbol/scope extraction, and CPU-friendly lexical/semantic scoring (BM25F over identifier-split tokens vs. quantized tiny embeddings / hashing tricks).
   - Study incremental index updates on file save (<100ms re-index per file).
2. Prototype track (parallel):
   - Prototype A: Trigram index + tree-sitter symbol boost + BM25F over CamelCase/snake_case-split identifiers.
   - Prototype B: Hybrid BM25 + lightweight local dense/sparse vector reranker (e.g., ONNX quantized mini-model or character n-gram TF-IDF SVD) over the top-100 lexical candidates.
3. Evaluation track:
   - Build a 40-query evaluation set on an open-source codebase (mixing exact symbol lookups, conceptual "where is X handled?" queries, and cross-file caller queries) with expected target files.
   - Measure MRR@5, Recall@10, index build time, index disk size, and p95 query latency.

Deliverables:
- Evaluation report comparing retrieval quality vs. indexing/query cost.
- Both runnable prototypes + query evaluation harness.
```

---

### 8. Rust/Wasm Code Splitting & Demand-Paged Lazy Loading on a Custom Wasmi Engine

```text
/swarm Research and prototype transparent code splitting and demand-paged lazy function loading for large Rust-compiled WebAssembly binaries by customizing the Wasmi engine (Rust), with zero changes or `async` boundaries required in the guest Rust code.

Constraints:
- Guest Rust code must compile normally (`rustc` + LTO) without manual split macros, `async` wrappers, or JSPI/Asyncify.
- When only a small subset of a large `.wasm` executes, the runtime must avoid reading, validating, or compiling unexecuted function bodies—and support bounding compiled-code memory.

How to organize the swarm:
1. Research track (parallel):
   - Deep-dive into Wasmi's `CompilationMode::Lazy` internals: how `wasmparser` records function byte slices, where uncompiled bodies live in `CodeMap` / `EngineFunc`, how first-call lazy translation is triggered and patched, and what it takes to safely evict/re-arm cold compiled functions.
   - Analyze splitting & clustering strategies: per-function blob store vs. call-graph / Rust-module clusters (via `name`/DWARF sections), content-addressed integrity hashing, and how to handle `wasm-split` + synchronous host trampolines as an alternative.
2. Prototype track (build 2 competing prototypes in separate workspaces):
   - Prototype A (Custom Wasmi + Stripped Demand-Paged Code Store): Build a `wasmparser`/`wasm-encoder` post-build stripper that extracts `code` section bodies into an indexed/clustered external blob store (leaving a tiny skeleton `.wasm`), and customize Wasmi's lazy-translation path to synchronously fetch function blobs/clusters on first call, validate + compile them on demand, and optionally evict cold functions under a configurable memory cap.
   - Prototype B (`wasm-split` + Synchronous Wasmi Trampolines, plus stock Wasmi `CompilationMode::Lazy` baseline): Split the same `.wasm` with Binaryen's `wasm-split` (or a minimal splitter) and wire synchronous host trampolines in Wasmi to load chunks into shared `Memory`/`Table` on first call.
3. Verification & Benchmark track:
   - Build a multi-feature Rust-to-Wasm benchmark app (e.g., 4–5 distinct feature modules like JSON, regex, hashing, compression, markdown) compiling to a multi-MB `.wasm`, where each invocation only exercises one feature.
   - Verify identical output across stock Wasmi (eager & lazy), Prototype A (including under forced cold-function eviction + re-fetch), and Prototype B.
   - Benchmark startup latency, total bytes read from disk/store, peak RSS, first-call latency, I/O fetch count (per-function vs. clustered), and steady-state execution overhead.

Deliverables:
- `docs/wasmi-code-splitting-design.md` documenting Wasmi's lazy internals, clustering trade-offs, and eviction design.
- Runnable stripper CLI, customized Wasmi fork/crates, and multi-feature Rust guest benchmark suite.
- Quantitative comparison table and recommendation on when to use stripped demand-paged code stores vs. `wasm-split` vs. stock `CompilationMode::Lazy`.
```

---

### 9. JIT-Less TypeScript Execution: Register Bytecode + C11 AOT vs. Typed Native + Checked-Dynamic Runtime

```text
/swarm Research and prototype a JIT-less execution engine for a practical TypeScript subset (numbers, strings, arrays, records/objects, closures, plus dynamic `unknown`/JSON data) that delivers fast cold start, tiny binaries, and App Store / iOS compliance (no W^X JIT).

Constraints:
- Strictly zero JIT at runtime (no runtime machine-code generation).
- Must handle both statically typed hot loops and untyped/dynamic JSON objects cleanly, with exact JavaScript/IEEE-754 numeric semantics where observable.
- Must expose a zero-JSON-serialization host ↔ TS interop boundary (e.g., columnar/row buffer view) for passing 10,000+ structured records from Rust.

How to organize the swarm:
1. Research track (parallel):
   - Compare register-based NaN-boxed bytecode VMs with C11 AOT lowering and fuel-chunked loop versioning (Ibex style) vs. type-directed AOT compilers that emit unboxed native structs alongside a refcounted checked-dynamic fallback tier (scriptc `ScrDyn` style).
   - Analyze memory management trade-offs for JIT-less TS: moving generational GC with safepoint register spilling vs. reference counting + arena/lifetime regions, and zero-copy Rust ↔ TS FFI seam layouts.
2. Prototype track (build 2 competing minimal prototypes in separate workspaces):
   - Prototype A (Register Bytecode + C11 AOT): Compile a TS subset into compact register bytecode with numeric loop guards and an interpreter, plus a bytecode-to-C11 AOT backend (compiled with Clang `-O3`) and a zero-copy Rust row-buffer seam.
   - Prototype B (Typed IR → Native + Checked-Dynamic Tier): Lower the same TS subset via a typed IR into unboxed C11/LLVM structs for statically typed code and a tagged `DynVal` native runtime (with schema-checked casts) for `unknown`/JSON values, with zero embedded VM.
3. Verification & Benchmark track:
   - Run differential parity tests against Node.js across numeric loops, closures, object mutations, dynamic JSON parsing, and type-mismatch errors.
   - Benchmark cold-start latency, stripped binary size, peak RSS, numeric loop throughput, dynamic property access speed, and 10k-record Rust ↔ TS transfer latency.

Deliverables:
- `docs/jitless-ts-architecture.md` comparing bytecode+C11 AOT vs. typed native+checked-dynamic trade-offs.
- Both runnable prototypes, differential test suite, and benchmark report.
```

---

### 10. Lifetime-Free Systems Language Frontend: Second-Class Borrows, Capability Budgets & Built-In SMT Proofs

```text
/swarm Research and prototype a minimal compiled systems language (compiling to C11 or Wasm) that provides memory safety without garbage collection and without Rust-style `'a` lifetime annotations, paired with compile-time capability budgets and built-in SMT verification of `law`/`requires`/`ensures` contracts.

Constraints:
- No tracing GC and no user-written lifetime parameters (`'a`). Safety must come from second-class borrows (borrows can be passed down the call stack, never stored in structs or returned) combined with owned values, arenas, or handle indices.
- Verification failures must return concrete counterexamples (inputs that violate a `law`) rather than opaque errors, and capability budgets (`unsafe`, `Fs`, `Net`, `noalloc`) must be enforced transitively across module imports.

How to organize the swarm:
1. Research track (parallel):
   - Study second-class borrow checking (aliasing XOR mutability without lifetime inference, `Cell`/single-task interior mutability, linear values) and where idioms like stateful callbacks or graphs require arenas/handles/explicit state pairs.
   - Survey lightweight formal verification pipelines: lowering integer/bit-vector/bounds `law`s to SMT-LIB2 (Z3/Bitwuzla), handling overflow/checked arithmetic, and isolating `unsafe`/`extern` shims behind capability manifests.
2. Prototype track (build 2 competing or complementary spikes in separate workspaces):
   - Prototype A (Borrow + Capability Checker + C11/Wasm Emitter): Implement a small typed language with `val`/`var`, second-class `&T`/`&mut T` borrows, arena allocation, transitive capability/effect checking (`noalloc`, `unsafe`), and C11 codegen.
   - Prototype B (Built-In `law`/`proof` SMT Verifier): Lower function bodies and `law` specifications from the same AST into SMT-LIB2 bit-vector queries, invoke Z3 (or an embedded solver), emit verification receipts on success, and format minimal counterexamples on failure.
3. Verification & Benchmark track:
   - Author 5 realistic systems kernels (LEB128 decoder, Wasm linear-memory bounds checker, fixed-point ledger transfer with conservation-of-money `law`, constant-time byte compare, and a ring buffer) plus negative tests for aliasing violations, escaped borrows, undeclared capabilities, and subtly buggy `law`s.
   - Measure type/borrow-check latency, SMT proof time per function, counterexample clarity, and generated C11 runtime overhead vs. hand-written C.

Deliverables:
- `docs/lifetime-free-verification-design.md` documenting ergonomic limits of second-class borrows and SMT proof boundaries.
- Runnable compiler/verifier CLI, kernel suite, and negative test results.
```

---

### 11. Zero-LLVM Fast Codegen Backend: Single-Pass Baseline vs. Lightweight SSA with Content-Addressed Unit Cache

```text
/swarm Research and prototype a zero-LLVM native codegen backend (targeting Linux x86-64 or ARM64, plus optional Wasm) paired with a BLAKE3 content-addressed compilation unit store—aiming for >5x faster cold compile times than LLVM `-O3` while staying within 1.5x–2x of LLVM runtime performance.

Constraints:
- Zero LLVM dependencies in the compiler binary.
- Must emit valid, runnable native object files / executables (ELF) or JIT-executable code buffers from a shared typed SSA/MIR input format.
- Content-addressed store must safely reuse compiled units across clean rebuilds and separate build directories when inputs and flags match.

How to organize the swarm:
1. Research track (parallel):
   - Compare fast non-LLVM codegen architectures: single-pass stack/template emission (Copy-and-Patch / TPDE / baseline JIT style) vs. lightweight SSA with linear-scan register allocation and minimal peephole/constant-folding passes (Cranelift / Forge style).
   - Design a hermetic BLAKE3 unit-cache key schema (IR hash, target triple, ABI/opt flags, inline dependency digests) and compare reflink/hardlink vs. copy materialization.
2. Prototype track (build 2 competing codegen backends in separate workspaces):
   - Prototype A (Single-Pass / Copy-and-Patch Backend): Emit native machine code in a single linear pass over the MIR with fast greedy register assignment and a tiny ELF object writer.
   - Prototype B (Lightweight SSA + Linear-Scan Backend): Run basic constant folding, dead-code elimination, and linear-scan register allocation before emitting native machine code, backed by a shared BLAKE3 unit store.
3. Verification & Benchmark track:
   - Build a 6-program MIR benchmark suite (Sieve of Eratosthenes, recursive `fib`, matrix multiply, SHA-256 / CRC32, JSON tokenizer, quicksort) and verify bit-for-bit output parity against Clang/LLVM `-O3`.
   - Measure compile throughput (IR functions/sec & ms), cache-hit rebuild time after clean, emitted code size, and runtime speed ratio vs. LLVM `-O0` and `-O3`.

Deliverables:
- `docs/zero-llvm-codegen-tradeoffs.md` analyzing compile-time vs. runtime Pareto frontier.
- Both runnable backends, shared MIR test suite, BLAKE3 unit store, and benchmark comparison table.
```

---

### 12. Stock-Wasm Multi-Module Zero-Copy Composition: Host-Controlled Linear Allocation (HCA) + `dylink.0` PIC

```text
/swarm Research and prototype zero-copy multi-module composition in stock WebAssembly (standard `wasm32` engines like Wasmtime or Wasmi—no custom Wasm opcodes) using Host-Controlled Allocation (HCA) and `dylink.0` position-independent code (PIC) side modules over a single shared linear memory.

Constraints:
- Guest C and Rust modules must compile with stock `clang`/`rustc` + `wasm-ld` and execute on an unmodified stock Wasm runtime.
- Independently compiled modules must share pointers and mutate buffers in place with zero copies, without colliding on `.data`/`.rodata` static addresses, shadow stacks (`__stack_pointer`), or indirect function tables (`__indirect_function_table`).

How to organize the swarm:
1. Research track (parallel):
   - Analyze `dylink.0` PIC relocation mechanics (`__memory_base`, `__table_base`, `__wasm_apply_data_relocs`, shared `__stack_pointer`), out-of-band host allocator metadata (detecting double-free/invalid-free, per-module quotas), and OS-level memory reclamation (`madvise(MADV_DONTNEED)` on freed 64 KiB ranges).
   - Quantify the Wasm → Host FFI allocation tax and design mitigation strategies (e.g., tiny guest-side size-class/bump cache that batches host slab requests vs. direct host `alloc`/`free` imports).
2. Prototype track (build 2 competing prototypes in separate workspaces):
   - Prototype A (Direct Host-Controlled Allocator + PIC Loader): Build a Rust Wasmtime/Wasmi loader that parses `dylink.0` sections, relocates `.data` and function tables for multiple C + Rust PIC modules into one shared linear memory, and wires `env.alloc`/`free`/`realloc` directly to an out-of-band host allocator with per-module tracking and `madvise` reclamation.
   - Prototype B (Batched Slab HCA + Guest Bump Cache): Keep host-owned slab allocation and quotas, but add a minimal guest-side slab/bump cache to amortize Wasm → Host FFI crossings, plus a baseline comparison against standard per-module `dlmalloc` + copy-based serialization.
3. Verification & Benchmark track:
   - Build a 3-module C + Rust pipeline (producer allocates nested structs/slices, transformer mutates and reallocs in place, consumer hashes/aggregates) plus negative tests (double-free, invalid-free, per-module quota exhaustion, cross-module function pointer callbacks).
   - Benchmark small-object allocation throughput (1M alloc/free ops), cross-module zero-copy vs. copy-bridge latency, peak RSS before/after freeing a 64 MB buffer, and `.wasm` binary size.

Deliverables:
- `docs/hca-pic-composition.md` detailing relocation invariants, safety gaps vs. segmented memory, and reclamation behavior.
- Runnable PIC loader, C/Rust guest modules, negative safety tests, and benchmark report.
```

---

### 13. Zero-VDOM Cross-Platform Native UI Core: Fine-Grained Signals vs. Batched Tree Diffing over Taffy + Sync Mutation Seam

```text
/swarm Research and prototype the core runtime architecture of a cross-platform native UI framework (rendering to real native/TUI/DOM host views rather than a custom canvas) that eliminates virtual DOM diffing and async serialization bridges, while supporting safe, signed OTA / Server-Driven UI (SDUI) updates.

Constraints:
- Layout must be computed by a shared Flexbox/Grid engine (e.g., Taffy/Yoga) with incremental dirty-node propagation.
- All UI mutations from app logic to the host view tree must cross a single synchronous, flat binary mutation buffer per frame (zero JSON bridge, zero thread hops).
- Must support dynamic/OTA UI bundles with capability sandboxing and automatic rollback on malformed or crashing updates.

How to organize the swarm:
1. Research track (parallel):
   - Compare Solid-style compiled fine-grained reactive signal graphs (Native Shell / NSH style: components run once, signals emit targeted property patches directly) vs. Flutter/DartNative-style single-tree widget reconciliation (diffing lightweight widget trees into batched frame mutations).
   - Compare OTA / SDUI delivery formats: declarative binary UI trees (Protobuf/FlatBuffers) + expression evaluator vs. sandboxed bytecode (QuickJS/Wasm/tiny register VM) with capability manifests and atomic rollback.
2. Prototype track (build 2 competing UI core prototypes in separate workspaces):
   - Prototype A (Fine-Grained Signal Graph + Taffy + Flat Mutation Buffer): Build a reactive signal runtime + Taffy layout integration that writes compact binary view-mutation opcodes (`Create`, `SetProp`, `InsertChild`, `Remove`, `SetLayout`) per frame into a host-readable buffer, driving two thin backends (e.g., terminal/TUI and headless DOM/snapshot verifier).
   - Prototype B (Single-Tree Widget Reconciler + Taffy + Declarative SDUI Patcher): Build a declarative widget reconciler emitting the exact same binary mutation buffer, plus a signed binary SDUI bundle loader with schema validation and rollback.
3. Verification & Benchmark track:
   - Implement 3 stress scenarios on both prototypes: (1) 10,000-row virtualized list scroll + single-row update, (2) 1,000-node deep form with rapid keystroke state changes, and (3) OTA bundle hot-swap including a deliberately broken/unauthorized bundle that must roll back cleanly.
   - Measure per-frame mutation count, layout + reconcile p99 latency (µs), mutation buffer bytes per frame, memory footprint, and OTA swap/rollback latency.

Deliverables:
- `docs/native-ui-core-tradeoffs.md` comparing reactive signals vs. tree diffing and SDUI vs. bytecode OTA.
- Both runnable prototypes, shared binary mutation protocol spec, dual-backend test harness, and frame-time benchmarks.
```

---

### 14. Clean-Slate TS/JS-to-Wasm AOT Compiler with Shared-Heap On-Demand Module Loading (`test262`-Backed)

```text
/swarm Research and prototype a from-scratch TypeScript/JavaScript-to-WebAssembly AOT compiler and shared-heap runtime where independently compiled guest `.wasm` modules can load on demand and interoperate seamlessly in the same live JS heap/realm—starting with a focused core language subset verified against `tc39/test262` and architected to grow feature and standard-library coverage cleanly over time.

Constraints:
- Guest TS/JS code must compile AOT directly to WebAssembly instructions (not by embedding a JS interpreter inside Wasm), keeping guest `.wasm` modules tiny (kilobytes) by importing a single shared runtime instance.
- Separately compiled modules must share one live heap/realm with zero serialization: objects, arrays, strings, closures, class instances (`instanceof`), and thrown exceptions must cross module boundaries natively, and modules must support lazy on-demand loading and safe unloading/reclamation.
- Conformance is verified against the official `tc39/test262` suite for every supported feature tier (starting small in strict mode, with an explicit manifest and clean extension points for adding language features and built-in libraries incrementally).

How to organize the swarm:
1. Research track (parallel):
   - Survey value representations and shared-heap ABIs for multi-module Wasm: 64-bit NaN-boxing over shared linear memory (with a shadow stack for GC roots and a shared `funcref` table for cross-module closures) vs. WasmGC managed structs/arrays; analyze per-module string/constant literal pooling (load-time relocation vs. runtime interning) and safe module unloading when heap references outlive an unloaded module.
   - Design a staged `test262` feature & stdlib roadmap (e.g., Tier 0: strict-mode expressions, control flow, numbers/strings, objects/arrays, closures, `try/catch`; Tier 1: classes/prototypes, ES `import`/`export` linking, iterators; Tier 2: `Promise`/`async`–`await`, `Map`/`Set`, `JSON`, `RegExp`, `TypedArray`) plus a clean runtime/compiler ABI that avoids breaking compiled guest modules as tiers expand.
2. Prototype track (build 2 competing minimal prototypes in separate workspaces):
   - Prototype A (Shared Linear-Memory Runtime + NaN-Boxed AOT Wasm Emitter): Build a freestanding shared runtime `.wasm` (linear-memory GC, value/object/array/string/closure primitives, module registry, and dynamic loader hooks), a from-scratch TS/JS-to-Wasm compiler targeting Tier 0 + ES module `import`/`export`, and a host loader supporting lazy on-demand module loading and unloading.
   - Prototype B (Alternative ABI Spike — WasmGC or Unboxed-Fast-Path + Relocatable Literals): Implement the same Tier 0 + multi-module workload using either WasmGC host-collected objects or load-time literal-pool relocation with unboxed `f64`/`i32` numeric fast paths, to compare guest `.wasm` size, GC complexity, and call-boundary cost.
3. Verification & Benchmark track:
   - Build an automated `tc39/test262` runner filtered to the implemented feature manifest (reporting exact pass/fail counts and gating regressions) alongside a multi-module shared-heap integration suite: separately compiled library + 2 app modules sharing live state, cross-module closures (`Array.prototype.map`), re-entrant calls, cross-module `try/catch` and `instanceof`, guest-initiated on-demand module loading, and 20 sequential load/unload cycles under GC stress.
   - Benchmark guest `.wasm` size (raw & gzipped), shared runtime `.wasm` size, numeric compute (`fib`, sieve) vs. Node.js V8, and cross-module call / shared-object mutation overhead.

Deliverables:
- `docs/shared-heap-ts-wasm-design.md` covering value/heap ABI trade-offs, module linking/unloading lifecycle, and the incremental `test262` expansion roadmap.
- Runnable from-scratch compiler, shared runtime `.wasm`, on-demand host loader, and multi-module test suite.
- `test262` conformance report for the initial subset + size and performance benchmark comparison table.
```

---

## Practical Tips

- **Explicitly request isolated workspaces for competing spikes:** Phrases like *"build 2 competing prototypes in separate workspaces"* nudge the coordinator to use `share`/`branch` workspaces so builders don't collide.
- **Always include an adversarial or quantitative verifier:** Dedicated benchmark, chaos, or golden-test tracks force architectural claims to be backed by runnable code.
- **Cap scope for faster iterations:** Add *"Keep each prototype under ~1,000 LOC and prioritize proving the core mechanism over polish"* for 15–30 minute runs.
