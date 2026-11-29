# Code Splitting vs. `optrich-vm-03` (Segmented Memory) for Runtime Composition, Lazy Loading, and Caching

- **Date:** 2026-11-29
- **Context:** Comparing WebAssembly code-splitting approaches—specifically the four custom-engine options in [`notes/rust-wasm-code-splitting.md`](rust-wasm-code-splitting.md)—against `optrich-vm-03`'s segmented memory model for three combined goals:
  1. **Runtime composition** (open-world, independent compilation & upgrades, zero-copy sharing)
  2. **Lazy loading of modules/functions over the wire**
  3. **Caching unchanged modules/functions** across builds and deploys

---

## 1. Approaches Compared

1. **Option 1 — Engine-Level Lazy JIT** *(monolithic `.wasm`, compile functions on first call)*
2. **Option 2 — Stripped Code Store / Demand-Paged Functions** *(monolithic `.wasm` stripped into a skeleton + external per-function/cluster blobs, fetched synchronously on first call)*
3. **Option 3 — `wasm-split` + Synchronous Engine Trampolines** *(monolithic `.wasm` split into primary + deferred chunks over a shared `Memory` and `Table`)*
4. **Option 4 — `dylink.0` / PIC Dynamic Linking** *(independently compiled `-C relocation-model=pic` `.wasm` libraries sharing one linear memory via `__memory_base`, `__table_base`, and GOT/PLT)*
5. **`optrich-vm-03` (Segmented Memory)** *(no single linear address space; every allocation, stack frame, and static `(data ...)` block is a discrete segment in a shared `MemoryStore` addressed by a 4-byte `handle` or packed 64-bit `(handle << 32) | off` pointer, with modules linked dynamically by `(module, symbol)` name)*

---

## 2. Side-by-Side Comparison

| Approach | Runtime Composition (Open-World) | Lazy Load Over the Wire | Caching Unchanged Modules / Functions | Static Data (`.rodata`/`.data`) | Zero-Copy Sharing & Memory Safety | Engine & Toolchain Cost |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Opt 1: Engine Lazy JIT** | No (monolith) | **No** (ships full `.wasm`) | **Poor** (single monolithic hash) | All upfront | Flat linear memory (no cross-module bounds) | Low (built into Wasmi/V8; easy in WAMR) |
| **Opt 2: Stripped Code Store** | No (monolith + stripper) | **Yes — function or cluster level** (sync trampoline + eviction) | **Fragile / Poor across builds** (relink shifts offsets/indices) | Stuck in upfront skeleton unless memory is also demand-paged | Flat linear memory | Medium (custom stripper + manifest + engine hook) |
| **Opt 3: `wasm-split` + Sync Trampoline** | No (monolith + splitter) | **Yes — chunk level** (sync host trampoline) | **Poor across builds** (relink shifts memory/table layout) | Shared linear memory | Flat linear memory | Low–Medium (Binaryen `wasm-split` + table trampoline) |
| **Opt 4: `dylink.0` / PIC Dynamic Linking** | **Yes** (per-crate `.wasm`) | **Yes — module level** (lazy PLT/GOT trampoline) | **Good** (unchanged crates keep their hash) | Per-module (relocated via `__memory_base`) | Flat linear memory + shared allocator; no per-module isolation | High (PIC/GOT + full custom dynamic linker in engine) |
| **`optrich-vm-03` (Segmented Memory)** | **Yes** (multi-language C/C++/Rust, zero-copy) | **Yes — module level** (sync lazy-instantiate trampoline in `Runtime`) | **Excellent** (independent `.wasm` + stateless `<leaf>~<hash>` symbols) | Per-module (`(data ...)` → fresh `MemoryStore` segment, zero relocation) | Shared `MemoryStore` *is* allocator; per-segment bounds + UAF/double-free traps | Custom VM + `llvm2wat` backend; slower per-access memory |

---

## 3. Deep Dive on the Three Goals

