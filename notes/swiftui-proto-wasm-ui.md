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

## 2. Challenges Specific to iOS & SwiftUI

### 1. No JIT on iOS (W^X & App Store Guideline 2.5.2)
* iOS enforces **W^X (Write XOR Execute)** and forbids runtime JIT compilation in App Store apps (no Cranelift/Wasmtime JIT or on-device `.wasm` → native AOT compilation).
* **Runtime trade-off:**
  * **Build-time AOT** (`wamrc` / Wasmtime AOT → Mach-O `.a` linked into the IPA): full native speed, **no over-the-air Wasm updates**.
  * **Interpreter** (WAMR fast-interp, Wasmi, Wasm3): allows dynamic `.wasm` loading, but ~5–20× slower than AOT (often fine for small hand-written WAT event handlers, tighter for 120Hz scroll/layout loops). Also note Apple's App Store Guideline 2.5.2 restricts dynamically downloading executable code that changes app behavior outside JS/WebKit.

### 2. Dynamic Modifier Chains Fight SwiftUI's Static Type System
* **Compose (runtime linked list):** `Modifier` is a single interface chained at runtime, so folding an arbitrary `repeated Modifier` proto in a loop keeps the exact same type (`Modifier`):
  ```kotlin
  var mod: Modifier = Modifier
  for (m in protoModifiers) {
      mod = when (m.kind) {
          PADDING -> mod.padding(m.dp.dp)
          BG      -> mod.background(Color(m.argb))
          CLIP    -> mod.clip(RoundedCornerShape(m.radius.dp))
      }
  }
  Text(text, modifier = mod)
  ```
* **SwiftUI (compile-time nested generics):** Every modifier wraps the view in a **new generic struct** (`ModifiedContent<ModifiedContent<Text, _PaddingLayout>, _BackgroundStyleModifier<Color>>`). SwiftUI's `AttributeGraph` uses this static generic type tree as the view's **structural identity**, so Swift rejects reassigning `some View` inside a loop.
* **Why `AnyView` & recursive `@ViewBuilder` hurt:**
  * **`AnyView` loop:** Wrapping each dynamic modifier in `AnyView(...)` adds heap boxes and runtime type-metadata checks, and **destroys structural identity** whenever Wasm adds/removes/reorders a modifier—causing SwiftUI to tear down and recreate the inner view (resetting `@State`, dismissing the keyboard, jumping scroll position, and cancelling animations).
  * **Recursive `@ViewBuilder`:** Swift's compiler rejects infinite generic recursion in `some View`, forcing `AnyView` to break the cycle anyway; even with a fixed max depth, inserting/removing a modifier at index `0` shifts every downstream slot and still breaks identity.
* **Standard SwiftUI workaround — Fixed Canonical Modifier Order:**
  Apply known modifier slots in one static order with no-op defaults so the concrete generic type **never changes** across Wasm patches:
  ```swift
  baseView
      .padding(props.innerPadding)           // 0 when unset
      .background(props.backgroundColor)     // .clear when unset
      .clipShape(RoundedRectangle(cornerRadius: props.cornerRadius))
      .padding(props.outerPadding)           // 0 when unset
      .opacity(props.opacity)                // 1.0 when unset
      .offset(x: props.offsetX, y: props.offsetY)
  ```
  *Trade-off:* Loses arbitrary single-node modifier ordering (`padding → background → padding`); when needed, Wasm wraps the node in an extra `Box`/`ZStack` container or drops down to UIKit (`UIView`).

### 3. Missing Synchronous Hooks (`NestedScroll` & `TextField`/IME)
* **No `NestedScrollConnection` equivalent:** SwiftUI lacks a synchronous `onPreScroll(available) -> consumed` API. `onScrollGeometryChange` (iOS 18+) is observational/reactive rather than synchronous pixel arbitration. True collapsing-header nested scroll requires dropping down to UIKit (`UIScrollViewDelegate`).
* **Weak `TextField` IME control:** SwiftUI's `Binding<String>` does not expose synchronous `shouldChangeCharactersIn`, cursor `UITextRange`, or marked/composing text ranges (needed for CJK, swipe-typing, and live formatters). Production formatted inputs on iOS typically wrap `UITextField` via `UIViewRepresentable`.

