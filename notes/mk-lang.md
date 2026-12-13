# Mk-Lang (`mk 0.12.0`)

- **Site:** https://zerodayokay.github.io/Mk-Lang/
- **Repository:** https://github.com/zerodayokay/Mk-Lang (MIT, created Nov 2026)
- **Tested locally:** `mk 0.12.0` (`go1.27.4 linux/arm64`, bundled LLVM 21.1.8) on 2026-12-13

## Overview

Mk is a compiled, memory-safe systems programming language without a garbage collector or lifetime annotations, pitched as *"systems programming for humans and AI agents."*

- **Compiler architecture:** Single `mk` binary written in pure Go (standard library only—no `cgo`, `unsafe`, or third-party modules). Emits textual LLVM IR, invokes `clang` on IR to build objects, and links with `lld`. The stdlib and runtime are written in Mk and embedded in the binary.
- **Memory & borrowing:** Checked ownership/borrowing without lifetime syntax (`&T` shared borrow, `mut T` exclusive borrow), **arenas** for bulk release, and **linear values** (consumed once on every path).
- **Explicit capabilities & errors:** `Main(sys: &System): WriteError!void` receives I/O, args, and memory explicitly; errors are typed unions propagated with `try`.
- **Effect guarantees:** Functions and callback types can require static guarantees (`noalloc`, `nosuspend`, `noblock`, `nopanic`, `nocallback`, `nocollect`).
- **Agent & verification tooling:** Built-in LSP (`mk lsp`), structured `--json` diagnostics, `llms.txt` + per-page Markdown docs, compiler queries (`mk query`), and deterministic concurrency simulation (`std.sim`).

## Local Setup & Basic Experiments

Installed on Linux aarch64 via the official signed release bundle:

```sh
curl -fsSL https://github.com/zerodayokay/Mk-Lang/releases/latest/download/install.sh | sh
mk version # mk 0.12.0, bundled LLVM 21.1.8
```

### 1. Word Counter + Inline Tests
- `mk run words.mk` and `mk test words.mk` compiled and passed cleanly using `text.Words()`, `WriteError!void`, `try sys.Print(...)`, and inline `test "count words"`.

### 2. Deterministic Schedule Exploration & Replay (`std.sim`)
With two tasks in a structured `scope` sending `1` and `2` over a bounded `Chan[int]`:
- `mk test --run winner race.mk` passed on the default seed (`1 passed, 0 failed`).
- `mk test --run winner --explore-schedules 16 --explore-depth 4 race.mk` caught the race on schedule 2 and printed a minimal replay string: `--explore-depth 4 --replay-schedule 0,0,1`.
- `mk test --run winner --explore-depth 4 --replay-schedule "0,0,1" race.mk` deterministically reproduced the exact assertion panic in 1 run.

## Closures, Callbacks & Shared Mutable State

Mk does **not** have general first-class closures:

| Pattern | Supported? | How it works in Mk |
|---|---|---|
| Stateless function value (`fn(...)`) | Yes | Plain C-ABI function pointer; cannot capture locals (`E0609`). |
| Inline capturing closure | Yes (`const` `fn` param) | Passed directly to a `const f: fn(...)` parameter; specialized into the call site and may read/mutate enclosing `var` locals. |
| Stored callback with state | Yes (manual pair) | Store `fn(&State, ...)` or `fn(mut State, ...)` alongside `state` in a struct. |
| Returning a stateful callable (`MakeCounter`) | Struct + method | Cannot return a capturing `fn` literal (`E0609`); return a struct with `Next(mut self): int`. |
| Unified type for different stateful callables | `interface` + `gen dyn.Of(I)` | Generates `IDyn` (erased ref + vtable) so different structs share one type (e.g., `[2]CounterDyn`). |

### Sharing a Local Mutable Counter Across Two Counters

Two structs cannot simultaneously hold exclusive `mut int` borrows to the same local `var total`. Options:
- **Pass `mut total` at call time** (`c1.Next(mut total)`) with a plain `var total := 0`.
- **`&Cell[int]` (prelude, single-task):** Lock-free, non-atomic interior mutability via `.Load()` / `.Store(...)`; compiler enforces single-task confinement.
- **`&atomic.AtomicInt` or `&Mutex[T]`:** Multi-task shared mutability.

### Different Counter Types Behind One Type (`gen dyn.Of`)

```mk
import std.dyn

interface Counter {
    Next(mut self): int
}

gen dyn.Of(Counter) // generates CounterDyn

struct StepCounter {
    n: int
    step: int
    total: &Cell[int]
}

impl Counter for StepCounter {
    Next(mut self): int {
        self.n += self.step
        self.total.Store(self.total.Load() + 1)
        return self.n
    }
}

struct DoubleCounter {
    n: int
    total: &Cell[int]
}

impl Counter for DoubleCounter {
    Next(mut self): int {
        self.n *= 2
        self.total.Store(self.total.Load() + 1)
        return self.n
    }
}

TakeTwo(c: mut CounterDyn): (first: int, second: int) {
    return (first: c.Next(), second: c.Next())
}
```