### A. Caching Unchanged Modules / Functions
- **Why Options 1–3 bust caches across builds:** Even in **Option 2 (Stripped Code Store)** where individual function blobs can be content-addressed, the binary still comes from a **monolithic `rustc` + `wasm-ld` + LTO link**. Editing one file shifts linear-memory data addresses (`i32.const <data_addr>`), function indices (`call $N`), table slots, and LTO inlining decisions inside *unrelated* functions—causing unchanged functions to emit different bytecode and miss cache.
- **Why `optrich-vm-03` caches cleanly:** Each module's static data lives in its own `MemoryStore` segment (`mem.data $name`), and cross-module imports/exports resolve by stable symbol names using stateless `<leaf>~<hash>` shortening (not whole-graph sequential IDs). Neither memory addresses nor function indices leak across module boundaries, so updating one module leaves all unchanged `.wasm` modules byte-for-byte identical. *(Note: `optrich-vm-03`'s optional closed-world `--minify-dir` mode trades away this cache stability for slightly smaller bundles.)*
- **Option 4 (`dylink.0` / PIC)** also preserves unchanged module hashes across deploys, unless a shared allocator/libc/main-module ABI changes.

### B. Lazy Loading Over the Wire
- **Synchronous vs. asynchronous loading:** In browsers, standard Wasm forces `async` boundaries or JSPI/Asyncify for network fetches. In a **custom engine** (both `rust-wasm-code-splitting.md` and `optrich-vm-03`), the runtime can intercept calls **synchronously**, fetch and instantiate/compile over the wire, patch the dispatch slot, and resume execution transparently.
- **Granularity:**
  - **Option 2** excels at **automatic function-level / call-graph-cluster lazy loading** and cold-code eviction without refactoring Rust crates, though static `.rodata`/tables stay in the upfront skeleton.
  - **Option 4** and **`optrich-vm-03`** are naturally **module-level**. In `optrich-vm-03`, lazy instantiation requires zero relocation math: fetch `foo.wasm`, allocate fresh `MemoryStore` segments for its `(data ...)` blocks, register its exports in `Runtime`, and bind imports by name.

### C. Runtime Composition & Zero-Copy Sharing
- **Options 1–3 are closed-world:** They optimize startup/transfer of a single monolith, but cannot load independently built plugins or upgrade one module without relinking the entire app.
- **The real head-to-head is Option 4 (`dylink.0` PIC) vs. `optrich-vm-03`:**
  - **Option 4** keeps standard Wasm engines (WAMR/Wasmi/Wasmtime) and fast guard-paged linear memory, but requires `-C relocation-model=pic`, GOT/PLT indirection, `__memory_base`/`__table_base` carving, `__wasm_apply_data_relocs`, `__wasm_call_ctors`, a single shared allocator/stack convention, and offers no bounds protection between modules' static data.
  - **`optrich-vm-03`** eliminates the PIC/relocation/shared-allocator machinery: `MemoryStore` *is* the shared allocator, pointers (`(handle, off)` / packed 64-bit `ptr`) cross C/C++/Rust module boundaries zero-copy, and every access is bounds- and liveness-checked per segment (100% host-safe). The tradeoff is per-access handle-table lookup overhead and maintaining a custom VM/`llvm2wat` pipeline.
  - *Shared Rust caveat:* Both Option 4 and `optrich-vm-03` still face Rust's unstable native ABI across `rustc` versions unless module boundaries use `extern "C"` or a stable ABI/vtable convention.

---

## 4. Combining Both Approaches

Because you control the runtime in `optrich-vm-03` as well, the designs are **composable**:
- Use **`optrich-vm-03`'s segmented memory + stateless named linking** at the **module boundary** for true open-world runtime composition, zero-copy multi-language sharing, and stable module-level caching.
- Apply **`rust-wasm-code-splitting.md`'s synchronous trampoline / Option 2 pattern** *inside* `optrich-vm-03`'s `Runtime`—lazy-instantiating unlinked modules on first call, or stripping and demand-paging cold function bodies *within* a large module—for transparent synchronous lazy loading and cold-code eviction over the wire.
