# Rust/Wasm Code Splitting & Lazy Function Loading (Custom Engine)

- **Date:** 2026-11-29
- **Context:** Options for code splitting and lazy-loading functions when compiling multiple interdependent Rust modules into a large WebAssembly binary, specifically when running **outside the browser with full control over the Wasm engine**.

## Why Controlling the Engine Changes Everything

In browsers, loading Wasm chunks is forced to be asynchronous (`fetch` + `WebAssembly.instantiateStreaming`), which forces lazy-loaded Rust functions behind `async` boundaries or JSPI/Asyncify. When you control the Wasm engine, your runtime can intercept calls **synchronously**, load or compile bytecode on demand, patch dispatch slots, and resume execution transparently—often with **zero changes to Rust code**.

---

## Option 1: Engine-Level Lazy Compilation (Per-Function On-Demand JIT)

**How it works:**
- Compile the entire Rust project into a single standard `.wasm` binary (normal `rustc` + LTO).
- On module load, the engine parses only headers, types, imports/exports, data segments, and the byte offsets of each function body in the `code` section—without compiling them.
- Every function's dispatch slot initially points to an **engine-owned compile-on-demand trampoline**.
- On the first call to function `N`, the trampoline reads function `N`'s bytecode (e.g., via `mmap` or `pread`), validates and compiles it, patches the function pointer / call site, and jumps into it.

**Pros:**
- 100% transparent to Rust—no macros, no `async` boundaries, no custom build pipeline.
- Preserves full cross-file LLVM optimizations, inlining, and LTO.
- Fast startup and low memory usage when only a subset of functions execute.

**Cons:**
- **No transfer/storage reduction by itself:** You still ship and store the full `.wasm` binary (unless paired with Option 2).
- **First-call latency spikes (tail-latency jitter):** Compiling on first invocation adds unpredictable pauses on hot paths when cold code is hit.
- **Requires a runtime compiler in the engine:** Not compatible with pure AOT-only deployments where the runtime has no JIT/compiler embedded (unless you lazily load precompiled native code pages instead).
- **Deferred validation errors:** Invalid bytecode in unexecuted functions is only caught when called, unless you still run a full validation pass upfront.
- **Concurrency & patching complexity:** Multithreaded engines need thread-safe lazy compilation (locks/atomic patching) and W^X / executable-memory management when emitting JIT code at runtime.
- **Less cross-function JIT optimization:** Compiling one function at a time limits runtime whole-module optimization (though LLVM already ran ahead of time).

---

## Option 2: Strip & Externalize Function Bodies (Demand-Paged Code Store)

**How it works:**
- Compile the Rust project normally into one `.wasm`.
- A post-build pass (e.g., using `wasmparser`) strips the `code` section bodies out into an indexed external store (per-function blobs, or clusters grouped by Rust module / call graph), leaving a tiny **skeleton `.wasm`** with types, globals, memory/data, tables, and exports.
- The engine loads the skeleton instantaneously and installs lazy-fetch trampolines for every function.
- On first call, the engine **synchronously** fetches the function blob (or its cluster) from disk/network/KV store, validates and compiles it, patches the dispatch slot, and executes it.
- Optional: Cold compiled functions can be **evicted/unloaded** under memory pressure by resetting their dispatch slot back to the trampoline.

**Pros:**
- Standard Rust build (no macros or `async`, full LTO/inlining before stripping).
- Minimizes both startup time *and* bytes read/transferred over disk or network.
- You control chunk granularity (per-function, per-module via `name`/DWARF sections, or per-call-graph cluster).
- Enables cold-code eviction and memory-bounded execution.

**Cons:**
- **Non-standard binary format & custom tooling:** Requires maintaining your own build-time stripper, manifest format, and engine loader; standard Wasm tools can't directly inspect or run the stripped artifacts.
- **Chatty I/O & fetch latency:** Fetching one tiny function at a time over a network or high-latency storage causes cascading stalls; requires smart **clustering/prefetching** (e.g., by call graph or module) to amortize round-trips.
- **Still a monolithic Rust build:** Changing one Rust file still requires relinking the full `.wasm` and regenerating the skeleton + blob store (no independent crate deployment).
- **Data/rodata isn't automatically split:** Large static tables, strings, or assets in Wasm `data` segments still live in the skeleton unless you also implement demand-paged linear memory.
- **Validation & integrity overhead:** You must ensure version/hash matching between the skeleton and external blobs (e.g., content-addressed hashes or signatures) to prevent mismatches or tampering.
- **Same runtime-compiler & patching caveats as Option 1:** Needs a JIT/loader in the engine, thread-safe patching, and careful handling of deferred validation errors.

