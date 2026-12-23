# The Goose Programming Language (`aardappel/goose`)

- **Website / Docs:** <https://aardappel.github.io/goose>
- **Repository:** <https://github.com/aardappel/goose>
- **License:** Apache-2.0
- **Authors:** Wouter van Oortmerssen (language & compiler design, coding standards; creator of Lobster and FlatBuffers) and *Claude Fable* (AI-assisted compiler implementation, benchmarks, samples, and docs)
- **Date:** 2026-12-23

---

## 1. Overview

Goose is a memory-safe systems programming language with C/Rust-like syntax that eliminates the heap allocator (`malloc`), garbage collector, reference counting, destructors, lifetime annotations, and `unsafe`.

The compiler (~30k LOC of C++) performs whole-program compilation to a single C file, supports C FFI via `extern fn`, and bundles TinyCC (`libtcc`) to compile and run programs in-process with no build step (`goose file.goose`), alongside native builds (`goose build` with MSVC/clang/gcc) and an LSP (`goose lsp`).

---

## 2. Core Memory Model: Data Stacks Instead of a Heap

- **N compiler-assigned data stacks:** A program has the native call stack, static data, and `N` data stacks (multi-GB virtual address-space reservations—2 GB each by default—with bump pointers and guard pages). The whole-program compiler statically computes `N` and assigns each resizable value to a stack; values with disjoint lifetimes reuse stacks.
- **One resizable per stack (always on top):** At most one resizable value is live per stack and always sits at the top. Growth is a pointer bump with no capacity check and no reallocation, so **memory never moves and interior references survive growth**.
- **O(1) deallocation at scope exit:** Every dynamic value is owned by a variable and freed en masse when its owning scope ends via a single store resetting the stack top—no destructors or drop glue.
- **Annotation-free static safety:** Every reference and slice carries a compiler-inferred static *root* (the owning variable bounding its lifetime). The compiler rejects references that could outlive their owners or observe targets at an incompatible type, without lifetime syntax or Rust-style aliasing/exclusivity rules.

---

## 3. Notable Language Features

### Array Family & Inline Nested Data
Arrays are stored inline and packed (`[metadata][elements...]`) with no pointer indirection (except resizable element regions living on data stacks):

| Type | Meaning |
| --- | --- |
| `T[k]` | Fixed size known at compile time |
| `T[]`, `T[varint]` | Sized at construction, frozen after; fixed or LEB128 varint length |
| `T[..k]`, `T[..]` | Inline fixed-capacity array; grows/shrinks up to `.cap` |
| `T[>..]` | Grow-only resizable (workhorse); references into it stay valid |
| `T[>..<]` | Grow-shrink resizable (stacks, queues, heaps); references allowed in variables only |
| `T[:]` | Lifetime-checked slice view (pointer + length) |

- Strings are `u8` arrays (`u8[>..]` builder, `u8[]` finished inline string, `u8[..16]` inline small string, `u8[:]` view).
- Structs can contain variable-size fields inline (e.g., an `Order` with inline strings and nested `Item` arrays packs into 29 bytes / 0 allocations vs. ~153–160 bytes and 1–4 allocations in C++/Rust).

### Two-Mode Enums (ADTs)
ADTs are the only form of dynamic polymorphism (no inheritance, traits, or vtables), with mode chosen at the point of use:
- **Fixed mode (`Shape`):** Tag + space for largest payload; supports random indexing and overwriting with another variant, but cannot be pointed into.
- **Variable mode (`Shape..`):** Each element takes only the size of its own variant; supports taking references into payloads, at the cost of sequential iteration and no variant overwriting.
- **Case functions:** One overload per variant dispatched via a tag jump table with compile-time exhaustiveness checking.

### Relative References & Verified Zero-Copy Serialization
- `T&<u32>` (self-relative within the same array) and `T&<u32 in pool>` (offset from a global pool base) store typed, checked links in 1, 2, or 4 bytes (`T&<u32>?` uses offset `0` as null).
- Self-relative structures are position-independent and serialize via `to_bytes()` / `from_bytes<T>()` with no schema or pointer fixups; `from_bytes` runs a verification pass over framing, tags, lengths, and links to reject corrupt or hostile input.

### Other Highlights
- **Guaranteed in-place construction:** Values (including growable arrays returned by value) are built directly at their final destination across call chains (`items.push(parse(line))` writes straight into `items`).
- **Multi-frame error returns:** `return err from load` returns directly to an enclosing caller any number of frames up—statically checked, no stack unwinder, no `Result` wrapper, no `?` propagation.
- **Compile-time generics & function blocks:** Everything is monomorphized; function values are compile-time entities (inlined into direct loops with no closure objects) and trailing blocks can `return` from their lexically enclosing function.
- **Shared-nothing threads:** `thread_fn` workers compile as isolated programs with their own data stacks and global copies, passing flat values through typed queues via `memcpy` (no locks, atomics, or data races).

---

## 4. Benchmarks & Tooling

- **Benchmark suite (16 benchmarks, Oct 2026):** Reports geometric means of **~3.51x / 3.54x** faster than idiomatic C++, **~1.24x / 1.26x** faster than hand-optimized C++, and **~1.13x / 1.19x** faster than best safe Rust (MSVC / clang backends), with **1.25x–1.95x less peak memory**.
- **Where Goose loses or ties:** Flat scalar/stencil kernels (e.g., `blur`, `particles`, `sum`) where unaligned/packed layouts and lack of `noalias` hints limit backend auto-vectorization, plus cases like `calc` vs. Rust arenas.
- **Ecosystem:** Prebuilt releases for Windows/Linux/macOS (Homebrew `goose-lang`, `mise`), 31 sample programs, VS Code extension + LSP, and optional standard library packages for SDL3 GPU graphics (`gfx`), `audio`, Nuklear `ui`, and Box3D `physics`.

