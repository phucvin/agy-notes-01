# AGY Swarm Prompts for Research & Prototyping

*Date: 2026-11-29*

Example `/swarm` prompts designed for parallel research, competing prototypes, and quantitative verification in Antigravity (`agy`).

## Anatomy of a Good Research & Prototype Swarm Prompt

Give the swarm coordinator four concrete elements:

1. **Core problem & non-negotiable constraints** — frame the problem space without prescribing a pre-existing solution.
2. **Parallel research tracks** — prior art, design-space trade-offs, and failure modes.
3. **Competing or staged prototypes** — small, runnable spikes in isolated workspaces (`share`/`branch`) to test hypotheses with real code.
4. **Evaluation harness & deliverables** — benchmarks, adversarial/correctness tests, and a final recommendation memo.

---

## 8 Example Prompts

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

## Practical Tips

- **Explicitly request isolated workspaces for competing spikes:** Phrases like *"build 2 competing prototypes in separate workspaces"* nudge the coordinator to use `share`/`branch` workspaces so builders don't collide.
- **Always include an adversarial or quantitative verifier:** Dedicated benchmark, chaos, or golden-test tracks force architectural claims to be backed by runnable code.
- **Cap scope for faster iterations:** Add *"Keep each prototype under ~1,000 LOC and prioritize proving the core mechanism over polish"* for 15–30 minute runs.
