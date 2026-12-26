# Driving & Patching iOS SwiftUI with Wasm (WAT) + Protobuf

> **Context:** Follow-up to [`compose-proto-wasm-ui.md`](compose-proto-wasm-ui.md) evaluating how the same architecture (UI-thread hand-written Wasm/WAT + host-owned zero-parsing Protobuf via native C/Rust FFI) translates to iOS and SwiftUI, and the platform-specific challenges.
> **Date:** 2026-12-25

---

## Summary Verdict

The high-level Wasm + Protobuf architecture **works on iOS/SwiftUI** and has a **cleaner FFI story than Android** (no JNI, zero GC pauses), but **iOS and SwiftUI impose 5 platform-specific constraints** that make 100% native parity harder than on Jetpack Compose. For the hardest edge cases (IME formatting, 50k-item recycling, synchronous nested scroll), a **SwiftUI + `UIViewRepresentable` (UIKit) hybrid**—or a pure UIKit host—matches Compose's low-level control much more closely.

---

## 1. Where iOS Beats Android

* **No JNI overhead:** Swift calls C/Rust host functions directly and reads the finished Protobuf buffer via `UnsafeBufferPointer<UInt8>` with zero copies and no ART GC jitter (Swift uses ARC).
* **Synchronous custom `Layout` (iOS 16+):** SwiftUI's `Layout` protocol (`sizeThatFits` + `placeSubviews`) executes synchronously on the Main thread, so Wasm-driven custom layouts (e.g., `FlowRow`) can work similarly to Compose's `MeasurePolicy`.

---

## 2. Five Challenges Specific to iOS & SwiftUI

### 1. No JIT on iOS (W^X & App Store Guideline 2.5.2)
* iOS enforces **W^X (Write XOR Execute)** and forbids runtime JIT compilation in App Store apps (no Cranelift/Wasmtime JIT or on-device `.wasm` → native AOT compilation).
* **Runtime trade-off:**
  * **Build-time AOT** (`wamrc` / Wasmtime AOT → Mach-O `.a` linked into the IPA): full native speed, **no over-the-air Wasm updates**.
  * **Interpreter** (WAMR fast-interp, Wasmi, Wasm3): allows dynamic `.wasm` loading, but ~5–20× slower than AOT (often fine for small hand-written WAT event handlers, tighter for 120Hz scroll/layout loops). Also note Apple's App Store Guideline 2.5.2 restricts dynamically downloading executable code that changes app behavior outside JS/WebKit.

### 2. Dynamic Modifier Chains Fight SwiftUI's Static Type System
* In Compose, `Modifier` is a runtime linked list, so folding a dynamic `repeated Modifier` proto in a loop is natural and fast.
* In SwiftUI, every modifier wraps the view in a **new compile-time generic type** (`ModifiedContent<V, _PaddingLayout>`).
* Applying an arbitrary ordered list of Protobuf modifiers forces either:
  * Recursive `@ViewBuilder` / `AnyView` type-erasure (breaks structural identity and slows down SwiftUI diffing), **or**
  * A **fixed canonical modifier order** (e.g., always `padding` → `background` → `clip` → `offset`), trading away arbitrary modifier ordering for clean SwiftUI diffing.

### 3. Missing Synchronous Hooks (`NestedScroll` & `TextField`/IME)
* **No `NestedScrollConnection` equivalent:** SwiftUI lacks a synchronous `onPreScroll(available) -> consumed` API. `onScrollGeometryChange` (iOS 18+) is observational/reactive rather than synchronous pixel arbitration. True collapsing-header nested scroll requires dropping down to UIKit (`UIScrollViewDelegate`).
* **Weak `TextField` IME control:** SwiftUI's `Binding<String>` does not expose synchronous `shouldChangeCharactersIn`, cursor `UITextRange`, or marked/composing text ranges (needed for CJK, swipe-typing, and live formatters). Production formatted inputs on iOS typically wrap `UITextField` via `UIViewRepresentable`.

### 4. No Explicit 3-Phase State Isolation (Composition vs. Layout/Draw)
* Compose lets you read a `mutableFloatStateOf` inside `Modifier.graphicsLayer { translationY = ... }` to skip recomposition entirely and only invalidate layout/draw.
* In SwiftUI (`@Observable`, iOS 17+), mutating a property invalidates the `body` of any `View` that reads it. Avoiding 120Hz subtree re-evaluation requires isolating reads into tiny leaf views, `GeometryEffect`, or `Canvas`.

### 5. `LazyVStack` Lifecycle & Cell Recycling
* SwiftUI's `LazyVStack` / `List` does not expose deterministic cell-recycling or disposal callbacks equivalent to Compose's `LazyColumn` + `DisposableEffect` (`onDisappear` can fire late or inconsistently).
* Managing Wasm node creation and eviction for a 50,000-item list is significantly cleaner when backed by UIKit's `UICollectionView`.

---

## 3. Compose vs. SwiftUI Summary Matrix

| Capability | Jetpack Compose (Android) | Pure SwiftUI (iOS) | SwiftUI + UIKit Hybrid (iOS) |
| :--- | :--- | :--- | :--- |
| **Wasm runtime (OTA)** | AOT / JIT / Interp | Interpreter only (W^X) | Interpreter only (W^X) |
| **Wasm runtime (bundled)** | AOT `.so` | Build-time AOT `.a` | Build-time AOT `.a` |
| **Host FFI overhead** | C/Rust + 1 JNI/frame | Direct C/Rust (no JNI) | Direct C/Rust (no JNI) |
| **Dynamic `repeated Modifier`** | Native runtime chain | Awkward (`AnyView` / fixed order) | Fixed order or UIKit views |
| **Custom `Layout`** | Synchronous `MeasurePolicy` | Synchronous `Layout` (iOS 16+) | Synchronous `Layout` / `layoutSubviews` |
| **Synchronous `NestedScroll`** | `NestedScrollConnection` | Missing (reactive only) | `UIScrollViewDelegate` |
| **IME / `TextField` sync** | `BasicTextField` | Limited (`Binding<String>`) | `UITextField` (`UIViewRepresentable`) |
| **50k-item virtualization** | `LazyColumn` + `DisposableEffect` | Weak eviction hooks | `UICollectionView` |

---

## 4. Recommended iOS Host Strategy

* **Standard UI:** Render directly with SwiftUI (`switch node.kind` inside `@ViewBuilder`, `ForEach` with stable `id`, and a **fixed canonical modifier order** to avoid `AnyView`).
* **Hard primitives:** Expose `UITextField`, `UICollectionView`, and `UIScrollView` (nested scroll) via `UIViewRepresentable` (or target UIKit directly for full low-level parity with Compose).
* **Shared protocol:** Keep the exact same Protobuf wire schema and native C/Rust scan-and-index/append-only Protobuf FFI across Android and iOS—only the thin Swift/Kotlin UI host layer differs.
