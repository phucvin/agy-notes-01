# Driving & Patching Android Compose UIs with Wasm (WAT) + Protobuf

> **Context:** Architectural exploration and design decisions for building and live-patching Android Jetpack Compose UIs from hand-written WebAssembly (WAT) using Protocol Buffers for all Wasm ↔ Host communication.
> **Date:** 2026-12-25

---

## Decided Architecture (Summary)

* **Guest runtime:** Hand-written **Wasm/WAT** using **linear memory** with manual `alloc`/`free` (no WasmGC pauses, tiny modules, deterministic microsecond execution on AOT runtimes like WAMR/Wasmtime).
* **Threading:** UI Wasm executes **synchronously on Android's Main (UI) thread** so it can participate directly in frame-synchronous Compose callbacks (IME, `LazyColumn` item creation, `NestedScroll`, custom `Layout`). Heavy non-UI work should be kept off the UI-thread Wasm instance (e.g., background worker).
* **Wire protocol:** **100% Protobuf wire format** for all Wasm ↔ Host communication (extensibility, schema evolution, unknown-field skipping, `protoc --decode` debugging, record/replay).
* **Zero-parsing read/write model:** Instead of generating Protobuf object graphs, messages are read by **scanning and indexing field numbers to byte offsets** and written by **appending** bytes.
* **Host-owned Protobuf via Native C/Rust FFI:** Protobuf buffers live on the host (in the native C/Rust shim next to the Wasm runtime, *not* bouncing through JNI into Kotlin per field). WAT reads/writes fields via a fixed FFI (`pb_get_*`, `pb_put_*`, `pb_begin_sub`/`pb_end_sub`, `pb_put_str(ptr, len)`), and Kotlin receives the finished buffer once per frame via a `DirectByteBuffer`.
* **Platform interop:** Android-specific views and SDK capabilities (`AndroidView`, `CameraX`, `MapView`, `ExoPlayer`, custom `Modifier.Node`) are **explicitly exposed by the host app as host primitives**.

---

## 1. Can Protobuf Express Any Compose UI?

* **Pure Protobuf (SDUI) alone:** No—Compose is arbitrary Kotlin code (closures, loops, `remember`, coroutine side effects), whereas Protobuf is a data format. Pure Protobuf covers declarative component trees, modifiers, theme tokens, and simple state/action tables.
* **Wasm + Protobuf:** Moving state, control flow, and event handling into Wasm reduces Protobuf to a **wire bridge** (tree mutations out, events in). Even then, Compose has **5 hard boundaries** that challenge a typical async/serialized bridge:

### The 5 Hard Boundaries in Native Compose

1. **Synchronous Layout & Measure (`Layout` / `SubcomposeLayout` / `MeasurePolicy`)**
   Re-entrant per-child measurement synchronously inside a single layout pass:
   ```kotlin
   Layout(content = content, modifier = modifier) { measurables, constraints ->
       val placeables = measurables.map { it.measure(constraints.copy(minWidth = 0)) }
       layout(constraints.maxWidth, constraints.maxHeight) {
           // compute x/y from placeable.width/height and call placeable.placeRelative(x, y)
       }
   }
   ```

2. **Synchronous Gesture & Scroll Arbitration (`NestedScrollConnection` / `pointerInput`)**
   Must synchronously return consumed `Offset` on every touch-move frame (up to 120Hz) before child scrollables move:
   ```kotlin
   override fun onPreScroll(available: Offset, source: NestedScrollSource): Offset {
       val prev = headerOffsetPx
       val next = (prev + available.y).coerceIn(-maxCollapsePx, 0f)
       headerOffsetPx = next
       return Offset(0f, next - prev)
   }
   ```

3. **TextField / IME Synchronization**
   Must synchronously preserve Android IME composing spans and cursor selection inside `onValueChange`; async round-trips cause dropped characters, broken autocorrect, and cursor jumping:
   ```kotlin
   BasicTextField(
       value = value,
       onValueChange = { incoming ->
           val digits = incoming.text.filter { it.isDigit() }.take(10)
           value = incoming.copy(
               text = digits,
               selection = TextRange(digits.length.coerceAtMost(incoming.selection.end))
           )
       }
   )
   ```

4. **Lazy Virtualization (`LazyColumn` / `LazyGrid` / `HorizontalPager`)**
   Uses `SubcomposeLayout` to compose only visible/prefetched items on demand during a fling—materializing 50k nodes upfront blows memory, while async fetching causes blank frames.

5. **Platform / `Modifier.Node` / `AndroidView` Interop**
   Live JVM/Android objects (`PreviewView`, `LifecycleOwner`, `MapView`, `ExoPlayer`, `DrawModifierNode`) cannot be serialized. **Decision:** Acceptable and expected—the host app explicitly wraps and exposes these as named host primitives.

---

## 2. Synchronous UI-Thread Wasm & `<100 µs` Budget

