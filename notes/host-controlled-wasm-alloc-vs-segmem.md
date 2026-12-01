# Host-Controlled Linear Allocation vs. `segmem-vm-01`

> **Context:** Deep dive into **Host-Controlled Allocation (HCA)** over standard WebAssembly linear memory (C/Rust/Zig calling host FFI `alloc`/`free`/`realloc` while the host tracks linear memory out-of-band) and how it compares to [`segmem-vm-01`](https://github.com/phucvin/segmem-vm-01)'s segmented memory model (`ptr` `0x6E` + `0xF0` opcodes).
> **Date:** 2026-12-01

---

## 1. Deep Dive: Host-Controlled Allocation (HCA) over Wasm Linear Memory

### Core Model
Instead of compiling a user-space allocator (`dlmalloc`, `talc`, `wee_alloc`) into each Wasm module, guest C/Rust/Zig code lowers heap operations (`malloc`/`free`/`realloc`, `__rust_alloc*`) to host-imported FFI functions:

```wat
(import "env" "memory"  (memory 1))
(import "env" "alloc"   (func $alloc   (param i32 i32) (result i32))) ;; (size, align) -> addr
(import "env" "free"    (func $free    (param i32)))                  ;; (addr)
(import "env" "realloc" (func $realloc (param i32 i32 i32) (result i32)))
```

* **Payload bytes** live inside standard Wasm **linear memory**.
* **Allocator metadata** (free lists, size classes, `(addr -> size, align, owner)` maps, coalescing structures) lives **out-of-band on the host**.
* When linear memory runs out of space, the **host** calls `memory.grow(...)`, registers the new pages in its free list, and returns a flat byte offset `addr` (`i32` for `wasm32`, `i64` for `wasm64`) to Wasm.

### Mechanics & Hidden Subtleties (Especially for Multi-Module Composition)

1. **Shared Linear Memory + Static Data Collision (`.data` / `.rodata`)**
   * For zero-copy pointer sharing across modules, all modules must import the **same** linear memory (`--import-memory`).
   * By default, `wasm-ld` places every module's `.data`/`.rodata` at a fixed offset (e.g., `1024`), causing collisions across independently compiled modules.
   * **Mitigation:** Compile modules as position-independent code (**PIC**: `-fPIC`, `wasm-ld --experimental-pic` / `dylink.0` side-module ABI). Each module imports `(global $__memory_base i32)` and runs `__wasm_apply_data_relocs` at instantiation; the host allocates each module's static data region via its own allocator and supplies `$__memory_base`.
2. **Shadow Stack (`__stack_pointer`) Coordination**
   * C/Rust code uses a linear-memory shadow stack for address-taken locals (`alloca`s).
   * In a shared linear memory, modules must import a **single shared mutable `(global $__stack_pointer (mut i32))`** initialized to a host-allocated stack region (or carefully manage per-module stacks across re-entrant calls).
3. **Cross-Module Function Pointers (`__indirect_function_table`)**
   * Function pointers are `i32` indices into a `funcref` table. Independent modules collide on table indices unless the host also coordinates PIC table relocation (`$__table_base` + `__wasm_apply_global_relocs`).
4. **Pointer Instability on `realloc`**
   * Because Wasm holds raw linear offsets, a growing `realloc(addr, new_size)` that cannot expand in place must allocate a new range, `memcpy` inside linear memory, free the old range, and return a **new** `addr`—invalidating any existing aliases.
5. **Memory Reclamation & Fragmentation**
   * Standard Wasm linear memory can only `memory.grow`, never shrink. Freeing a large buffer makes the range reusable inside the guest, but **does not return memory to the OS** unless the host uses OS-level tricks (`madvise(MADV_DONTNEED)` on aligned 64 KiB pages) or the non-standard Memory Control proposal (`memory.discard`).
   * Long-lived mixed-size allocations across modules can fragment the single 4 GiB (`wasm32`) address space.
6. **Safety Properties**
   * **Host safety:** 100% guaranteed by Wasm linear memory sandboxing (often zero-cost via 4 GiB virtual-memory guard pages on 64-bit hosts).
   * **Out-of-band metadata safety:** Guest buffer overflows cannot corrupt allocator headers; host deterministically catches **double-free** and **invalid-free**.
   * **Host observability & quotas:** Host tracks every live `(addr, size, module_id)`, can enforce per-module memory caps, zero-copy slice `linear_mem[addr..addr+len]`, and pre-allocate buffers for the guest.
   * **No per-object spatial safety:** Overflowing object A silently corrupts adjacent object B (or another module's `.data`/stack). Canaries/redzones only detect corruption lazily on `free`.
   * **No deterministic temporal safety (UAF):** Reading/writing a freed address hits valid linear memory bytes without trapping. (Quarantine/poisoning helps debugging only.)
7. **Performance Profile**
   * **Loads & stores:** Native Wasm speed—`i32.load offset=K` / `i32.store offset=K`, hardware guard-page bounds checks, full LLVM Wasm backend + Binaryen + SIMD + production JITs (V8, Wasmtime, Wasmer).
   * **Alloc & free:** Every `malloc`/`free` crosses the **Wasm → Host FFI boundary** (trampoline + host map/free-list lookup). Allocation-heavy workloads pay an FFI tax unless mitigated by a small guest-side bump/cache layer.

---

## 2. Comparison: HCA vs. `segmem-vm-01`

### Summary Matrix

| Dimension | Host-Controlled Linear Allocation (HCA) | `segmem-vm-01` (Segmented Memory) |
| :--- | :--- | :--- |
| **Pointer representation** | Flat offset: `i32` (`wasm32`, 4 B) or `i64` (`wasm64`, 8 B) | Packed 64-bit `ptr` (`0x6E`): `(seg_id: u32 << 32) \| off: u32` (8 B) |
| **Wasm standard & engines** | **100% stock Wasm** (V8, Wasmtime, Wasmer, WAMR, browsers) | **Custom Wasm extension** (`0x6E` type, `0xF0` opcodes); requires `segmem` VM or engine patches |
| **Compiler toolchain** | Stock `clang` / `rustc --target wasm32-unknown-unknown` + `wasm-ld` + `wasm-opt` | Custom `llvm2wat` (`wasm64` LLVM IR) + Lower→Binaryen→Lift pipeline |
| **Multi-module static data & stack** | **Hard:** needs PIC (`-fPIC`, `$__memory_base`, `$__table_base`, data relocs) + shared `$__stack_pointer` | **Native & collision-free:** `(data $name)` gets its own `segment_id`; `alloca` uses `ptr.frame_alloc`/`ptr.frame_free` |
| **Cross-module function pointers** | Shared `__indirect_function_table` + PIC `$__table_base` relocation | First-class `funcref` + `call_ref` backed by `Runtime`'s flat registry |
| **Load / store hot path** | **Fastest:** 1 base+offset load (`i32.load offset=K`), 0 explicit checks with guard pages | **Slower:** `blocks_[id]` table indirection + 2-branch bounds check (unless JIT-hoisted) |
| **`alloc` / `free` hot path** | **FFI boundary crossing** on every heap op | **VM-native opcode** (`ptr.alloc` / `ptr.free` / `ptr.frame_alloc`) |
| **`realloc` semantics** | May **move** address; existing aliases become dangling | **In-place handle update** (`blocks_[id].data` updated); existing `ptr` aliases stay valid |
| **Host memory safety** | Guaranteed (linear memory bounds / guard pages) | Guaranteed (`id` + `off + width <= blk.size` checks) |
| **Intra-guest OOB & UAF** | **Silent corruption** (OOB overwrites neighbors; UAF accesses stale bytes) | **Deterministic trap** on per-object OOB and UAF (`blk.size == 0`), subject to ABA after ID reuse |
| **Allocator metadata safety** | Protected (out-of-band on host); catches double/invalid free | Protected (out-of-band in `MemoryStore`); catches double/invalid free |
| **OS memory reclamation** | Linear memory only grows; prone to address-space fragmentation | Each segment is an independent host buffer; `free` returns memory to host/OS |
| **Host ↔ Guest zero-copy** | Host slices `mem[addr..addr+len]` and can pre-allocate for guest | Host reads/writes `MemoryStore` segment buffer directly |
| **Guest binary size** | Tiny (no bundled `dlmalloc`, full LLVM/Binaryen codegen) | Tiny (no bundled `dlmalloc`, no `__stack_pointer` prologue/epilogue) |

---

## 3. Key Takeaways

* **Core distinction:** HCA moves *allocator bookkeeping* to the host while keeping a **monolithic flat address space** (the VM forgets object boundaries once `alloc` returns). `segmem-vm-01` embeds **object identity and per-object bounds** into the VM's memory model.
* **Where HCA wins:**
  * Works *today* on every production Wasm engine with stock `clang`/`rustc` and `wasm-opt`.
  * Maximum load/store throughput (guard-page bounds checks + native `offset=K` + SIMD).
  * Natural 32-bit pointer density on `wasm32`.
* **Where `segmem-vm-01` wins:**
  * **Zero-friction dynamic multi-module composition** (no PIC relocation machinery, no `$__memory_base`/`$__table_base`/`$__stack_pointer` coordination—especially painful in Rust where `wasm32` PIC is experimental).
  * **Per-object OOB and UAF traps** across cooperative modules without GC.
  * **No FFI tax on `alloc`/`free`** and dedicated LIFO `ptr.frame_alloc`/`ptr.frame_free`.
  * **Alias-preserving in-place `ptr.realloc`** and real per-segment OS memory reclamation.
* **Benchmarking synergy:** HCA is an ideal apples-to-apples linear-memory baseline for `segmem-vm-01` (`docs/vs-linear-memory-wat.md`) to quantify `ptr.*` indirection cost vs. HCA's FFI allocation overhead.

---

## 4. Does `segmem-vm-01` Need a Shadow Stack?

**No guest-managed shadow stack is needed**—there is no `(global $__stack_pointer (mut i32))`, no manual stack-pointer prologue/epilogue arithmetic, and no cross-module stack-pointer import/coordination.

Instead, `segmem-vm-01` handles address-taken locals (`alloca`s) with **VM-native frame segments**:

* **In guest bytecode (`llvm2wat`):** A function with `alloca`s executes a single `(local.set $__frame (ptr.frame_alloc (i32.const <frameSize>)))` at entry and `(ptr.frame_free $__frame)` before returning.
* **Inside the VM (`MemoryStore::allocFrame`):** Backed by a **VM-internal LIFO bump arena** (`frameArena_` + `frameArenaTop_` + `frameStack_`) that hands out a normal bounds-checked `segment_id`, falls back seamlessly to general `alloc(size)` for oversized frames or deep recursion, and handles out-of-order frees safely.

### Why This Beats a Linear-Memory Shadow Stack (e.g., in HCA)
1. **Zero multi-module coordination:** No shared mutable `$__stack_pointer` global to import/link or stack regions that can collide across modules.
2. **Per-frame bounds checking (no stack smashing):** Each call's `$__frame` is an independent bounded segment—overflowing a local stack buffer traps immediately instead of corrupting the caller's frame or adjacent memory.
3. **Deterministic dangling-stack traps:** `ptr.frame_free` zeroes `blocks_[id].size`, so returning and dereferencing a pointer to a local stack variable traps (subject to ABA ID reuse) rather than silently reading another function's stack.
4. **No fixed stack-size cliff:** Deep recursion or large `alloca`s automatically spill from `frameArena_` to general heap `alloc()` instead of overflowing a fixed linear stack region.