---

## 5. Deep Dive into Limitations

Goose's limitations are mostly structural consequences of static data stacks and whole-program analysis:

### Memory Model & Non-Nested Lifetimes
- **No "array of growables" (`T[>..][>..]`):** Only one resizable value can sit atop a data stack, so a runtime-sized collection cannot hold independently growing arrays.
- **`root struct` restrictions:** Ordinary structs allow at most one resizable field (as their tail). `root struct` bundles multiple independent resizable fields (powering `slot_pool<T>` and `slice_pool<T>`), but can only exist as a local or global variable—never nested in another struct, placed in an array/slice/ADT, copied, returned by value, or sent to a worker.
- **Pool trade-offs (`slot_pool` / `slice_pool`):**
  - Fixed-size elements only.
  - `free()` only returns slots/spans to a freelist; backing memory never shrinks or decommits until the pool's owning scope exits.
  - **Stale references are silent logic bugs** (memory-safe, but reading a recycled slot returns the replacement value unless generational handles are layered on top).
  - `slice_pool` reintroduces fragmentation, O(n) copy on resize, and invalidates old views on relocation.

### Data Layout & Mutation
- **Sequential-only variable-size containers:** Arrays of variable-size structs or variable-mode enums cannot be randomly indexed or popped; random access requires a parallel index array of references.
- **Enum mode split:** Fixed-mode enums cannot be pointed into; variable-mode enums cannot be overwritten with another variant.
- **No move semantics for non-fixed values:** Outside destination-directed construction, transferring a non-fixed value requires an explicit `O(size)` `copy()`.

### Recursion
- Must be annotated `recursive fn` with explicit signatures.
- **No growable locals may remain live across a recursive call** (including recursive re-entry of `exception::try` with non-fixed handler results). Scratch data must be scoped before recursing; surviving output must be passed in via a caller-owned pool or context struct.

### Polymorphism, Callbacks & Modularity
- **No escaping closures or function pointers:** Higher-order functions are compile-time generic parameters only; callbacks cannot be stored in structs/arrays or returned.
- **Closed-world polymorphism only:** No traits, interfaces, inheritance, or vtables.
- **Whole-program compilation only:** No separate compilation of binary libraries or dynamic module loading.
- **No field/namespace privacy yet.**

### Concurrency, Platforms & Backend
- **No shared mutable memory:** Workers communicate only via `memcpy` of flat values through typed queues; no locks, atomics, or shared caches. `root struct`s and relative-reference graphs cannot cross queues directly without serialization.
- **64-bit virtual memory assumption:** Multi-GB virtual address-space reservations + OS guard pages do not map naturally to 32-bit targets, MMU-less embedded devices, or WebAssembly.
- **SIMD / aliasing:** Packed unaligned structs and permitted aliasing (no `noalias`) can inhibit auto-vectorization in tight numeric kernels.

---

## 6. Practical Impact: What Becomes Difficult or Impossible?

| Category | Workloads | Why |
| --- | --- | --- |
| **Effectively impossible** *(or requires dropping to C)* | Runtime plugin hosts / hot-reloading / dynamic libraries (`.so`/`.dll`) | Whole-program compilation + no function pointers, escaping closures, or open vtables/traits. |
| **Effectively impossible** | Shared-memory concurrent data structures (concurrent maps, lock-free queues, work-stealing schedulers, shared DB buffer pools) | Shared-nothing threading model; no locks, atomics, or shared mutable state. |
| **Effectively impossible** | 32-bit, bare-metal/MMU-less embedded, and native-speed WebAssembly | Relies on 64-bit virtual address-space reservations and OS demand paging/guard pages. |
| **Effectively impossible** | Long-running multi-tenant daemons that must release RAM after transient spikes in non-nested objects | Pools retain high-water committed memory until their owning scope exits or resets. |
| **Difficult / high friction** | Dynamic collections of independently growing buffers (text editor with `N` open tabs, spreadsheet, dynamic DB tables) | Cannot store growables or `root struct`s in arrays; must funnel storage through `slice_pool`, reinventing a user-space allocator with fragmentation and view invalidation. |
| **Difficult / high friction** | Callback-heavy UI, async I/O, reactive frameworks | No escaping closures or function pointers; must use immediate-mode UI (e.g., Nuklear) or closed `Action` enum dispatch. |
| **Difficult / high friction** | Arbitrary-lifetime, mutation-heavy graphs / caches / churn-heavy ECS | Doable via `slot_pool` + `slice_pool`, but loses static protection against stale-slot logic bugs. |
| **Difficult / high friction** | Recursive divide-and-conquer with per-frame dynamic state | Must hoist growable buffers into caller-owned `Ctx`/pool parameters. |
| **Ideal fit** | Compilers, parsers, game loops/simulations, CLI tools, batch/ETL pipelines, serialization-heavy workloads | Phase-oriented or scope-nested lifetimes match data stacks naturally, delivering compact layouts, zero allocator overhead, and fast teardown. |
