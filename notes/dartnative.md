# DartNative: Architecture & Server-Driven UI (SDUI)

- **Repository:** [DartNative/dartnative](https://github.com/DartNative/dartnative) (public docs, playground, tutorials, plugin examples; core framework maintained in private repos and distributed via the `dn` CLI)
- **Website:** [dartnative.com](https://dartnative.com)
- **Date:** 2026-12-01

---

## 1. How DartNative Works

DartNative is a cross-platform mobile framework for building iOS and Android apps in **Dart** with a **Flutter-compatible widget API**, while rendering **real native platform views** (`UIKit` on iOS, `Android Views` on Android) instead of a custom canvas renderer (Skia/Impeller).

### Runtime: The "Zero" Engine on the Main Thread

- **Fork of `flutter_zero`:** Strips out Flutter's rendering stack (Skia/Impeller), keeping the AOT-compiled Dart VM, `dart:ffi`, and the Flutter toolchain (wrapped by the `dn` CLI: `dn run`, `dn build`, `dn pub get`, `dn release`, `dn patch`).
- **Main-thread execution:** Unlike Flutter (separate UI isolate) or React Native (separate JS/Hermes thread), DartNative runs **AOT-compiled Dart directly on the platform's main thread**.
- **Synchronous FFI, zero thread hops:** Dart communicates with `UIKit` via `dart:ffi` and `Android Views` via `dart:ffi` → JNI in one synchronous call stack—no async platform channels, no serialization bridge, and no thread hops.

```text
┌────────────────────────────────────────────────────────┐
│  Dart code (Column, Text, ListView, setState…)         │
├────────────────────────────────────────────────────────┤
│  Reconciler · diffs widget tree into batched mutations │
├────────────────────────────────────────────────────────┤
│  Platform Bindings · FFI (iOS) / FFI → JNI (Android)   │
├────────────────────────────────────────────────────────┤
│  UIKit (iOS) / Android Views · real native controls    │
├────────────────────────────────────────────────────────┤
│  Yoga · CSS Flexbox layout engine                      │
└────────────────────────────────────────────────────────┘
            ▲ everything runs on the main thread
```

### Reconciliation & Layout

- **Single Dart tree → real native tree (no shadow tree):** Every widget maps to a real platform view (`Text` → `UILabel`/`TextView`, `TextField` → `UITextField`/native input, etc.). On `setState()`, the reconciler diffs the tree and commits all view changes in **one batched synchronous FFI call per frame** before the next vsync.
- **Yoga layout:** Meta's **Yoga** (CSS Flexbox, via `FlexLayout` on iOS) computes layout directly on the main thread. Flutter layout widgets (`Column`, `Row`, `Expanded`, `Padding`, `Align`, `MainAxisAlignment`) map to Yoga flexbox properties with Flutter sizing rules enforced on top, giving linear-time layout instead of Auto Layout's worst-case $O(n^2)$ constraint solver.

### Platform-Native Subsystems

- **Lists & Recycling:** `ListView.builder`, `GridView.builder`, `FastList`, `FastGrid`, and `MasonryFastGrid` are backed by real `UICollectionView` (iOS) and `RecyclerView` (Android) with lazy sliding-window virtualization and cell recycling. Scroll updates call back synchronously to Dart's `ScrollController` on the main thread.
- **Navigation:** `Navigator` wraps `UINavigationController` (iOS) and a native view stack (Android), providing OS/GPU-composited transitions, exact platform springs, native navigation bars, and interactive edge-swipe back gestures. Each pushed screen is its own root, and named routes preserve the stack across hot restarts.
- **Keyboard & Animations:** Keyboard notifications arrive on the main thread alongside Dart and native views, allowing chat input bars and forms to ride the platform's own GPU keyboard animation curve in one transaction with zero per-frame CPU overhead.
- **Image Loading:** `Image.network()` passes only the URL and target decode size across FFI once; downloading, `URLCache`/memory caching, and hardware-accelerated sized decoding happen completely natively (image bytes never cross into Dart).
- **Custom Painting:** `CustomPaint` uses Core Graphics (iOS) and `android.graphics.Canvas` (Android), with an optional `dartnative_skia` plugin (`CanvasSurface`, Skia Graphite on Metal/Vulkan) for shaders and GPU rendering.
- **Plugins:**
  - *View plugins:* Element factory + namespaced view type + batched plugin mutations + Swift/Kotlin native provider.
  - *Pure FFI plugins (non-UI):* Expose `@_cdecl` Swift / C / JNI functions called directly from Dart via `DynamicLibrary.process().lookupFunction`.

### Comparison with Flutter & React Native

| Aspect | Flutter | React Native (New Arch) | DartNative |
| :--- | :--- | :--- | :--- |
| **UI Views** | Custom canvas (Skia / Impeller) | Real native views | Real native views |
| **Runtime** | Dart AOT (separate UI isolate) | Hermes bytecode interpreter (JS thread) | Dart AOT (platform main thread) |
| **Bridge / Interop** | Async platform channels (+ FFI) | JSI + Fabric (cross-thread commit) | Synchronous `dart:ffi` (0 thread hops) |
| **Layout Engine** | Flutter RenderObject tree | Yoga (on JS thread via shadow tree) | Yoga (directly on main thread) |

---

## 2. Running Dart in an Interpreter & Server-Driven UI (SDUI)

Standard DartNative release builds are **AOT-compiled** to native machine code (no JIT on iOS due to App Store W^X rules). However, SDUI can be achieved in DartNative via three approaches:

### Option 1: Declarative SDUI (JSON / Protobuf → DartNative Widget Registry) — *Recommended*

- The server sends a JSON or binary/Protobuf tree describing widgets, layout props, and named actions.
- A lightweight AOT-compiled widget registry in DartNative maps nodes directly to native-backed widgets (`Column`, `Row`, `Text`, `FastList`, `Image.network`, etc.).
- **Pros:** Full AOT speed on the main thread, zero interpreter overhead, integrates cleanly with `setState()` / signals, and fully App Store compliant.
- **Note:** Flutter's `rfw` (Remote Flutter Widgets) uses this pattern, though `rfw` depends on `package:flutter`; in DartNative you would adapt the parser or build a small custom schema mapper.

### Option 2: Pure-Dart Interpreters (Dynamic Dart Code at Runtime)

- Embed an **interpreter written in Dart** (itself AOT-compiled into the app binary, requiring no JIT) to execute server-delivered Dart code or bytecode mid-session:
  - **`dart_eval`:** Compiles Dart to compact `.evc` bytecode on the server and runs it in a Dart-based bytecode VM on the client; requires bridge bindings for DartNative widgets (analogous to `flutter_eval`).
  - **`hetu_script` / `d4rt`:** Pure-Dart interpreters for Dart or Dart-like scripting syntax.
- **Tradeoffs:** Enables full Turing-complete UI + logic over the network without restarts, at the cost of maintaining widget bindings, lower execution speed than AOT, and staying within Apple App Store Review Guidelines (Section 2.5.2).

### Option 3: Engine-Level Bytecode & Built-in CodePush

- **Dart SDK `dynamic_modules`:** Official Dart VM bytecode interpreter support for AOT hosts; only usable in DartNative if the custom **Zero** engine binary explicitly enables and exposes it.
- **DartNative CodePush (`dn release` / `dn patch`):** Built directly into Zero for both iOS and Android via `dartpub.dev`, applying Dart updates on the **next app launch**. Ideal for OTA fixes and releases, though it is app-wide next-launch patching rather than per-screen real-time SDUI.

### Summary Takeaway

- **Real-time, per-screen SDUI:** Prefer **JSON/Protobuf + a DartNative widget registry** (optionally paired with a small expression evaluator or `dart_eval` only where dynamic client logic is needed).
- **Shipping full Dart updates OTA:** Use **DartNative CodePush (`dn patch`)** for next-launch updates, or **`dart_eval` + DartNative widget bindings** if code must be fetched and executed live mid-session.
