# Port86

Native macOS (`x86_64`) SwiftUI launcher, container manager, and control center for **`D3DMetal-x86`** (`Direct3D 10/11/12 & DXGI -> Metal 3`) and standalone **Wine**, enabling both **Windows daily software and 3D games** on Intel Macs running macOS 26 (Tahoe) with AMD/Intel Metal 3 GPUs.

- **Bundle ID**: `com.tesget512.port86` (registers `.exe` / `.msi` `CFBundleDocumentTypes` for Finder "Open With -> Port86")
- **Minimum macOS**: `macOS 14.0+` (`x86_64`, verified on `macOS 26.7.2` + AMD Radeon RX 6750 GRE)
- **Zero-Friction Dual Onboarding**:
  - **`.exe` / `.msi` Installers**: Drag-and-drop or Finder "Open With -> Port86", silent container initialization, and post-install `.lnk` shortcut capture into `~/Library/Application Support/Port86/library.json`.
  - **Portable / Green Folders**: Zero-copy symlinking into `drive_c/Port86Apps/<name>` with recursive `.exe` discovery (filtering `unins*`, `CrashReport*`, `_CommonRedist`, `vc_redist*`, `dxsetup*`), PE icon extraction, and per-app D3DMetal-x86 vs Wine Native backend toggles.
- **On-Demand Chinese/Japanese Fonts & Winetricks Automation**: Downloads and caches the **Open-Source Chinese/Japanese TrueType Fonts (LXGW Neo XiHei Plus)** (`LXGWNeoXiHeiPlus.ttf`, 霞鹜新晰黑) on first use, then configures `FontLink\SystemLink`, DPI presets (`96`/`120`/`144`/`192`), and one-click `app` / `game` winetricks presets. Korean requires importing custom fonts or running the `winetricks cjkfonts` verb.
- **Self-Contained Resource Discovery**:
  1. Explicit overrides (`PORT86_CLI_PATH` / `GPTK_X86_CLI`, `PORT86_RUNTIME_DIR` / `GPTK_X86_RUNTIME_DIR`)
  2. Embedded App Bundle resources (`Port86.app/Contents/Resources/bin/gptk-x86` & `runtime/`)
  3. User Application Support / standard CLI paths (`~/Library/Application Support/Port86/`, `~/Library/Application Support/GPTK-x86/`, `/usr/local/bin/gptk-x86`, `/opt/homebrew/bin/gptk-x86`, `~/.local/bin/gptk-x86`)
  4. Development workspace fallback (`tools/gptk-x86/gptk-x86` & `build/runtime` if launched from a monorepo checkout)
- **Dual Pluggable Wine Backends**:
  1. **CrossOver Isolated Overlay (`--crossover`)**: Per-bottle `CX_ROOT` overlay keeping `/Applications/CrossOver.app` unmodified.
  2. **Standalone Open-Source Wine (`--wine`)**: Auto-detects Gcenx `macOS_Wine_builds` (`/Applications/Wine *.app/Contents/Resources/wine`, verified on `wine-staging-11.21-macos-x64`) or custom Wine root + `WINEPREFIX`, mounting `D3DMetal-x86` via a cached non-destructive overlay without touching the source `.app`.

---

## Build & Package (Standalone)

Always use standard Apple macOS CLT paths (`/usr/bin:/bin:/usr/sbin:/sbin`) when building `Port86`:

### 1. Standalone SwiftUI Binary

```sh
PATH="/usr/bin:/bin:/usr/sbin:/sbin" xcrun -sdk macosx swift build -c release --arch x86_64
```

### 2. UI-Only `.app` Bundle

Builds `dist/Port86.app` + `.zip` + `.sha256` without bundling `D3DMetal-x86` binaries (uses `gptk-x86` / `D3DMetal-x86` installed under `~/Library/Application Support/Port86/` or `/usr/local/bin/`):

```sh
RELEASE_VERSION=v0.1.0-preview ./scripts/build-app.sh
```

### 3. All-in-One `.app` Bundle (Bundling `D3DMetal-x86`)

Pass any extracted `D3DMetal-x86-*-macos-x86_64/` release archive directory to embed `gptk-x86`, `gptk-x86-doctor`, `winemetal.so`, and the 8 Wine builtin DLLs directly inside `Port86.app/Contents/Resources/`:

```sh
RELEASE_VERSION=v0.1.0-preview ./scripts/build-app.sh --d3dmetal-dir /path/to/D3DMetal-x86-v0.1.0-preview-macos-x86_64
```

---

## Three-Repository Ecosystem & Licensing

- **GUI Frontend (`Tesget512/Port86`, this repository)**: [github.com/Tesget512/Port86](https://github.com/Tesget512/Port86) — **MIT License** ([LICENSE](LICENSE)).
- **CLI, Probe & Test Harness (`Tesget512/GPTK_For_x86`)**: [github.com/Tesget512/GPTK_For_x86](https://github.com/Tesget512/GPTK_For_x86) — **GNU General Public License v3.0 (`GPL-3.0`)**.
- **`D3DMetal-x86` Translation Engine (`Tesget512/mullion`, branch `x86-d3dmetal`)**: [github.com/Tesget512/mullion](https://github.com/Tesget512/mullion) — **GNU Lesser General Public License v2.1 or later (`LGPL-2.1-or-later`)**.
- **Binary Redistribution Note**: Combined all-in-one `.app` bundles created with `--d3dmetal-dir` contain `GPL-3.0` (`gptk-x86`, `gptk-x86-doctor`) and `LGPL-2.1` (`D3DMetal-x86`) components alongside `Port86` (`MIT`), and remain subject to their corresponding-source obligations.
