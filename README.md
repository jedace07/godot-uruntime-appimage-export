# AppImage Export for Godot 4

Exports Godot 4 Linux builds as standalone, **FUSE2-free** Type 2 AppImages directly from the Godot Editor or `--headless --export-release`.

## Why this plugin?

- **Zero FUSE2 dependency:** Powered by [`VHSgunzo/uruntime`](https://github.com/VHSgunzo/uruntime) (rolling latest release, cached per tag with offline fallback), which uses FUSE3 when available and automatically falls back to extract-and-run when FUSE is missing or blocked (such as inside containers or restricted sandboxes).
- **Zero `appimagetool` dependency:** No AppImage-inside-AppImage. Uses host `mksquashfs`/`mkdwarfs` when installed, or automatically self-bootstraps via `uruntime`'s embedded static tools on Linux.
- **Multi-architecture:** Automatically matches Godot's `binary_format/architecture` export setting (`x86_64`, `arm64`/`aarch64`, and `rv64`/`riscv64`).
- **SquashFS or DwarFS:** Ships standard SquashFS (Zstd/Gzip/XZ) by default for universal AppImage manager compatibility (Gear Lever, AppImageLauncher, file managers), with optional DwarFS for smaller/faster bundles.
- **Proper desktop integration:** Generates `.DirIcon`, hicolor PNG icons (`16×16` through `512×512`), a `.desktop` entry with `StartupWMClass`, and a POSIX `#!/bin/sh` `AppRun`. Copies sidecar `.pck` (when not embedded) and `.so` libraries (for GDExtensions) automatically.

## Installation

1. Copy `addons/appimage_export/` into your Godot project's `addons/` folder.
2. Enable **AppImage Export** in **Project → Project Settings → Plugins**.
3. Open **Project → Export**, select a **Linux** preset, and enable **Appimage → Enabled**.

## Export Options

| Option | Default | Description |
|---|---|---|
| `appimage/enabled` | `false` | Build a `.AppImage` after exporting the Linux binary. |
| `appimage/filesystem` | `SquashFS` | `SquashFS` (universal compatibility) or `DwarFS` (smaller/faster). |
| `appimage/squashfs_compression` | `Zstd` | SquashFS compression (`Zstd`, `Gzip`, or `XZ`). Ignored when using DwarFS. |
| `appimage/app_name` | Project name | `Name=` in the `.desktop` file. |
| `appimage/app_description` | Project description | `Comment=` in the `.desktop` file. |
| `appimage/categories` | `Game;` | `Categories=` in the `.desktop` file. |
| `appimage/icon` | Project icon | PNG/WebP/SVG icon converted into `.DirIcon` and hicolor icons. |
| `appimage/runtime_file` | *(auto)* | Optional local `uruntime` binary override. When empty, checks `~/.local/share/appimage/` and `~/.cache/godot-appimage-export/`, downloading once from `VHSgunzo/uruntime` GitHub Releases if absent. |
| `appimage/keep_raw_binary` | `false` | Keep or remove the raw exported binary beside the `.AppImage`. |

## Requirements

- **Godot 4.3+** (tested on Godot 4.8).
- **Linux host:** Only `curl` or `wget` (to download `uruntime` once on first export). If `mksquashfs`/`mkdwarfs` is already on `PATH`, it is used directly; otherwise `uruntime`'s embedded static tools are used automatically.
- **macOS / Windows host (cross-exporting Linux AppImages):** `mksquashfs` (e.g. `brew install squashfs`) or `mkdwarfs` on `PATH`, plus `curl`/`wget` to cache the target `uruntime` stub.

## License

Apache-2.0 — see [LICENSE](LICENSE) and [LICENSES/Apache-2.0.txt](LICENSES/Apache-2.0.txt). This repository follows the [REUSE 3.3 specification](https://reuse.software/).