---

## Option 3: `wasm-split` + Synchronous Engine Trampolines

**How it works:**
- Compile to one `.wasm`, then split it with Binaryen's `wasm-split` into a primary module + secondary `.wasm` chunks sharing one `Memory` and `Table`.
- Replace the browser-style trapping placeholders in `WebAssembly.Table` with a **synchronous host trampoline** (e.g., `__lazy_load(chunk_id, table_idx)`).
- On first call, the engine synchronously loads and instantiates `chunk_X.wasm` against the existing `Memory` and `Table` (patching all real functions in that chunk), then immediately tail-calls the target function.

**Pros:**
- Uses standard `.wasm` chunk files end-to-end; works with existing engines (Wasmtime, WAMR, etc.) with minimal engine surgery.
- Synchronous Rust calls work transparently without `async`.
- Loading a chunk pulls in a whole feature at once (good for amortizing I/O).

**Cons:**
- **Indirect call overhead:** Cross-chunk calls go through `WebAssembly.Table` (`call_indirect`), preventing direct calls and inlining across chunk boundaries.
- **Upfront split decisions:** You must choose split points (or collect runtime profiles) at build time; bad split boundaries can bloat the primary chunk or cause frequent cross-chunk loads.
- **Shared dependency gravity:** Shared crates (e.g., `serde`, `regex`, `core::fmt`) used by multiple chunks get pulled into the primary/shared chunk.
- **Toolchain coupling:** Relies on Binaryen's `wasm-split` (or a custom splitter) staying compatible with your `rustc`/`wasm-ld` output.

---

## Option 4: Wasm Dynamic Linking (`dylink.0` / PIC) with Custom Engine Linker

**How it works:**
- Compile Rust crates independently with `-C relocation-model=pic` and `wasm-ld --experimental-pic --shared`, emitting `dylink.0` metadata.
- Implement a lazy PLT/GOT-style dynamic linker in the engine: unresolved imports point to a lazy-bind trampoline that loads the target `.wasm` library on first call, runs relocations (`__wasm_apply_data_relocs`) and constructors (`__wasm_call_ctors`), patches the GOT/table, and jumps to the function.

**Pros:**
- True independent compilation, caching, and hot-swapping of individual Rust crates without relinking the whole app.
- Shared linear memory across modules.

**Cons:**
- **No cross-crate LTO or inlining:** Noticeable code-size and performance regression compared to monolithic builds.
- **Unstable Rust ABI:** All crates must be compiled with the exact same `rustc` version and flags unless boundaries are restricted to `extern "C"` or WIT interfaces.
- **PIC overhead:** Position-independent code adds extra indirection for globals, data addresses, and function pointers.
- **High engine complexity:** Requires implementing and maintaining a full dynamic linker (symbol resolution, memory/table allocation, relocations, init/fini ordering).

---

## Summary Comparison

| Option | Rust Code Changes | Build Unit | Reduces Transfer/Disk I/O? | Runtime Overhead | Primary Cons |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **1. Engine Lazy JIT** | None | Monolith | No | First-call compile pause | Full `.wasm` still shipped; requires JIT in engine; tail-latency jitter |
| **2. Stripped Code Store** | None | Monolith + stripper | Yes (per-fn or cluster) | First-call fetch + compile | Custom format/tooling; chatty I/O without clustering; full relink on edits |
| **3. `wasm-split` + Sync Trampoline** | None (or annotations) | Monolith + splitter | Yes (per-chunk) | `call_indirect` across chunks | Upfront split boundaries; shared deps stay in primary; Binaryen coupling |
| **4. PIC Dynamic Linking** | Crate/ABI boundaries | Per-crate | Yes (per-library) | PIC + GOT/PLT indirection | No cross-crate LTO; unstable Rust ABI; complex custom dynamic linker |

### Recommendation
- **Option 1** is the simplest starting point if the `.wasm` is already local and the main bottleneck is startup time or RAM.
- **Option 2** is the cleanest evolution of Option 1 if you also need to minimize network/disk reads or evict cold code—just group function blobs into **call-graph or module clusters** to avoid chatty per-function fetches.