On a 120Hz Android display, a full frame is **8.3 ms (8,300 µs)**; Compose + Skia/GPU typically take ~2–5 ms, leaving **~2–4 ms** of UI-thread headroom.

Running AOT linear-memory Wasm **synchronously on the UI thread** resolves **4 of the 5 boundaries**:

| Boundary | Status with UI-Thread AOT Wasm | Notes |
| :--- | :--- | :--- |
| **#1 Custom `Layout` / `MeasurePolicy`** | **Solvable** | Re-entrant synchronous host imports (`measure_child`, `place_child`). Watch per-node call multiplication on large trees. |
| **#2 `NestedScroll` / Gestures** | **Solvable** | Fires once per touch frame; `<100 µs` fits cleanly in 8.3 ms if Compose reads offsets in layout/draw phase. |
| **#3 `TextField` / IME** | **Solved** | Synchronous `onValueChange` returns updated `TextFieldValue` in the same `InputConnection` pass. |
| **#4 `LazyColumn` Virtualization** | **Solved** | Host synchronously calls `wasm.buildItem(listId, index)` on demand during layout—zero blank frames, no upfront 50k-node tree. |
| **#5 `AndroidView` / Platform SDK** | **Host Primitives** | Sandbox limit, not a latency limit; explicitly exposed by the host app. |

**Main-thread caveat:** Because Wasm shares Android's Main thread, heavy non-UI work (large API parsing, DB/IO, heavy compute) must be kept off the UI-thread Wasm instance (e.g., separate background worker) to avoid ANRs and dropped frames.

---

## 3. Zero-Parsing Protobuf Wire Strategy (Scan-and-Index + Append-Only)

Protobuf's wire format itself is fast; **generated object graphs, JVM allocations, and `ByteArray` copies** are what make standard Protobuf slow on hot paths.

A tiny 2-field message (`PreScroll { float dx = 1; float dy = 2; }`) is only **10 bytes** on the wire (`0x0d <4B> 0x15 <4B>`), taking tens of nanoseconds to scan or append with zero allocations while keeping full Protobuf schema evolution and unknown-field skipping.

### Key Wire-Format Design Rules

1. **Flat `UiOp` command stream for build & patch:**
   Use a flat repeated operation stream (`CreateNode`, `SetProp`, `SetModifier`, `InsertChild`, `RemoveChild`, `DisposeNode`) rather than deeply nested UI tree messages. The exact same protocol handles initial build and incremental patching.
2. **Use `float` / `fixed32` / `sfixed32` (wire type `5`) on hot paths:**
   Avoids varint decoding loops for `dx, dy`, `Constraints`, `width, height`, ARGB colors, and `node_id`.
3. **Handling repeated fields:**
   * **Singular fields:** Scanning and writing `offsets[field_num] = pos` naturally implements Protobuf's "last write wins" rule.
   * **Repeated primitives:** Use **packed** encoding (single wire-type `2` blob → 1 offset).
   * **Repeated submessages** (e.g., `repeated UiOp`): Stream-dispatch in a single `while (pos < end)` loop instead of trying to store a single offset per field number.
4. **Guarding the index table for forward compatibility:**
   * Always check `if (field_num < MAX_FIELD)` before indexing and still skip unknown fields by wire type (`0`=varint, `1`=8B, `2`=len-delimited, `5`=4B).
   * Pair `offsets[N]` with a `seen_gen[N]` generation counter (`gen++` per message) to avoid zero-filling the index array on every call.
5. **Canonical length prefixes for nested submessages:**
   * Avoid non-canonical overlong varints (`0x80 0x80 0x80 0x00`).
   * Either encode backwards (single-pass canonical) or let the host-side Protobuf builder manage `begin_sub` / `end_sub` framing.

---

## 4. Linear Memory vs. Host-Owned Protobuf via FFI

Comparing where Protobuf buffers live when writing WAT by hand:

| Dimension | Linear Memory (in WAT) | **Native C/Rust Host FFI (Chosen)** | Kotlin/JNI Host FFI (per field) |
| :--- | :--- | :--- | :--- |
| **Per-field cost** | ~1–2 ns (`i32.store`) | **~10–20 ns** (Wasm → C/Rust) | ~150–400 ns (Wasm → C → JNI → ART) |
| **1,000-field screen build** | ~2 µs | **~15–20 µs** | ~200–400+ µs |
| **WAT complexity** | High (varints, wire skipping, reverse encoding) | **Very low** (~15-function ABI) | Very low |
| **Nested submessages** | Awkward in WAT | **Trivial** (`begin_sub` / `end_sub`) | Trivial |
| **Buffer growth & wire validity** | Manual arena sizing in WAT | **Host-managed, always valid** | Host-managed |
| **Strings / static text** | Copy into scratch buffer | **Zero-copy read** from WAT `(data ...)` via `(ptr, len)` | Extra JNI byte access |