### 4. No Explicit 3-Phase State Isolation (Composition vs. Layout/Draw)
* Compose lets you read a `mutableFloatStateOf` inside `Modifier.graphicsLayer { translationY = ... }` to skip recomposition entirely and only invalidate layout/draw.
* In SwiftUI (`@Observable`, iOS 17+), mutating a property invalidates the `body` of any `View` that reads it. Avoiding 120Hz subtree re-evaluation requires isolating reads into tiny leaf views, `GeometryEffect`, or `Canvas`.

### 5. `LazyVStack` Lifecycle & Cell Recycling
* SwiftUI's `LazyVStack` / `List` does not expose deterministic cell-recycling or disposal callbacks equivalent to Compose's `LazyColumn` + `DisposableEffect` (`onDisappear` can fire late or inconsistently).
* Managing Wasm node creation and eviction for a 50,000-item list is significantly cleaner when backed by UIKit's `UICollectionView`.

### 6. View-Specific Modifiers (Not Universal Like Compose's `Modifier`)
* Many SwiftUI modifiers only exist on **specific concrete types**, not on `View`: `.resizable()` only works on `Image` (breaks if applied after `.padding()`/`.frame()`), `Text + Text` concatenation only works on `Text`, and `.listRowInsets`/`.listRowSeparator`/`.swipeActions` only work on direct `List` children.
* **Impact:** Type-specific props must be applied inside each `case .image:` / `case .text:` switch branch *before* generic modifiers wrap the view.

### 7. Modals, Sheets, Alerts & `NavigationStack`
* `.sheet`, `.fullScreenCover`, `.alert`, and `.popover` are modifiers attached to a specific ancestor view: attaching two `.sheet` modifiers to one view silently drops one, and removing/reparenting an anchor node during a Wasm patch can dismiss or orphan an open sheet.
* `NavigationStack(path:)` requires `Hashable` routes and `.navigationDestination(for:)` registered on a non-lazy ancestor (registering inside `LazyVStack` fails at runtime).
* **Impact:** Requires a dedicated **host-level presentation & navigation coordinator** rather than attaching modals/routes to arbitrary tree nodes.

### 8. Transactions & Per-Property Animations
* SwiftUI animations propagate via **`Transaction`s** (`withAnimation { ... }`): wrapping a mixed `PatchBatch` in `withAnimation` accidentally animates snapped properties alongside animated ones.
* `matchedGeometryEffect` requires `@Namespace` values, which cannot be forged from raw Protobuf IDs without a host-managed namespace registry.
* **Impact:** Partition animated vs. non-animated ops into separate transactions, or attach explicit `.animation(spec, value: prop)` per animatable property.

### 9. `@FocusState` Is a View Property Wrapper, Not a Reference Object
* Unlike Compose's `FocusRequester()` (which can live in a `nodeId -> FocusRequester` map), SwiftUI's `@FocusState` must live on a `View` struct.
* **Impact:** Hoist a single `@FocusState var focusedNodeId: Int32?` at the root host view and pass `FocusState<Int32?>.Binding` down to focusable nodes (`.focused($focusedNodeId, equals: node.id)`).

### 10. Measuring Views (`GeometryReader`) & Preference Loops
* Unlike Compose's passive `Modifier.onSizeChanged` / `onGloballyPositioned`, SwiftUI's `GeometryReader` is **greedy** and alters layout if wrapped directly around a node.
* Measurement must use `.background(GeometryReader { ... })` + `PreferenceKey` (or `onGeometryChange` on iOS 16+/18+), and feeding measured sizes back into Wasm to emit layout patches can trigger *"Bound preference tried to update multiple times per frame"* feedback loops.

### 11. Opaque Gesture Arbitration (Especially Inside `ScrollView`)
* Unlike Compose's `pointerInput` (`PointerEventPass` + `change.consume()`), SwiftUI gesture arbitration is opaque: adding a `DragGesture` to a child inside `ScrollView` blocks scrolling unless tuned with `simultaneousGesture` / `minimumDistance`, and Wasm cannot imperatively cancel an in-flight system gesture.

### 12. OS-Bundled Fragmentation (vs. App-Bundled Compose)
* Compose ships inside the APK (uniform behavior across Android versions), whereas SwiftUI ships inside the iOS OS image—critical capabilities are OS-gated (`Layout` = iOS 16+, `@Observable` = iOS 17+, `onScrollGeometryChange` = iOS 18+) and layout/diffing quirks vary across iOS releases for the exact same Protobuf input.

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