Both `StepCounter` and `DoubleCounter` can be wrapped with `CounterDyn.Of(mut c1)` / `CounterDyn.Of(mut c2)` into `[2]CounterDyn`, called uniformly via `c.Next()`, and share the same local `Cell[int]` (`counter[0]: 3, 6`, `counter[1]: 2, 4`, `shared local total=4`).

## How `CounterDyn.Of(mut c1)` & `from x` Flow Clauses Work

`gen dyn.Of(Counter)` generates a `mut view struct CounterDyn` (stack fat pointer: `obj: dyn.Ref` + vtable `table`) and:

```mk
CounterDyn.Of[T: Counter](x: mut T): CounterDyn from x
```

- **No move, no heap allocation:** `c1` stays on the stack; `CounterDyn.Of(mut c1)` borrows it exclusively and pairs its address/type-key with the vtable.
- **`from x` (flow clause):** Tells the borrow checker that the returned `CounterDyn` holds an exclusive loan of `x` (`c1`).
  - While `CounterDyn` (or a container holding it) is still used later, direct reads/writes/borrows of `c1` are rejected at compile time.
  - Letting `CounterDyn` escape into storage outliving `c1` is rejected (`E0505 outlives-owner`).
  - Once `CounterDyn` is past its last use, the loan ends and `c1` is usable again.

### Containers of References & `into self`

Mk supports containers of references (e.g., `List[&int]`, `[N]&int`, `[N]CounterDyn`) via the **`into`** flow clause on mutating container methods:

```mk
List[T].Push(mut self, x: T into self): OutOfMemory!void
```

- When `refs.Push(&inner)` runs, `x: T into self` merges `inner`'s loan into `refs` **and** into the backing arena (`arena`) that `refs` borrows.
- If `inner` is declared in a smaller inner scope (e.g., inside an `if` block), `inner` is still borrowed by `refs`/`arena` when its scope ends → rejected at compile time with `E0505 outlives-owner`.
- Because `refs`'s backing memory lives in `arena`, `arena` itself must be declared *after* the referenced locals (`a`, `b`) so `a`/`b` outlive `arena` (using `sys.arena` for stack locals is likewise rejected with `E0505`).

### `Arena` vs. `Alloc` (and How They Compose)

- **`Alloc`** is the general allocator interface/handle (`&Alloc`) exposed by `Heap` (`sys.heap.Alloc()`), `Arena` (`arena.Alloc()`), and `std.mem` allocators (`Fixed`, `FixedHeap`, `Fallback`, `Limit`, `Counting`, `Failing`, `Null`). Linear containers (`HeapList`, `HeapMap`, `Box`, `Chan`) take `&Alloc` on allocating calls and `Free(a)`.
- **`Arena`** is a linear, single-task (non-`Send`) bump allocator that frees everything at once via `Reset()`/`Free()`. Arena containers (`List`, `Map`, `Set`, `Text`) store `&Arena` at `New(a)` and require no individual `Free()` (the borrow checker enforces they cannot outlive `Reset()`/`Free()`).
- **Two-way composition:**
  - `arena.Alloc()` → exposes an `Arena` as `&Alloc` so linear containers (e.g., `Chan`, `HeapList`, `Box`) can live inside an arena.
  - `Arena.NewIn(a: &Alloc)` → backs an `Arena`'s chunks with any `&Alloc` (e.g., `mem.Limit` for a memory budget, `mem.Counting` for tests, `mem.Fixed` for a stack buffer, or `scratch.Alloc()` for a LIFO scratch frame that rewinds on `Free()`).

### Why Separate `List` vs. `HeapList` (and When to Accept `&Arena` vs. `&Alloc`)

- **Why two types:** Mk has no RAII destructors (`Drop`) and separates **Unique** (droppable when arena ends) from **Linear** (compiler-checked `Free` on every path):
  - `List[T]` is **Unique** and holds `&Arena`: ergonomic (`try xs.Push(x)`, no `Free()`), tied to the arena's lifetime (`List[T] from a`).
  - `HeapList[T]` is **Linear** and unmanaged (Zig-style): takes `a: &Alloc` on each allocating call (`try xs.Push(a, x)`) and requires `xs.Free(a)` on every path (`defer`/`onerr`), so it can outlive any arena and move across tasks without leaking.
  - Merging them into one type would either force `defer xs.Free(a)` on every arena-backed list or allow heap lists to leak silently.
