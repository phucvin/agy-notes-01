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

---

## Local Verification (`safe-c-v0.5.10`, Linux `aarch64`): Containers of References & Closures

Tested locally using `safecc -fsyntax-only` and `safec++ -fsyntax-only` from `safe-c-v0.5.10` (`safe-c-linux-arm64.tar.gz`).

### Summary Matrix

| Pattern | Safe C (`safecc`) | Safe C++ (`safec++`) |
| --- | --- | --- |
| Ordinary struct / array of raw borrows | **Rejected** (`int *p;` in struct, `int *arr[2]`, `calloc` of `int *`, and `struct _View views[2]` all rejected) | **Rejected** (`std::vector<int*>` banned; taking `&x` banned) |
| Stack-scoped view struct | **Accepted** (`struct _View` as local/param; UAF after `free()` rejected) | **Accepted** (`[[gsl::Pointer]]`, `std::span`, `std::string_view`) |
| Vector of standard views (`std::vector<std::string_view>`) | N/A | **Accepted & borrow-checked** (rejects shorter-lived `inner` via `-Wlifetime-safety-use-after-scope` and rejects mutating `s += ...` before reading `views[0]`) |
| Index-based arena / table | **Accepted** (`int pool[3]` + `size_t refs[2]`) | **Accepted** (`std::vector<int> pool` + `std::vector<size_t> refs`, safe across `push_back`) |
| Synchronous closure-like / local lambda | **Accepted** (`struct _View closure_view { step_fn fn; struct counter *ctx; }`) | **Accepted** (local mutating `[&]` lambda called directly; read-only `[&]` lambda passed to STL algorithms) |
| Stored / escaping stateful callable | **Accepted** (`struct owned_cb { step_fn fn; struct counter *_Owned _Nullable ctx; }`, freed via `free(_Take(cb.ctx))`; plain `free(cb.ctx)` rejected) | **Rejected** for `[&]` in `std::function` or returning `[&]` lambda; **Accepted** for `std::vector<std::function<...>>` capturing by value (including `std::shared_ptr<T>` for shared mutable state) |

### Verified Code Examples & Workarounds

#### 1. Safe C: Containers of References

```c
// REJECTED: ordinary struct with borrow, array of borrows, or array of _View
struct holder { int *p; };                 // error: 'p' stores a borrow...
int *arr[2] = { &a, &b };                  // error: this array holds pointers that are not owners
struct int_view views[2] = { {&a}, {&b} }; // error: a '_View' is not kept in an array or behind a pointer
```

**Workarounds (accepted):**
```c
// (a) Single stack-scoped _View (local or parameter)
struct _View pair_view { const int *a; const int *b; };
static int sum_view(struct pair_view v) { return *v.a + *v.b; }

// (b) Owning array + index table
int pool[3] = { 10, 20, 30 };
size_t refs[2] = { 0, 2 };
int total = pool[refs[0]] + pool[refs[1]];
```

#### 2. Safe C: Closure-Like Callbacks

```c
struct counter { int n; };
typedef int (*step_fn)(struct counter *ctx, int delta);
static int add_step(struct counter *ctx, int delta) { ctx->n += delta; return ctx->n; }

// (a) Synchronous stack-only closure via _View (ACCEPTED)
struct _View closure_view { step_fn fn; struct counter *ctx; };

// (b) Stored / escaping closure via _Owned ctx (ACCEPTED)
struct owned_cb { step_fn fn; struct counter *_Owned _Nullable ctx; };
// ...
struct owned_cb cb = { add_step, c };
int r = cb.ctx ? cb.fn(cb.ctx, 3) : 0;
free(_Take(cb.ctx)); // plain free(cb.ctx) is REJECTED
```

#### 3. Safe C++: Containers of References

```cpp
// REJECTED: std::vector<int*> (and mutating s after pushing into std::vector<std::string_view>)
std::vector<int*> refs; // error: variable whose type holds a borrow inside a class is not allowed

// ACCEPTED (1): std::vector<std::string_view> when owners outlive views and aren't mutated
std::string s = "hello";
std::vector<std::string_view> views;
views.push_back(s);
int len = static_cast<int>(views[0].size());

// ACCEPTED (2): Index-based arena (survives reallocation)
std::vector<int> pool = { 10, 20, 30 };
std::vector<std::size_t> idx = { 0, 2 };
pool.push_back(40);
int sum = pool[idx[0]] + pool[idx[1]];
```

#### 4. Safe C++: Closures & `std::function`

```cpp
// REJECTED: reference-capturing lambda in std::function, or returning [&] lambda
std::function<int(int)> bad = [&](int d) { total += d; return total; };
// error: a std::function holding a reference, view, iterator or a lambda that borrows is not allowed

// ACCEPTED (1): Local mutating [&] lambda called directly in scope
int total = 0;
auto bump = [&](int d) { total += d; return total; };
int r = bump(3) + bump(4);

// ACCEPTED (2): Stored heterogeneous callables with shared mutable state via std::shared_ptr
auto shared_total = std::make_shared<int>(0);
std::vector<std::function<int(int)>> cbs;
cbs.push_back([shared_total](int x) { *shared_total += 1; return x + 3; });
cbs.push_back([shared_total](int x) { *shared_total += 1; return x * 2; });
int out = cbs[0](10) + cbs[1](10) + *shared_total; // 35
```
*(Passing a mutable-ref lambda like `[step](int& tot, int x)` to `cbs.push_back(...)` was also rejected by `safec++` with `a callable of two or more writable reference parameters handed to a library function is not allowed`.)*
