# Safe C Project (`safe-c-project`)

- **Date:** 2026-12-13
- **Site:** https://safe-c-project.github.io/
- **Repository:** https://github.com/safe-c-project/safe-c
- **Install:** GitHub releases or `brew install safe-c-project/tap/safe-c` (also has a browser playground on the site)

## Overview

The **Safe C Project** is an open-source Clang/LLVM-based toolchain (`safecc` for C, `safec++` for C++) designed to bring **Rust-level memory safety guarantees** to standard C and C++ codebases without breaking the C ABI or introducing a garbage collector.

- **Target guarantees:** Prevents use-after-free, double-free, out-of-bounds memory access, null pointer dereferences, and thread data races—either rejecting violations at compile time or panicking/trapping safely at runtime before memory corruption occurs.
- **Incremental adoption:** Because it preserves the standard C ABI, safety can be adopted **file-by-file**, linking safe translation units directly with legacy C/C++ code (and CI can run `safecc -fsyntax-only` / `safec++ -fsyntax-only`).

### Two Tracks

1. **Safe C (`safecc` / `-fsafe-c`):**
   - Built on Apple's `-fbounds-safety` work, flow-sensitive null-safety analysis (pointers are non-null by default unless marked `_Nullable`), and explicit ownership/borrowing annotations via `<safec.h>`.
2. **Safe C++ (`safec++` / `-fsafe-cxx`):**
   - Requires **no new annotations**; enforces an allowlisted, provably safe subset of C++20 built around native ownership idioms (`std::unique_ptr`, `std::move`, standard containers).
   - Uses strict Clang lifetime analysis and hardened `libc++` bounded iterators to catch dangling references, iterator invalidation, use-after-move, and data races, plus runtime checks for bounds, empty `std::optional`, and signed overflow.

## Ownership & Borrowing Annotations in Safe C (`safec.h`)

Standard C has no built-in concept of ownership or lifetimes, so Safe C adds lightweight annotations unified in a single dependency-free header (`safec.h`):

- **`_Owned` (unique ownership / move-only):** Marks a pointer (local, struct field, parameter, or return value) as the sole owner of a heap allocation, responsible for freeing it (analogous to `std::unique_ptr` / `Box<T>`). Cannot be silently copied or aliased; passing an `_Owned` parameter transfers ownership to the callee.
- **`_Take(place)` (explicit ownership transfer):** Moves an `_Owned` pointer out of a variable or struct field and leaves `NULL` in its place:
  ```c
  struct node *_Owned n = _Take(list->head);
  ```
  Writing `(void)_Take(p)` explicitly drops/releases ownership. The compiler tracks move state across control flow to reject use-after-move and double-free at compile time.
- **Unannotated pointers = borrows:** Regular pointers without `_Owned` are treated as temporary, non-owning borrows tied to an owner's lifetime, checked via flow-sensitive lifetime/nullability/bounds analysis.
- **`_View` (borrowed structs / slices):** Marks a `struct` holding borrowed (non-owning) pointers (e.g., slices, spans, iterators). `_View` structs are kept stack-scoped and cannot escape into heap-owned structures, preventing dangling references.
- **Zero lock-in:** Under stock GCC, Clang, or MSVC (without `-fsafe-c`), `safec.h` expands these annotations to no-ops/standard macros so the exact same C99 source compiles cleanly with standard toolchains.

## 3-Way Comparison: Safe C vs. Mk-Lang vs. CleverLang

All three avoid garbage collection and Rust-style `<'a>` lifetime generics, but make very different bets:

| Dimension | Safe C (`safe-c-project`) | Mk-Lang ([mk-lang.md](mk-lang.md)) | CleverLang ([cleverlang.md](cleverlang.md)) |
| --- | --- | --- | --- |
| **Starting point** | Retrofits C/C++ via a Clang/LLVM fork; preserves C ABI and degrades cleanly to standard C (`safec.h`). | Clean-slate compiled language (pure-Go compiler → LLVM IR + `clang`/`lld`). | Clean-slate compiled language (native ARM64/x86-64, C11, Wasm, JS, Metal/CUDA). |
| **How `'a` lifetimes are avoided** | Flow-sensitive borrow/lifetime tracking on plain pointers + stack-bound `_View` structs. | **First-class borrows** (`&T`, `mut T`) with **parameter-named flow clauses** (`from x`, `into self`, `ends self`), inferred inside modules and explicit on exports. | **Second-class borrows** (`&T`, `&mut T` only pass *down* the call stack—never stored in structs/collections or returned). |
| **Ownership & allocation** | Manual C allocation (`malloc`/`free`) made move-only via `_Owned` + `_Take(place)` (or `std::unique_ptr` in Safe C++). | **Zero hidden allocation:** explicit `&Arena`/`&Alloc`, bulk arena `Free`/`Reset` (borrow-checked via `ends self`), and **true linear types** (`defer`/`onerr`; no RAII destructors). | **Implicit heap allocation** in CoW value collections (`Buf<T>`, `Map<K, V>`, `String`) with automatic refcount drops (`rc == 1` mutates in place; `rc > 1` copies on write). |
| **Borrowed views & containers of refs** | `_View` structs hold borrowed pointers on the stack; cannot escape into heap-owned structs. | **Supported natively:** `view`/`mut view` structs, returning borrowed slices (`from a`), `gen dyn.Of(I)` stack fat pointers, and containers of refs (`List[&int]`, `[N]CounterDyn`) via `into self`. | **Disallowed directly:** use `(offset, len)` spans, `.share()` CoW slices, or owning arenas + integer handles. |
| **Shared mutable state** | Standard C concurrency primitives checked for data-race freedom; single-owner `_Owned`. | Explicit interior mutability: `&Cell[T]` (single-task), `&atomic.AtomicInt`, `&Mutex[T]`. | Avoided behind `&this`; use arena + handle indices or pass `&mut` down the stack. |
| **Bounds & extra guarantees** | `-fbounds-safety` + non-null-by-default (`_Nullable`) + runtime traps on violation. | Explicit capabilities (`Main(sys: &System)`), static effect guarantees (`noalloc`, `nosuspend`, `noblock`, `nopanic`, etc.), and **deterministic schedule replay** (`std.sim`). | Built-in **formal verification** (`law`/`proof` via bit-vector/SAT + Lean kernel), constant-time crypto (`Secret<T>`), and recursive capability budgets (`clever.toml`). |
| **Mental model** | **Hardened C/C++** (incremental file-by-file safety over legacy code). | **Zig + Rust** (explicit allocators/arenas, linear types, zero-copy views, flow clauses). | **Hylo/Swift + Dafny/Lean** (CoW value semantics, second-class borrows, formal proofs). |

### Key Takeaways
- **Safe C vs. Mk-Lang:** Both support stack-scoped borrowed structs (`_View` vs. `view`/`mut view`) and explicit ownership transfers (`_Take` vs. linear values + `ends self`). Mk's parameter flow clauses (`from x`, `into self`) enable returning borrowed views and storing references in containers (`List[&T]`, `[N]CounterDyn`) cleanly without `'a` generics, whereas Safe C's primary advantage is zero-rewrite, ABI-preserving adoption in existing C/C++ codebases.
- **Safe C / Mk-Lang vs. CleverLang:** Safe C and Mk keep explicit zero-copy borrowing and manual/arena allocation control central. CleverLang sacrifices stored/returned borrows and explicit allocators so `&mut` remains simple enough for built-in SMT/Lean formal proofs (`law`/`proof`) and CoW value semantics.