- **Function parameter rule of thumb:**
  - **Accept `&Arena` by default** for scoped/request/parse/temp work where results die with the caller's arena.
  - **Accept `&Alloc`** when returning long-lived/independently freed data (`HeapList`/`Box`/`Chan`), high-churn state that must reclaim memory, data sent across tasks (`Arena` is not `Send`), or when callers need custom `std.mem` allocators (`Limit`, `Counting`, `FixedHeap`).
  - **Accept both (`out: &Alloc, scratch: &Arena` or `out: &Arena, scratch: &Arena`)** when building a long-lived output using lots of temporary intermediate allocations.
- **Memory-usage trade-off vs. C/Rust (`malloc`/`Drop`):**
  - *Higher peak RAM when:* loops/pipelines dump temporaries into a long-lived arena without a scratch frame; `List`/`Map` resizes abandon old buffers in the arena (~2× geometric growth until reset); many small arenas hold chunk slack (4 KiB–1 MiB); or high-churn caches never reset.
  - *Same or lower RAM when:* workloads are request/batch-scoped or allocate many small nodes (AST/JSON/parse trees), where bump allocation avoids per-object `malloc` headers/size-class fragmentation.
  - *Mk mitigations:* LIFO scratch frames (`Arena.NewIn(scratch.Alloc())`), `arena.Reset()` per turn, `arena.Trim()` when idle, separating `out` vs. `scratch` arenas, and using `Heap*` / `mem.Pool[T]` for high-churn state.

### PL Theory & Language Parallels for `from x`

In PL design, `from x` (along with `into` and `ends`) is a **parameter-based lifetime dependency** (related to **reachability types**, **capture tracking**, and **second-class references**):

| Language / Paper | Mechanism | Similarity |
|---|---|---|
| **Swift** (SE-0446 / SE-0447, 2024–2025) | Lifetime dependencies (`dependsOn(x)` / `@_lifetime(borrow x)`) | Closest mainstream match: ties non-escapable return values (e.g., `Span`) directly to parameter names without `'a` generics. |
| **Scala 3 / Academic PL** (Bao et al. OOPSLA 2021; Odersky et al. TOPLAS 2023) | Reachability Types & Capture Checking (`T^{x}`) | Tracks captured/reachable variables directly in types instead of abstract region variables. |
| **D** (DIP1000) | `return ref` / `return scope` parameters | Marks parameters whose lifetime flows into the return value without lifetime generics. |
| **C++** (Clang / Lifetime Profile) | `[[clang::lifetimebound]]` | Marks parameters borrowed by the return value (static-analysis check rather than full soundness). |
| **Foundational** (Tofte & Talpin 1994; Cyclone 2002; Osvald et al. OOPSLA 2016) | Region-based memory & 2nd-class references | Lexical/parameter-scoped borrows avoiding full first-class lifetime polymorphism. |

**Trade-off vs. Rust (`<'a>`):** Parameter-named flows (`from x`, `into self`) keep signatures much simpler and easier to infer, at the cost of less expressiveness for complex multi-lifetime struct graphs.

## Mk vs. CleverLang: Memory Management & Ownership

Both Mk and [CleverLang](cleverlang.md) eliminate GC and Rust-style `'a` lifetime annotations, but they make opposite bets on how borrows and allocation work:

| Dimension | Mk (`mk 0.12.0`) | CleverLang (Beta v0.1) |
|---|---|---|
| **How `'a` lifetimes are avoided** | **First-class borrows** with parameter flow clauses (`from x`, `into self`, `ends self`), inferred inside modules and explicit on exports. | **Second-class borrows** (`&T`, `&mut T` can only pass *down* the call stack—never stored in structs/collections or returned). |
| **Allocation model** | **Zero hidden allocation:** pass `&Arena` or `&Alloc` explicitly (`List` in arena, `HeapList` on heap). | **Implicit heap allocation** inside CoW value collections (`Buf<T>`, `Map<K, V>`, `Bytes`, `String`). |
| **Deallocation / resource safety** | **Arenas** (bulk `Free`/`Reset`, borrow-checked via `ends self` / `E0503`) + **true linear types** (must be consumed once on every path via `defer`/`onerr`; `E0401`/`E0402`). No RAII destructors. | **Automatic refcounting / CoW drops** on value collections; uniquely owned buffers (`rc == 1`) mutate in place. |
| **Sharing data** | Shared borrows (`&T`), `FrozenArena`, or `std.sync.Shared[T]` (explicit RC). | `.share()` ($O(1)$ refcount bump + **Copy-on-Write** on mutation if `rc > 1`). |
| **Shared mutable state** | Explicit interior mutability: `&Cell[T]` (single-task), `&atomic.AtomicInt`, `&Mutex[T]`. | Avoided behind `&this`; use owning arenas + integer handles/IDs or pass `&mut` down the stack. |
| **Zero-copy views, cursors & `dyn` borrows** | **Supported natively:** `view` / `mut view` structs, returning borrowed slices (`from a`), `SplitAt`, and `gen dyn.Of(I)` fat pointers borrowing stack locals. | **Disallowed directly:** must use `(offset, len)` spans, CoW `.share()` slices, index ranges, or handle tables. |
| **Hidden performance cliff** | None from copying (allocations and copies are explicit), though arena lifetime planning is manual. | Accidental `rc > 1` silently turns $O(1)$ in-place mutations into $O(N)$ CoW copies. |
| **Verification trade-off** | Prioritizes low-level systems expressiveness + **deterministic simulation** (`std.sim`) & **effect checks** (`noalloc`, `nosuspend`). | Second-class borrows + value semantics keep `&mut` pure enough for **formal `law`/`proof`** (SMT/Lean) and `Secret<T>` constant-time checks. |

