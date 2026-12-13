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

## Notable Compiler Details Observed

- **Borrow-checker precision without lifetimes:** Pushing `CounterDyn.Of(mut c1)` (borrowing stack-local `c1`) into a `List[CounterDyn].New(sys.arena)` was immediately rejected with `E0505 outlives-owner` because `sys.arena` outlives `Main`. Using a stack array `[2]CounterDyn` resolved it cleanly.
- **Strict style & syntax checks:**
  - `E0207 naming` enforces `snake_case` for locals/params as a hard compile error (e.g., `atMost10` and `_x` are rejected).
  - `E1206` rejects C-style `for` loops (use `for i in 0..n`).
  - Records require named fields (e.g., `(first: int, second: int)` rather than `(int, int)`).
- **Container quirk:** `mk query sig CountWords --root words.mk` exited with code `137` (`SIGKILL` / OOM) in this container, while `mk run` and `mk test` ran smoothly.
