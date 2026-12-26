# JZ (JavaScript Zero) — JS-to-Wasm AOT Compiler

- **Site:** [jz.js.org](https://jz.js.org/) (REPL: [jz.js.org/repl](https://jz.js.org/repl/))
- **Repo:** [`dy/jz`](https://github.com/dy/jz) (author: Dmitry Iv, MIT, v1.0.x)
- **Date:** 2026-12-25

---

## 1. Overview

**JZ (JavaScript Zero)** is an ahead-of-time (AOT) **JavaScript-to-WebAssembly** compiler that compiles plain, **untyped** JavaScript directly to fast, minimal `.wasm` modules—with **no embedded JS engine**, **no garbage collector**, and **no TypeScript/AssemblyScript type annotations**.

- **Strict subset (`JZ ⊂ JS`)**: Valid JZ is valid JavaScript. Removing the compile step leaves the exact same `.js` file runnable in any standard JS engine.
- **Self-hosting**: JZ can compile itself to Wasm (continuously verified via `npm run test:self`).
- **Native path**: Emitted `.wasm` can also be compiled to native binaries via `wasm2c` + `clang -O3`, or targeted at standalone WASI (`--host wasi`).

### Workload Fit

| Good for | Not for |
| :--- | :--- |
| DSP, audio, synthesis | UI, DOM, frontend state |
| Images, video, pixels | Network, hot I/O, HTTP serving |
| Simulation, physics, games | Dynamic object models, monkey-patching (`eval`, `Proxy`, `with`) |
| Parsers, codecs, compression | Allocation-heavy, long-lived object graphs |
| Scientific, numeric, edge ML | Security-sensitive cryptography, arbitrary-precision integers |
| Hashing, checksums, RNG | Tiny calls where JS/Wasm boundary overhead dominates |

### Comparison with Alternatives
- **vs. AssemblyScript**: AS requires a TypeScript-like dialect with explicit Wasm types (`i32`, `f64`) that cannot run natively as JS. JZ compiles unmodified JS and is ~20% smaller at `-Os` (geomean ~0.80×) while keeping JS bounds checks.
- **vs. Javy / QuickJS-in-Wasm / Static Hermes**: Those bundle an interpreter or runtime + GC into the output. JZ ships no engine runtime in its `.wasm`.
- **vs. Porffor / `scriptc`**: Porffor targets broad JS coverage (AOT JS→C/native); `scriptc` uses TS annotations → LLVM. JZ is Wasm-first and infers types from untyped JS.
- **vs. V8 / JSC**: JZ beats JS JITs (~2× average on its numeric corpus) by doing whole-program AOT type inference, fixed layouts, direct calls, auto-SIMD, and zero GC pauses without JIT warm-up.

---

## 2. Compilation Pipeline (JS → Wasm)

Built on `subscript`/`jessie` (parsing) and `watr` (WAT optimization & binary emission):

```text
JS Source
  │
  ▼  1. Parse (subscript / jessie)
Raw AST (expression-oriented nested arrays: [op, ...args])
  │
  ▼  2. Desugar (liftIIFEs → jzify → liftCalled)
Minimal Core AST (arrow functions, let/const, if)
  │
  ▼  3. Prepare, Pre-eval & Normalize (src/front.js)
Prepared AST (bundled ES modules, fixed object schemas, canonical loops)
  │
  ▼  4. Whole-Program Type Inference & Narrowing Fixpoint (src/compile/)
Typed ValueReps (unboxed i32/f64, typed pointers, or NaN-boxed fallbacks)
  │
  ▼  5. IR Emission, JZ Optimizations & Linking (src/optimize/, src/link/)
WAT S-Expression IR (auto-SIMD v128, LICM, arena rewinds, tree-shaking)
  │
  ▼  6. Backend Optimization & Codegen (watr)
.wat text (watr/print) or .wasm binary (watr/compile)
```

### Stage Details
1. **Parse (`subscript`/`jessie`)**: Produces a compact nested-array AST (`[op, ...args]`).
2. **Lambda-lifting & `jzify`**: User arrow IIFEs are lifted into direct typed calls (avoiding closures and letting SIMD flow through). `jzify` lowers `var`, `function`, `class`, `switch`, etc. into a small core of arrow functions, `let`/`const`, and `if`.
3. **Prepare, Pre-eval & Normalize**:
   - Rejects unsupported dynamic features (`eval`, `Function`, `with`, `Proxy`, `Reflect`, runtime prototype-chain mutation, computed `import()`).
   - Bundles static ES `import`/`export` graphs into a single compilation unit.
   - **Fixed object shapes (schemas)**: Registers compile-time layouts for object literals and classes so field accesses become fixed memory slot offsets.
   - Folds constants (at `'speed'`, compile-time arithmetic chains fold in exact rationals before rounding once) and normalizes loops to one canonical form.
4. **Whole-Program Type Inference (`src/compile/`, `src/reps.js`)**:
   - Infers concrete types (`i32`, `f64`, `Float32Array`, object schema IDs, integer ranges) from usage evidence: literals, loop counters, bitwise ops, typed arrays, and method calls (e.g., `s.charCodeAt(0)` implies `i32` return and string receiver).
   - **NaN-boxing fallback**: Polymorphic or ambiguous values fall back to a 64-bit NaN-boxed `f64` encoding a 4-bit `PTR.*` tag, `aux` metadata (schema ID / element type / `funcIdx`), and a 32-bit linear-memory offset, handled by runtime helpers inside the Wasm module. `--why` reports dynamic fallbacks and scalar loops.
5. **IR Emission, JZ Optimizations & Linking**:
   - Emits `watr` S-expression IR (`['module', ...sections]`).
   - Runs JZ passes: address CSE, LICM, integer narrowing, devirtualization, peephole rewrites, and **auto-vectorization** (lowering eligible loops to Wasm SIMD `v128` / relaxed SIMD).
   - Link/tape passes insert loop rotations, scope/loop memory rewinds, and tree-shake unreachable stdlib/runtime code (pure numeric modules ship with **no linear memory and no allocator**).
6. **Backend Optimization & Codegen (`watr`)**:
   - Runs `watr`'s generic optimization fixpoint (CSE, DCE, constant folding, inlining, local coalescing) once, followed by narrow JZ proof repairs, then prints `.wat` or compiles `.wasm`.

---

## 3. Memory Management

JZ uses neither a tracing GC thread nor a `malloc`/free-list allocator. Instead, it layers **four mechanisms** on top of a linear-memory bump allocator.

### Layer 0: Bump Allocator (`$__heap`, `$__alloc`)
- Heap-using modules allocate by advancing a single 8-byte-aligned bump pointer `$__heap`.
- **Small-string optimization (SSO)**: ASCII strings up to 6 bytes (`MAX_SSO = 6`) pack inline inside the 64-bit NaN-box without touching the heap.
- **Growth forwarding**: Resizable containers (`Array`, `Hash`, `Set`, `Map`) allocate a larger block at the top of the heap and leave a forwarding stub at the old address.

```wat
(global $__heap (mut i32) (i32.const 1024))

(func $__alloc (param $bytes i32) (result i32)
  (local $ptr i32)
  (local $end i32)
  (local.set $ptr (global.get $__heap))
  (local.set $end
    (i32.and (i32.add (i32.add (local.get $ptr) (local.get $bytes)) (i32.const 7))
             (i32.const -8)))
  (if (i32.gt_u (local.get $end) (i32.shl (memory.size) (i32.const 16)))
    (then (call $__grow_or_throw (local.get $end))))
  (global.set $__heap (local.get $end))
  (local.get $ptr)
)
```

### Layer 1: Scope-Based Arena Rewind ($O(1)$ Temporary Cleanup)

#### Function-level rewind (`src/optimize/arena-rewind.js`)
- **Static proof (unconditional)**: If a function returns a non-pointer scalar and cannot write to globals, older arguments, or host imports, it saves `$__heap` on entry and restores it unconditionally on return.

```js
export function dist(x, y) {
  const p = { x, y }
  return Math.hypot(p.x, p.y)
}
```

```wat
(func $dist (param $x f64) (param $y f64) (result f64)
  (local $mark i32) (local $p i32) (local $res f64)
  (local.set $mark (global.get $__heap))
  (local.set $p (call $__alloc (i32.const 16)))
  (f64.store offset=0 (local.get $p) (local.get $x))
  (f64.store offset=8 (local.get $p) (local.get $y))
  (local.set $res (call $__hypot (f64.load offset=0 (local.get $p)) (f64.load offset=8 (local.get $p))))
  (global.set $__heap (local.get $mark))   ;; O(1) free of all temporaries
  (local.get $res)
)
```

- **Runtime escape watermark (`$__esc`)**: When a function *might* escape depending on runtime control flow, `$__esc` tracks the lowest address written by any escape (`0xFFFFFFFF` = none; `0` = global/host). On return, if `$__esc >= $mark`, all writes stayed inside the frame's temporary arena, so `$__heap` is rewound.

```js
let saved = null
export function maybeKeep(flag, x) {
  const tmp = { x }
  if (flag) saved = tmp
  return tmp.x * 2
}
```

```wat
(global $__esc (mut i32) (i32.const -1))

(func $maybeKeep (param $flag f64) (param $x f64) (result f64)
  (local $mark i32) (local $prev_esc i32) (local $tmp i32) (local $res f64)
  (local.set $mark (global.get $__heap))
  (local.set $prev_esc (global.get $__esc))
  (global.set $__esc (i32.const -1))

  (local.set $tmp (call $__alloc (i32.const 8)))
  (f64.store (local.get $tmp) (local.get $x))
  (if (f64.ne (local.get $flag) (f64.const 0))
    (then
      (global.set $saved (local.get $tmp))
      (global.set $__esc (i32.const 0))))

  (local.set $res (f64.mul (f64.load (local.get $tmp)) (f64.const 2)))
  (if (i32.ge_u (global.get $__esc) (local.get $mark))
    (then (global.set $__heap (local.get $mark))))
  (global.set $__esc
    (select (global.get $__esc) (local.get $prev_esc)
            (i32.lt_u (global.get $__esc) (local.get $prev_esc))))
  (local.get $res)
)
```

#### Per-iteration loop rewind (`src/optimize/loop-rewind.js`)
If a loop iteration allocates temporaries that do not escape the iteration, JZ saves `$__heap` once before the loop and restores it at the top of each iteration:

```js
export function sumNorms(n) {
  let total = 0
  for (let i = 0; i < n; i++) {
    const pair = [i, i + 1]
    total += pair[0] + pair[1]
  }
  return total
}
```

```wat
(func $sumNorms (param $n i32) (result f64)
  (local $i i32) (local $total f64) (local $lrw0 i32) (local $pair i32)
  (local.set $lrw0 (global.get $__heap))
  (block $break
    (loop $cont
      (global.set $__heap (local.get $lrw0))   ;; rewind every iteration
      (br_if $break (i32.ge_s (local.get $i) (local.get $n)))
      (local.set $pair (call $__alloc_arr2 (local.get $i) (i32.add (local.get $i) (i32.const 1))))
      (local.set $total (f64.add (local.get $total) (call $__sum_pair (local.get $pair))))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $cont)))
  (local.get $total)
)
```

### Layer 2: Precise Sliding Compaction (`module/core/compact.js`, `src/optimize/loop-compact.js`)
Reclaims dead blocks left behind when persistent or loop-carried state is replaced (`state = { ...state, x }`, `acc = acc.slice(0, 100) + 'b'`).

- **Triggers**:
  - **Between calls** (JS host wrapper): when kept memory above the floor exceeds **2× last walked live size + 64 KiB**.
  - **Inside loops (`loop-compact`)**: when memory above the loop's floor exceeds **2× last walked live size + 16 MB**.
  - **Near memory cap** (`memory: { maximum }` or wasm32 4 GiB): tightens to every **1/8×** of the live walk.
- **5 compaction phases** (using scratch space above `$__heap`):
  1. **Precise mark**: DFS from roots (module globals, live locals in loop compaction, escape log) using compiler-emitted layout tables (`__gc_tbl`) to distinguish raw number slots from pointers; sets a live bit per word above the floor.
  2. **Prefix counts**: Computes prefix sums of live bits for $O(1)$ forwarding (including interior pointers like string slices and typed views).
  3. **Pointer update**: Rewrites every pointer in live blocks, roots, and forwarding stubs in place.
  4. **Slide**: Moves contiguous live runs down to the floor, preserving allocation order.
  5. **Rehash**: Rebuilds identity-keyed `Set`/`Map` tables whose keys moved and clears address-keyed caches.
- **Opt-out / exclusions**: Off with `optimize: { compact: false }` and by default at `optimize: 'size'`; never runs on imported or shared memories.

```js
export function repeatStr(n) {
  let acc = 'a'
  for (let i = 0; i < n; i++) acc = acc.slice(0, 100) + 'b'
  return acc.length
}
```

```wat
(func $repeatStr (param $n i32) (result i32)
  (local $i i32) (local $acc f64) (local $floor i32) (local $limit i32)
  (local.set $acc (call $__str_lit_a))
  (local.set $floor (global.get $__heap))
  (local.set $limit (i32.add (local.get $floor) (i32.const 16777216)))
  (block $break
    (loop $cont
      (br_if $break (i32.ge_s (local.get $i) (local.get $n)))
      (if (i32.gt_u (global.get $__heap) (local.get $limit))
        (then
          (call $__gc_push_root (local.get $acc))
          (call $__gc_compact (local.get $floor))
          (local.set $acc (call $__gc_pop_root))
          (local.set $limit (call $__gc_next_limit (local.get $floor)))))
      (local.set $acc (call $__str_concat (call $__str_slice (local.get $acc) (i32.const 0) (i32.const 100)) (call $__str_lit_b)))
      (local.set $i (i32.add (local.get $i) (i32.const 1)))
      (br $cont)))
  (call $__str_len (local.get $acc))
)
```

### Layer 3: Host Pinning, The Floor & `memory.reset()`
- **Nothing the host holds moves**: Host allocations (`memory.Float32Array(n)`, `memory.Array(...)`) and handles returned to JS (typed views, closures, host-import args) pin the compaction floor above them. Allocate long-lived buffers *before* churning workloads.
- **View detachment protection**: Once the host reads a view (`memory.read`), compaction avoids calling `memory.grow` so JS `ArrayBuffer` views stay attached.
- **`memory.reset()`**: Instantly rewinds the heap back to post-instantiation state between batches.

### Layer 4: Zero-Alloc Fixed-Memory Mode (`memory: { fixed: ['process'] }`)
For real-time DSP/audio callbacks, `src/compile/fixed-memory.js` statically verifies that the final Wasm call graph of named exports has **zero heap allocation, zero memory growth, zero host calls, zero recursion, and no reachability tracing** (compile error with failing call path if violated). Non-escaping constant-size local typed arrays (≤ 64 KiB) are promoted to reusable **static scratch slots** shared across disjoint lifetimes:

```js
// { memory: { fixed: ['process'] } }
export function process(a) {
  const tmp = new Float32Array(128)
  for (let i = 0; i < 128; i++) tmp[i] = a[i] * 0.5
  for (let i = 0; i < 128; i++) a[i] = tmp[127 - i]
}
```

```wat
;; tmp lives at static offset 1024..1536 — no $__alloc, no $__heap, no memory.grow
(func $process (param $a_ptr i32)
  (local $i i32)
  (memory.fill (i32.const 1024) (i32.const 0) (i32.const 512))
  (loop $L1
    (f32.store (i32.add (i32.const 1024) (i32.shl (local.get $i) (i32.const 2)))
      (f32.mul (f32.load (i32.add (local.get $a_ptr) (i32.shl (local.get $i) (i32.const 2))))
               (f32.const 0.5)))
    (local.set $i (i32.add (local.get $i) (i32.const 1)))
    (br_if $L1 (i32.lt_u (local.get $i) (i32.const 128))))
  (local.set $i (i32.const 0))
  (loop $L2
    (f32.store (i32.add (local.get $a_ptr) (i32.shl (local.get $i) (i32.const 2)))
      (f32.load (i32.add (i32.const 1024) (i32.shl (i32.sub (i32.const 127) (local.get $i)) (i32.const 2)))))
    (local.set $i (i32.add (local.get $i) (i32.const 1)))
    (br_if $L2 (i32.lt_u (local.get $i) (i32.const 128))))
)
```

### Memory Summary by Workload

| Workload | Memory behavior |
| :--- | :--- |
| Pure numeric kernel / preallocated typed arrays | **0 bytes allocated** (eligible for `memory.fixed`) |
| Temporaries in a call or loop iteration | Freed in **$O(1)$** via `$__heap` restore |
| Replaced module state across calls | At most **~2× live + 64 KiB** between compactions |
| Growing/replaced state in a long loop | At most **~2× live + 16 MB** between compactions |
| Batch processing with `memory.reset()` | Instant full rewind to post-instantiation mark |

---

## 4. Closures (`module/function.js`, `src/compile/closure-emit.js`)

### Representation & Uniform ABI
Every closure is a **64-bit NaN-boxed `f64`**:
- **Tag**: `PTR.CLOSURE` (`10`)
- **`aux`**: `funcIdx` (index into Wasm's `funcref` table)
- **`offset` (low 32 bits)**: `envPtr` (heap pointer to captured environment, or `0` if capture-free)

All closure bodies share a uniform `call_indirect` signature (`$ftN`):
```wat
(type $ftN (func (param $env f64) (param $argc i32) (param $a0 f64) ... [(param $this f64)] (result f64)))
```
*(Extra arguments past the program's max closure width spill to `$__closure_spill`.)*

### Three Capture Cases

1. **Immutable capture (by value in `env`)**:
   ```js
   export const makeAdder = (k) => (x) => x + k
   ```
   ```wat
   (table 1 funcref)
   (elem (i32.const 0) $__closure0)

   (func $makeAdder (param $k f64) (result f64)
     (local $env i32)
     (local.set $env (call $__alloc (i32.const 8)))
     (f64.store offset=0 (local.get $env) (local.get $k))
     (call $__mkptr (i32.const 10) (i32.const 0) (local.get $env)))

   (func $__closure0 (type $ftN)
     (f64.add (local.get $a0)
       (f64.load offset=0 (i32.wrap_i64 (i64.reinterpret_f64 (local.get $env))))))
   ```

2. **Mutable capture (shared heap cell)**:
   When a captured variable is reassigned, JZ boxes it into an 8-byte heap cell and stores the **cell pointer** in both the outer frame and every capturing closure's `env`:
   ```js
   export const counter = () => { let n = 0; return () => ++n }
   ```
   ```wat
   (func $counter (result f64)
     (local $cell_n i32) (local $env i32)
     (local.set $cell_n (call $__alloc (i32.const 8)))
     (f64.store (local.get $cell_n) (f64.const 0))
     (local.set $env (call $__alloc (i32.const 8)))
     (i32.store offset=0 (local.get $env) (local.get $cell_n))
     (call $__mkptr (i32.const 10) (i32.const 0) (local.get $env)))

   (func $__closure0 (type $ftN)
     (local $cell_n i32) (local $next f64)
     (local.set $cell_n (i32.load offset=0 (i32.wrap_i64 (i64.reinterpret_f64 (local.get $env)))))
     (local.set $next (f64.add (f64.load (local.get $cell_n)) (f64.const 1)))
     (f64.store (local.get $cell_n) (local.get $next))
     (local.get $next))
   ```

3. **Zero-capture / constant-folded closures**:
   `envPtr = 0`—allocates **0 bytes** (just a constant NaN-boxed `f64`), so `mk() === mk()` is `true` for capture-free closures.

### Closure Optimizations & Interop
- **Direct-call elision & IIFE lifting**: Known closure bindings bypass `call_indirect` via direct calls (and inlining); user arrow IIFEs are lambda-lifted before closure lowering.
- **Devirtualization (`src/optimize/devirt.js`)**: `constOps[i](args)` over a constant array of capture-free arrows lowers to a `br_table` of direct calls.
- **Compaction & host boundary**: Closure environments have `__gc_tbl` layout descriptors for precise compaction; closures returned to JS are wrapped by `jz/interop` and pin the heap floor below them.

---

## 5. Multi-Module Composition

### Runtime Composition (Multiple Separate `.wasm` Modules)
- **Shared linear memory (`jz.memory()` / `memory: { import: true }`)**: Modules share one `WebAssembly.Memory`, a shared heap-pointer cell at byte offset `1020`, and merged `interop.js` metadata tables so one module can read values allocated by another:
  ```js
  import jz from 'jz'
  const memory = jz.memory()
  const a = jz('export const make = () => ({ x: 10, y: 20 })', { memory })
  const b = jz('export const read = o => o.x + o.y', { memory })
  b.exports.read(a.exports.make()) // 30
  ```
- **Prebuilt `.wasm` wiring (`jz/interop`)**: Compile each module with `{ memory: { import: true } }` and connect exports to imports at instantiation time:
  ```js
  import { instantiate } from 'jz/interop'
  const memory = new WebAssembly.Memory({ initial: 2 })
  const modA = instantiate(wasmA, { memory })
  const modB = instantiate(wasmB, { memory, imports: { modA: modA.exports } })
  ```
- **Multi-threading (`memory: { shared: true }`)**: Shares a `SharedArrayBuffer`-backed memory with JS `Atomics` lowered to Wasm atomics. Numeric scalars and shared typed arrays cross threads; strings, objects, and Symbols stay instance-local.

### Static Compile-Time Bundling (Preferred for Performance)
Standard ES `import`/`export` graphs bundle into **one `.wasm` module** (`jz entry.js` on CLI, or `modules: { './dep.js': src }` in the browser), unlocking whole-program type inference, direct Wasm calls, cross-file inlining, auto-SIMD, and compaction.

### Caveats for Separate Runtime `.wasm` Modules
1. **No compaction**: Imported and shared memories never compact; rely on scope/loop rewinds and manual `memory.reset()` (re-instantiating modules after reset).
2. **No `memory: { fixed: [...] }`**: Requires module-owned, unshared memory.
3. **Host boundary overhead**: Cross-module calls via `imports` go through the JS interop wrapper—avoid inside hot inner loops.
4. **Same JZ version required**: Raw Wasm ABI (pointer layout, `__jz_*` exports, custom sections) is not guaranteed stable across JZ versions; compile all cooperating modules and load `jz/interop` from the same JZ version.