**Mental model:** Mk is closer to **Zig + Rust** (explicit allocators/arenas, linear types, zero-copy borrowed views, flow clauses), while CleverLang is closer to **Hylo/Swift + Dafny/Lean** (CoW value semantics, second-class borrows, formal verification).

## Patterns Hard or Impossible in Mk

Mk intentionally omits features that hide allocation, control flow, or lifetimes. As a result, several common patterns cannot be written directly and must be reshaped:

| Pattern / Idiom | Why It's Hard or Impossible in Mk | Typical Mk Workaround |
|---|---|---|
| **First-class capturing closures, currying & lazy iterator chains** | `fn(...)` values are stateless C-ABI pointers (`E0609` on capture); no closures as values and no Rust-style lazy iterator adapters. | Inline `const fn` callbacks (non-escaping), `(fn, state)` structs, `interface` + `gen dyn.Of(I)`, or explicit `for` loops. |
| **Multi-lifetime structs & variance** | Mk tracks **one set of loans per value** (no `<'a, 'b>` per-field lifetimes or variance), so references from unrelated owners in one struct merge their loans. | Keep borrows in separate locals/structs, or place co-living data in a shared arena. |
| **Self-referential structs & intrusive cyclic graphs** | No `Pin`, no shared mutable aliasing, and arrays/slices borrow as one place unless split with `SplitAt`. | Owning arena + integer/generational indices, `&Cell[T]` for single-task links, or `unsafe`. |
| **RAII drop guards & panic-unwind cleanup** | No implicit destructors (`Drop`) and no panic unwinding; linear values must be consumed explicitly on every path. | Explicit `defer` / `onerr`, arena bulk-free, and language-level `scope` blocks for tasks. |
| **Detached background goroutines** | Strict structured concurrency: tasks only spawn inside a `scope` that joins them before exiting. | Run background workers in a long-lived top-level `scope` and cancel via `Scope` / `Io`. |
| **Ambient globals / hidden allocation / DI containers** | No global allocator, no implicit `context`, and no ambient I/O—capabilities (`&Arena`, `&Alloc`, `Io`) must be passed explicitly. | Group capabilities into a single context struct passed down the call stack. |
| **High-churn long-lived graphs in default containers** | Default `List`/`Map`/`Text` live in arenas that only release on `Reset()`/`Free()`, so unbounded churn leaks until reset. | Use linear `HeapList`/`HeapMap`/`Box` (with explicit `Free(a)`) or `std.mem` pools/generations. |
| **OOP inheritance, duck-typed generics & proc macros** | No classes/inheritance, no Go-style implicit interfaces, no Zig `anytype`, no procedural macros, and no cyclic module imports. | Composition, `enum`s, explicit `impl` + `gen dyn.Of(I)`, and typed compile-time `gen` generators. |

## Notable Compiler Details Observed

- **Borrow-checker precision without lifetimes:** Pushing `CounterDyn.Of(mut c1)` (borrowing stack-local `c1`) into a `List[CounterDyn].New(sys.arena)` was immediately rejected with `E0505 outlives-owner` because `sys.arena` outlives `Main`. Using a stack array `[2]CounterDyn` resolved it cleanly.
- **Strict style & syntax checks:**
  - `E0207 naming` enforces `snake_case` for locals/params as a hard compile error (e.g., `atMost10` and `_x` are rejected).
  - `E1206` rejects C-style `for` loops (use `for i in 0..n`).
  - Records require named fields (e.g., `(first: int, second: int)` rather than `(int, int)`).
- **Container quirk:** `mk query sig CountWords --root words.mk` exited with code `137` (`SIGKILL` / OOM) in this container, while `mk run` and `mk test` ran smoothly.