### Why Native C/Rust Host FFI Wins
* **Keep the Protobuf engine in the native C/Rust shim** right next to WAMR/Wasmtime—never bounce through JNI into Kotlin per field.
* **Still only 1 JNI crossing per frame:** Kotlin reads the finished native Protobuf buffer once via a `DirectByteBuffer`.
* **Frame-scoped slab handles:** Represent messages/builders as `i32` indices into a host-side slab/arena; reset the entire scratch slab in `O(1)` when the Wasm entrypoint returns so WAT never needs to call `pb_free(handle)` on temporaries.

---

## 5. Compose Host Implementation Notes

* **Phase-aware state reads:** Store mutable node properties in primitive Compose states (`mutableFloatStateOf`, `mutableIntStateOf`, `mutableStateListOf`). Read animated/scroll values inside `Modifier.offset { ... }` or `Modifier.graphicsLayer { ... }` so 120Hz updates skip recomposition and only invalidate layout/draw.
* **Debuggability bonus:** Because every host ↔ Wasm message is standard Protobuf wire bytes, entire UI sessions can be recorded, replayed, or inspected live with `protoc --decode`.

---

## 6. Prototype Roadmap

### Milestone 1: Lock Down the FFI Spec & Minimal `.proto`
* **Fixed Host FFI (~15 imports):**
  * Read: `pb_get_i32`, `pb_get_f32`, `pb_get_i64`, `pb_get_sub`, `pb_get_bytes(msg, field, dst_ptr, max_len)`
  * Write: `pb_new_builder`, `pb_put_i32`, `pb_put_f32`, `pb_put_str(b, field, ptr, len)`, `pb_begin_sub` / `pb_end_sub`
  * All handles are frame-scoped `i32` slab indices reset in `O(1)` when the Wasm entrypoint returns.
* **Minimal `.proto`:**
  * `PatchBatch { repeated UiOp ops = 1; }` (`CreateNode`, `SetProp`, `SetModifier`, `InsertChild`, `RemoveChild`, `DisposeNode`)
  * `Event` (`OnClick`, `OnTextChange`, `OnPreScroll`, `OnBuildItem`, `OnMeasure`)
  * Start with 6 nodes (`Column`, `Row`, `Box`, `Text`, `Button`, `BasicTextField`) + basic modifiers (`padding`, `size`, `background`, `clickable`, `offset`).

### Milestone 2: Native C/Rust Runtime + Protobuf Engine (Linux First)
* Pick embedded AOT runtime: **WAMR (C/C++)** (smallest Android footprint, `wamrc` AOT + fast interpreter) or **Wasmtime (Rust)** (Cranelift AOT/JIT, ergonomic Rust FFI).
* Implement the zero-parsing **scan-and-index reader** (generation-tagged `offsets[64]`) and **append-only builder** directly in the C/Rust host layer.
* Write a minimal `counter.wat` module, verify emitted `PatchBatch` bytes with `protoc --decode`, and microbenchmark a 1,000-field build and a 2-field `PreScroll` round-trip.

### Milestone 3: Minimal Android Compose Host ("Hello Counter")
* Wire the native `.so` into a minimal Jetpack Compose app via JNI (`init(wasmBytes)`, `dispatchEvent(eventBytes): ByteBuffer` returning a zero-copy `DirectByteBuffer`).
* Implement Kotlin `UiTreeStore` with `UiNode` instances backed by primitive Compose states (`mutableStateOf`, `mutableFloatStateOf`, `mutableStateListOf`).
* Verify `OnClick` → UI-thread WAT → single `SetProp(text_id, "Count: 1")` → recomposes only that `Text` node.

### Milestone 4: Prove the 4 Hard Compose Boundaries
Build 4 focused stress-test screens in WAT and profile with Android GPU/Frame Timeline (targeting zero jank at 120Hz):
1. **IME / `BasicTextField`:** Live phone/currency formatter in WAT; test Gboard swipe-typing, autocorrect, and mid-string cursor edits.
2. **`LazyColumn` (50,000 items):** Synchronous on-demand `wasm.buildItem(listId, index)` + `wasm.disposeItem(nodeId)` during fast flings.
3. **`NestedScrollConnection` (Collapsing Header):** Synchronous `onPreScroll` Protobuf updating a `mutableFloatStateOf` read inside `Modifier.graphicsLayer { translationY = ... }` (0 recompositions per scroll frame).
4. **Custom `Layout` / `MeasurePolicy` (`FlowRow`):** Re-entrant `wasm.measure` calling host `measure_child` / `place_child` via Protobuf.

### Milestone 5: Host Primitives & Real-App Readiness
* Expose one real `AndroidView` primitive (e.g., `WebView` or `ExoPlayer`) + imperative commands (`Play`, `Pause`, `ScrollToItem`).
* Add a `Canvas` node accepting a Protobuf `DrawCommand` display list (`DrawRect`, `DrawCircle`, `DrawPath`) for custom vector UI.
* Add a **background Wasm worker** (or host async I/O primitives) for HTTP/JSON/DB so heavy work stays off the Main thread and only dispatches small state-update events to the UI-thread Wasm.

