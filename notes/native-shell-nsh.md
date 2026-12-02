# Native Shell (NSH) — Setup, Internals, Platform Backends & WebAssembly

- **Website / Docs:** [nsh.dev](https://nsh.dev) ([`llms.txt`](https://nsh.dev/llms.txt))
- **Repository:** [`longbridge/nsh`](https://github.com/longbridge/nsh) (tested with **v0.8.0**, `9a8afff`)
- **Date:** 2026-12-02

---

## 1. Overview

**Native Shell (NSH)** is an open-source, Rust-powered cross-platform native UI framework by Longbridge. Apps can be written in **TSX** (compiled to QuickJS bytecode on native, browser JS on web), **TSX extended with Rust** (`nshm` crates), or **pure Rust** (no JS engine on any target).

- **Native foundations:** Maps views to each platform's own UI/text/input stack rather than a single canvas or WebView.
- **App-owned design:** Shares components, fine-grained reactivity, Taffy flexbox/grid layout, and unstyled accessible controls (`nsh/base`), while adapting interaction conventions per device (e.g., `Menu` is a popup on desktop and a bottom sheet on phones).
- **Dynamic delivery:** Supports signed `.nshpkg` bundles with runtime sandboxing, capability grants, and OTA updates with automatic rollback.

---

## 2. Linux (Debian 13 / arm64) Setup

### Install CLI & Target Components
```bash
# Installs prebuilt nsh v0.8.0 to ~/.nsh and links ~/.local/bin/nsh
curl -fsSL https://nsh.dev/install.sh | sh

# Add prebuilt runtime components for web, gpui, and tui
nsh component add web gpui tui
```

### Runtime System Dependencies (Debian 13 / Trixie)
```bash
sudo apt-get update
sudo apt-get install -y --no-install-recommends \
  libgtk-4-1 libwebkitgtk-6.0-4 \
  libvulkan1 mesa-vulkan-drivers \
  libxkbcommon0 libxkbcommon-x11-0 libwayland-client0 libfontconfig1 \
  gstreamer1.0-plugins-base gstreamer1.0-plugins-good \
  libwebkit2gtk-4.1-0
```
- `libgtk-4-1` + `libwebkitgtk-6.0-4` + GStreamer satisfy `nsh-linux-host` / `nsh-linux-app` (requires GTK 4.14+).
- `libvulkan1` + `mesa-vulkan-drivers` + Wayland/XKB + `libwebkit2gtk-4.1-0` (pulls GTK 3) satisfy `nsh-gpui-host`.
  - *Note:* Embedded web views under `--target gpui` on Wayland require Xwayland (`WAYLAND_DISPLAY= nsh run ... --target gpui`).
- `nsh-tui-host` and the `web` WASM runtimes require no extra system libraries.

### Running Targets
```bash
nsh run examples/gallery --target linux   # GTK 4 window
nsh run examples/counter --target tui     # Terminal (ratatui cell grid)
nsh run examples/hopper  --target gpui    # GPUI (Vulkan/Wayland window)
nsh run examples/tasks   --target web     # Local HTTP dev server
```

---

## 3. Internal Architecture

### Build Pipeline (`nsh-bundler`, Pure Rust — No Node.js)
1. **Oxc** strips TypeScript types.
2. **NSH JSX compiler** lowers JSX directly into imperative renderer calls (Solid-style: components run **once**, no virtual DOM diffing; dynamic expressions become fine-grained reactive bindings).
3. **Rolldown** bundles only app code into an ES module; `nsh`, `nsh/base`, `nsh/desktop`, `nsh/mobile` stay external because they are native runtime modules.
4. Compiled to **QuickJS bytecode** (`bundle.nshc`) with composed source maps. *(Pure-Rust apps skip JS/QuickJS completely.)*

### Two-Thread Runtime Model (`nsh-engine`)
Each NSH view/window is an isolated **engine** (no global singletons):

1. **Engine Thread:**
   - Runs app code (QuickJS VM for TSX, or native Rust).
   - Runs the native **Solid 1.9-style reactive graph** (`nsh-js` / `nsh-core`).
   - Queues lightweight native **ops** (no JSON bridge) and drains them on commit: evaluates `nsh-base`, **shapes/measures text** via the platform's real text engine (cached by content + width), computes Flexbox/Grid layout with **Taffy**, diffs frames/styles, and emits one **`MountBatch`**.
2. **Main / UI Thread:**
   - Applies each `MountBatch` in **one hop** to platform views.
   - **Never blocks on JS:** Native scrolling, gestures, `List` cell recycling, and UI-thread animations (`CADisplayLink` on iOS, UI-thread animator on Android, `requestAnimationFrame` on Web) run independently of the engine thread.

### Crate Layering
```text
nsh-core  ←  nsh-js  ←  nsh-engine  ←  nsh-platform-{linux,gpui,tui,macos,windows,ios,android,web}
   ↑
nsh-base  (unstyled accessible controls: Button, Dialog, Menu, Navigation, etc.)
```
Because `nsh-core` depends on neither OS toolkits nor a JS engine, `nsh test` runs the real runtime headless.

---

## 4. Platform Backends & Adding a New Platform

| Target | Views / Rendering | Text & Input | Notes / Embedding |
|---|---|---|---|
| **Linux** (`nsh-platform-linux`) | GTK 4 widgets | Pango; GTK `Text`/`TextView` | WebKitGTK 6.0, GStreamer; `AppView` crate |
| **GPUI** (`nsh-platform-gpui`) | GPUI (Vulkan/Metal/DirectX) | GPUI text system | Embeds as a GPUI `AppView` |
| **TUI** (`nsh-platform-tui`) | `ratatui` character cell grid | Cell grid (`pointsPerCell`, default `8×16`) | Keyboard & mouse; embeds in ratatui frame |
| **Web** (`nsh-platform-web`) | HTML/CSS DOM elements | Browser fonts/inputs (`Canvas.measureText`) | `nsh-core` in WASM; single-threaded `LocalEngine` |
| **iOS** (`nsh-platform-ios`) | UIKit (`UIView`) | CoreText; `UITextField`/`UITextView` | Direct Rust→ObjC FFI; `NativeShell.xcframework` (`NshAppView`); `NSURLSession`; `CADisplayLink` |
| **Android** (`nsh-platform-android`) | Android `View` (`FrameLayout`) | `StaticLayout`/`PrecomputedText`; `EditText` | `libnsh.so` (16 KB ELF-aligned) + JNI; `nsh.aar` (`NshView`); no Gradle (uses SDK build tools + `adb reverse`) |

### How a New Platform Backend Is Added
1. Register the OS variant in `nsh-core` (`Os`, default `Idiom`, platform prop routing).
2. Create `crates/nsh-platform-<target>` implementing the core traits:
   - **`MountSink`:** Receive `MountBatch` from the engine thread and apply view/style/frame mutations on the UI thread (e.g., Android encodes batches into a binary buffer over JNI in one hop).
   - **`TextEngine`:** Off-main-thread `prepare` / `measure` / `layout` for Taffy.
   - **`Assets`:** Asset resolution and off-main-thread image decoding.
3. Forward native input/lifecycle events back to the engine, wire a UI-thread animation tick, and implement async OS services (clipboard, dialogs, permissions, pickers, notifications, networking) incrementally.
4. Build a dev host (WebSocket + HMR), release runner / embedding artifact, and wire `--target <name>` into `nsh-cli` and `xtask`.

---

## 5. Apple Liquid Glass & Platform-Native Styling

NSH supports **Apple Liquid Glass** natively on **iOS 26+ and macOS 26+**:

- **Any view:** `glassEffect: "none" | "regular" | "clear"` and `glassTintColor?: ColorValue` in style, paired with `backdropFilter: "blur(16px)"` as an automatic fallback on older Apple OS versions, Android, Linux, Windows, and Web (skip in TUI).
- **Automatic on system controls:**
  - `TabBar` (`nsh/mobile`) → native `UITabBar` (Liquid Glass on iOS 26+, Material 3 navigation bar on Android).
  - Native navigation bar button groups (`UINavigationBar`).
  - System pull-down menus (`UIMenu`).
- **Desktop native chrome:** `<Window backdrop="window">` (`"none" | "window" | "sidebar" | "popover" | "hud"`), system title bar (`titleBar.style: "default"`), native application/context menus (`nsh/desktop`), semantic theme tokens (`bg-background`, `bg-card`, `text-foreground`, `border-border`, `bg-primary`), `nsh/base` accessible controls (`Button`, `Input`, `Switch`, `AlertDialog`), and mobile `Haptics`.

---

## 6. WebAssembly Usage & Bundle Sizes

- **Native targets:** **No WebAssembly** (pure native machine code + QuickJS for TSX).
- **Web target (`--target web`):** **Uses WebAssembly** for `nsh-core` (Taffy layout, reactive graph, styles, `nsh-base`), rendering to real HTML/CSS DOM elements (not `<canvas>`).
  - **TSX on Web:** App code runs on the browser's native JS engine (no QuickJS in WASM); `nsh package --target web` tree-shakes unused `nsh/base` components/modules (~**1.1 MB** download for core components; syntax grammars load lazily).
  - **Pure-Rust on Web (`examples/gallery-rs`):** Compiles the engine + entire gallery app into `nsh.wasm` with no `app.js`:
    - **3.3 MB** uncompressed
    - **1.06 MB** gzipped
    - **0.75 MB** brotli
  - **Prebuilt dev runtimes (`~/.nsh/runtime/web/`):** `nsh-dev.wasm` is **19 MB** and `nsh-browser.wasm` is **42 MB** because they bundle every component and dev tooling for instant startup without recompiling Rust.
