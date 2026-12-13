# CleverLang Notes

- **Date:** 2026-12-11
- **Site / Repo:** [cleverlang.org](https://cleverlang.org) · `cleverlang/cleverlang` (Beta v0.1, Dec 2026)
- **Referenced Article:** [Paradigm shift in software engineering – optimizing without learning a language](https://blog.trylle.com/paradigm-shift-cleverlang)

---

## 1. Overview & Core Pillars

CleverLang is a systems programming language designed around built-in formal verification, lifetime-free memory safety, constant-time cryptography, and Kotlin-like ergonomics.

| Pillar | What it does |
| --- | --- |
| **Formal Verification (`law` / `proof`)** | Write mathematical `law`s next to functions and verify them across *all* inputs via `proof by bv` (bit-vector/SAT solvers checked by a small Lean-hosted proof kernel). Failed proofs return concrete counterexamples; `clever gate` / `clever prove` emit build verification receipts. |
| **Memory Safety Without Lifetimes** | Uses **second-class borrows** (`&T`, `&mut T`)—borrows can be passed to functions but never stored or returned—preventing use-after-free and data races without a GC or Rust-style `'a` lifetime annotations. |
| **Constant-Time Crypto (`Secret<T>`)** | Compile-time enforcement against timing side channels: `Secret<T>` values cannot be used in branches (`if`/`while`/`&&`/`||`), array indexing, or variable-time instructions. |
| **Capability Budgets (`clever.toml`)** | No ambient authority and no arbitrary build scripts. Capabilities like `unsafe`, `extern`, `Fs`, and `Net` must be explicitly budgeted and are recursively enforced across dependencies. |
| **Deterministic, Checked Semantics** | Explicit mutability (`val`/`var`), deterministic evaluation, and checked arithmetic by default (eliminating C-style UB). |
| **Multi-Target Compilation** | Single source compiles to native ARM64/x86-64 (direct native backend, no LLVM required), C11, WebAssembly (including self-hosted `cleverc.wasm`), JavaScript, freestanding/MMIO, and GPU kernels (Metal/CUDA). |

*(Distinct from the older, unrelated 2013 scripting language `clever-lang/clever`.)*

---

## 2. Writing a Wasm Engine in CleverLang vs. Rust/C

### What CleverLang adds over Rust/C (natively)
- **First-class verification of sandbox & spec invariants:** Prove linear-memory bounds checks (`base + offset + width <= mem_len` without overflow), LEB128 decoding, numeric/trapping semantics (`INT_MIN / -1`, shifts, saturating float-to-int), and bytecode validator invariants directly in the language workflow.
- **Compile-time constant-time guarantees (`Secret<T>`):** Useful for confidential-computing runtimes, cryptographic hostcalls, or branchless/Spectre-hardened bounds masking.
- **Less lifetime ceremony:** Avoids Rust’s lifetime ergonomics around `Store`/`Instance`/`Memory` and host-call re-entrancy (still uses index/handle arenas for persistent VM state, with less boilerplate).
- **Capability-contained `unsafe`/`extern`:** Low-level OS/JIT escape hatches (`mmap`/`mprotect` W^X pages, 4 GiB guard pages + `SIGSEGV`/SEH signal handlers, JIT trampolines) *can* be used via `unsafe` and `extern` C/asm shims—and quarantined into one explicitly budgeted module while the compiler recursively guarantees the rest of the engine (decoder, validator, IR, emitter) cannot touch `unsafe` or `extern`.

### Where Rust/C still hold an edge
- **Proof boundary:** Formal proofs stop at `unsafe`/`extern` boundaries (you can verify the instruction encoder/emitter, but not the runtime jump into JIT-emitted machine code or signal-handler unwinding).
- **Low-level runtime idioms:** Custom JIT calling conventions, `setjmp`/`longjmp` trap recovery, and `[[clang::musttail]]` threaded interpreter dispatch are still cleaner in a small C/asm shim (or via CleverLang's C11 backend).
- **Backend & TCB maturity:** CleverLang’s native backend is Beta v0.1, whereas LLVM/GCC/rustc have decades of optimization passes (register allocation, SIMD, LTO, PGO) and adversarial fuzzing. (Targeting CleverLang’s **C11 backend** lets an interpreter ride on Clang/GCC’s optimizer.)

### Takeaway on the AI-Agent Rewrite Thesis (`blog.trylle.com/paradigm-shift-cleverlang`)
- **What changes:** AI agents shrink the traditional "ecosystem moat" (recreating a Wasm parser, validator, or spec runner is cheap). When agents generate code rapidly, **mechanical verification** becomes the real bottleneck—making CleverLang’s `law`/`proof` + counterexample loop a strong fit for agentic development.
- **What doesn't disappear:** The rewrite argument cuts both ways (agents also write/verify Rust & C with far more training data and tooling today), proof scalability still limits whole-program JIT verification, and toolchain/TCB maturity still matters.
- **Sweet spot:** A **high-assurance / formally verified Wasm validator, interpreter, or baseline JIT** with ~200 lines of `mmap`/signal/trampoline glue isolated in a budgeted `extern` shim.

---

## 3. High-Impact Project Ideas

### Systems & Security
- **Cryptographic protocol / hardware signer** (Noise, WireGuard, SSH, KMS core): showcases `Secret<T>`, `law` on field arithmetic/framing, and zero-network capability budgets.
- **Binary / network protocol parser** (DNS, QUIC/HTTP3 framing, TLS record layer, packet filter): proves round-trip and bounds safety against CVE-prone inputs.
- **Crash-safe storage engine / codec** (LSM-tree, WAL/B+Tree, Git packfile engine, CBOR/Parquet/ZIP): proves layout/checksum invariants and compiles to both native and browser Wasm.
- **ReDoS-proof regex engine or policy/filter VM** (eBPF-style verifier, Cedar/Rego-like policy engine): small enough for strong formal guarantees, critical enough that one bug breaks security.
- **Bare-metal bootloader / embedded controller** (verified firmware signature checker, CAN-bus decoder, PID controller): freestanding/MMIO + `Secret<T>` + checked arithmetic.
- **Cross-target media/compute codec** (PNG/WebP/audio DSP/ML kernel): single source for native + Wasm + Metal/CUDA with proven index/stride bounds.

### Everyday Software
- **Local password manager / `.env` secrets vault:** `Secret<T>` prevents leaks; `clever.toml` guarantees zero network authority.
- **Fast CLI data tools** (`jq`-lite, CSV cleaner, JSON/TOML/YAML formatter, `diff`): sub-ms native startup + zero-upload browser Wasm version from one codebase.
- **Billing / invoice / ledger / split-the-bill engine:** prove conservation of money (debits == credits, exact penny splits) and share identical verified logic across backend (native) and frontend (Wasm/JS).
- **Safe archive / file / EXIF utility:** prove no "Zip Slip" path traversal or malformed-header crashes.
- **Date, time, & cron schedule library:** `law` proofs catch leap-year/off-by-one bugs with exact counterexample dates.
- **HTML/Markdown sanitizer or URL/path validator:** prove escaping/normalization invariants across all byte sequences.
- **Permissions / feature-flag / pricing-rule evaluator:** prove policy invariants (e.g., deny overrides allow) and compile to both server and client.

### Games
- **Where CleverLang helps:**
  - **Deterministic simulation, replays & rollback netcode (GGPO):** deterministic evaluation, checked arithmetic, and proven fixed-point/serialization invariants prevent multiplayer desyncs across x86, ARM, and Wasm.
  - **Anti-exploit economy & combat math:** prove item conservation, non-underflowing HP/currency, and bounded damage formulas.
  - **No GC stutter with less friction than Rust:** GC-free performance without lifetime-annotation sprawl (using handle/ECS patterns).
  - **Single codebase for native + browser Wasm + Metal/CUDA compute** (particles, voxels, procedural generation, cellular automata).
  - **Safe modding/assets:** capability budgets and bounds-checked parsers for untrusted maps/replays/saves.
- **Where it doesn't help:** No Unity/Godot/Bevy editor, rendering, audio, or hot-reload ecosystem; proofs don't tune game feel.
- **Sweet spot:** Write the **pure game core / simulation** in CleverLang and pair it with a thin rendering/audio shell (Canvas/WebGL/WebGPU via Wasm, or raylib/SDL via `extern`).

---

## 4. Data Types, Second-Class Borrows & Mutable Collections

### Data Modeling (No OOP Classes / Inheritance)
CleverLang has no `class`/`object` hierarchies or inheritance; instead it uses Kotlin-flavored value types and traits:
- **`data` (value records):** Equivalent of `struct`, with immutable `val` fields and `.copy(...)` updates:
  ```kotlin
  data Vec2(val x: I32, val y: I32)
  ```
- **`enum` (tagged unions / ADTs):** Discrete variants with associated payloads and exhaustive `when` matching.
- **`trait` / `impl`:** Behavior composition with `&this` / `&mut this` receivers, `@derive(Eq, Ord)`, and optional `law`s on traits that every `impl` must satisfy.

### Second-Class Borrows with Collections & Structs
Borrows (`&T`, `&mut T`) can **never** be stored inside a `data` record or collection (`Buf<T>`, `Map<K, V>`) or returned—they only pass *down* the call stack. That eliminates `'a` lifetime annotations and turns `&mut` calls into pure state transformations for the verifier.

Three patterns cover storing items in collection fields:
1. **Owned values / moves (default):** Collections store owned values; mutations on a uniquely owned buffer (`rc == 1`) happen **in place** with zero copying.
2. **Explicit sharing via `.share()` (Copy-on-Write):** Heap-backed value types (`Buf<T>`, `Bytes`, `String`, deterministic B+tree `Map<K, V>`, `Set<K>`) support `O(1)` refcount sharing via `.share()`. Mutating when `rc == 1` edits in place; mutating when `rc > 1` copies on write to preserve value semantics.
3. **Shared mutable identity via indices / handles (Arena / ECS):** Since `.share()` is CoW (not shared mutable aliasing), graphs, game entities, or VM stores own a central `Buf<Node>` arena and store integer IDs / typed handles elsewhere.

### Example: `data` Type with Multiple Collections & `&mut` Updates
```kotlin
data Inventory(
    val items: Buf<Bytes>,
    val index: Map<Bytes, U64>
)

fun add_item(inv: &mut Inventory, name: Bytes) {
    var items = inv.items.share()
    var index = inv.index.share()

    val pos = items.len
    items.push(name.share())
    index.insert(name, pos)

    inv = Inventory(items, index)
}
```
At the call site, hold `var inv = Inventory(...)` and call `add_item(inv, b"sword")` (or attach it as an `impl` method taking `&mut this`). Because `Buf` and `Map` are CoW value types, uniquely owned fields mutate in place and unchanged `.share()` fields are `O(1)` refcount bumps.

---

## 5. Patterns Hard or Impossible with Second-Class Borrows

Because borrows (`&T`, `&mut T`) cannot be stored in `data` records/collections or returned from functions, several classic patterns cannot be expressed directly and must be reshaped:

| Pattern / Structure | Why It's Hard or Impossible | Typical Workaround |
| --- | --- | --- |
| **Returning references (`get_mut`, borrowed accessors)** | Functions cannot return `&T` or `&mut T`. | Return values / `.share()` CoW handles, pass updater callbacks, or mutate by index directly. |
| **Zero-copy iterators, cursors & borrowed ASTs** | `Iter<'a, T>`, `Split<'a>`, and zero-copy `JsonStr<'a>` store `&T` inside a struct and yield `&T`. | Store `(offset, len)` spans, refcounted CoW `Bytes` slices, index loops, or internal iteration (`for_each`). |
| **Intrusive & pointer-based linked structures** | Doubly-linked lists, Linux `list_head`, intrusive RB/AVL trees, parent/sibling pointers, and cyclic graphs require stored mutable pointers. | Owning arena (`Buf<Node>`) + integer/generational IDs (`NodeId`), or `unsafe` raw pointers. |
| **Disjoint mutable splitting & fork-join parallelism** | `split_at_mut` returns two non-overlapping `&mut` sub-slices for parallel divide-and-conquer (quicksort, mergesort, FFT). | Single-threaded: pass `(buf: &mut Buf<T>, lo, hi)` index ranges. Multi-threaded: runtime primitives or `unsafe`. |
| **Async/await, generators & coroutines borrowing state** | Suspendable state machines would have to store `&T`/`&mut T` across yield points. | Own data, pass CoW `.share()` handles, or use arena IDs across yields. |
| **OOP DI, observers & event listeners** | Cannot store `&Config`/`&mut Db` in a `Service` or closures capturing `&mut State` in a listener vector. | Context-passing down the call stack, message queues, command buffers, or handle tables. |
| **Hidden interior mutability (`RefCell` / `mutable` caches)** | Mutating a memoization cache behind `&this` conflicts with value semantics and non-aliasing borrows. | Pass `&mut Cache` explicitly. |
| **CoW uniqueness pitfall (accidental `rc > 1`)** | Not impossible, but holding a second ref to a `Buf`/`Map` at mutation time silently turns $O(1)$ in-place updates into $O(N)$ copies. | Ensure `rc == 1` at every hot mutation point. |

### Note on Closures / Lambdas
- **Current status (Beta v0.1 docs):** Public docs on `cleverlang.org` / `cleverlang/cleverlang` show `fun` declarations and `trait`/`impl` dispatch rather than general heap-allocated closures/lambdas.
- **Architectural constraint:** Even where closures are supported or added, **escaping borrow-capturing closures** (storing or returning a closure that captures `&T`/`&mut T`) are incompatible with second-class borrows (a closure capturing a borrow is just a struct storing `&T`, which would reintroduce lifetimes), and closures cannot silently capture ambient `Io`/`Fs`/`Net` capabilities.
- **Compatible alternatives:** Non-escaping stack-only callbacks, owned/CoW-capturing closures, or **defunctionalization** (a `data` record holding explicit state + a `trait` `impl`, which also integrates cleanly with `law`/`proof`).

---

## 6. Cost of CoW & RC Elision

### What CoW Actually Costs
- **Header overhead:** One refcount word per heap allocation (`Buf`, `Bytes`, `String`, `Map`, `Set`, boxed recursive enums).
- **Fast path (`rc == 1`):** A single predictable branch on mutation (~1 cycle in L1 cache—or 0 cycles when statically elided).
- **Slow path (`rc > 1`):** The real hazard—mutating a shared flat buffer (`Buf`/`Bytes`) triggers an $O(N)$ allocation + copy (or path-copying for tree-backed `Map`/`Set`). Accidental `rc > 1` inside a hot loop turns $O(1)$ updates into $O(N)$.
- **Thread-sharing overhead (if atomic RC):** Atomic inc/dec costs ~10–30 cycles and causes cross-core cache-line bouncing when contended; non-atomic/elided RC avoids this.

### Avoiding & Eliding RC Bumps
CleverLang avoids most RC traffic by construction (unlike Swift/Python ARC):
1. **Moves do zero RC work:** Heap types are affine by default—moving ownership just transfers the pointer without incrementing/decrementing `rc`.
2. **Second-class borrows do zero RC work:** Passing `&T` or `&mut T` down the call stack never bumps or decrements `rc`.
3. **Sharing is opt-in (`.share()`):** You only pay an RC bump when you explicitly call `.share()`.
4. **Static uniqueness → RC elision:** CleverLang’s docs explicitly note *"RC elision follows from uniqueness."* Because ownership and `.share()` are tracked statically, the compiler can prove a value is uniquely owned (`rc == 1`) and elide both RC traffic and runtime uniqueness checks—matching Rust `Vec` / C array codegen on the unshared path.
5. **Where RC cannot be elided:** Once a value is actually `.share()`d (or received from a caller that may have shared it), you must pay the runtime `rc == 1` check on mutation and the inc/dec on share/drop.

### Code Examples: The Accidental `rc > 1` CoW Trap ($O(1) \to O(N)$)

**Trap 1: `.share()`ing a struct field before mutating it in a loop ($O(N^2)$ total)**
```kotlin
data State(val items: Buf<U64>, val tag: U64)

// BAD: O(N) copy on EVERY iteration -> O(N^2) total
fun push_many_slow(st: &mut State, n: U64) {
    for (i in 0u64 until n) {
        var items = st.items.share()   // rc becomes 2 (st.items + items)
        items.push(i)                  // rc > 1 -> CoW copies the entire Buf!
        st = State(items, st.tag)      // old st drops too late (rc -> 1 after copy)
    }
}

// GOOD: keep rc == 1 across the loop -> O(1) amortized per push, O(N) total
fun push_many_fast(items: &mut Buf<U64>, n: U64) {
    for (i in 0u64 until n) {
        items.push(i)                  // rc == 1 -> mutates in place
    }
}
```

**Keeping `st: &mut State` (the `mem::take` / swap-empty trick):**
```kotlin
fun push_many_fast(st: &mut State, n: U64) {
    var items = st.items.share()       // rc briefly becomes 2
    val tag = st.tag
    st = State(Buf<U64>(), tag)        // drops st's ref -> rc drops BACK to 1!

    for (i in 0u64 until n) {
        items.push(i)                  // rc == 1 -> in-place O(1)
    }

    st = State(items, tag)             // move items back into st (zero copy)
}
```
*(Alternatively, pass `st: State -> State` by value and move `st.items` out directly.)*

**Hoisting the `rc == 1` check out of loops:**
- Because `&mut Buf` cannot be aliased (second-class borrows) and nothing in the loop calls `.share()`, once `buf` is unique before (or after the first iteration of) the loop, `rc` is **guaranteed to stay 1** for every remaining iteration.
- That makes hoisting/peeling the `rc == 1` check to **once outside the loop** (or eliding it entirely via static uniqueness) 100% sound for the compiler—and even if a v0.1 native backend doesn't hoist it yet, the fallback is a single predictable ~1-cycle branch (or Clang/GCC `-O3` via the C11 backend).

**Trap 2: Keeping a `.share()` snapshot alive across mutations ($O(N^2)$ total)**
```kotlin
// BAD: every iteration's snapshot keeps rc == 2 when buf.push(i) runs
fun build_with_history(n: U64): Buf<Buf<U64>> {
    var buf = Buf<U64>()
    var history = Buf<Buf<U64>>()
    for (i in 0u64 until n) {
        buf.push(i)                    // rc == 2 (buf + history[i-1]) -> full copy!
        history.push(buf.share())      // bumps rc to 2 for the next iteration
    }
    history
}
```

**Contrast — Second-class borrows do NOT trigger the trap:**
```kotlin
// SAFE: &Buf never bumps rc, so rc stays 1 and push stays in-place O(1)
fun push_and_inspect(buf: &mut Buf<U64>, n: U64): U64 {
    var acc = 0u64
    for (i in 0u64 until n) {
        buf.push(i)                    // rc == 1 -> in-place
        acc = acc + sum(&buf)          // second-class borrow: zero RC bump
    }
    acc
}
```

---

## 7. Compiler Architecture (Lean 4 vs. Self-Hosted `cleverc`)

CleverLang maintains **two** repositories/compilers checked against a single reference semantics:
- **Lean 4-hosted compiler & proof kernel ([`cleverlang/cleverlang`](https://github.com/cleverlang/cleverlang)):**
  - Core compiler in `Clever/` and `Main.lean`; proof kernel in `Clever/Kernel/` and `Clever/Proof/` (proven sound in Lean 4).
  - Backends in `Clever/Backend/`: `C.lean`, `WasmDirect.lean`, `WasmIsel.lean`, `WasmSem.lean`, `WasmSound.lean`, `WasmProofs/`, `Js.lean`, `Metal.lean`, `Cuda.lean`, `WGSL.lean`, and `LeanModel.lean` (so every target is cross-checked bit-for-bit against the Lean reference semantics).
- **Self-hosted `cleverc` ([`cleverlang/cleverc`](https://github.com/cleverlang/cleverc)):**
  - Lives in its own repo under the `cleverlang` GitHub org (`src/`, `build0.sh`, `clever.toml`, `wasm/`, `tests/`, `receipts/`).
  - Written in CleverLang itself; bootstraps so stages 2 and 3 match byte-for-byte, emits native ARM64/x86-64 (no LLVM), C11, and Wasm, and compiles itself to `cleverc.wasm` (~1.8 MB uncompressed / ~552 KB gzipped) for the browser playground.
