# Rance X (Rance 10) · Native macOS Port

[简体中文](README.md) | [日本語](README.ja.md) | **English**

This turns AliceSoft's *Rance X* (*Rance 10*, System 4 engine) into a macOS app that runs natively on Apple Silicon: arm64 code, with OpenGL ES translated to Metal by ANGLE. No Wine, CrossOver or Rosetta.

The engine is [xsystem4](https://github.com/nunuhara/xsystem4) as found in [AliceHub](https://github.com/TomorrowX6/AliceHub). On top of it this repository adds a macOS platform layer and a Swift/AppKit shell with Chinese menus, an in-game modifier (cheat panel) and a save editor.

This repository contains **no game files**. Please buy the game yourself. Building and running only read your own game folder: it is never modified and the game is never copied into the app.

> This is an unofficial port. It is not affiliated with AliceSoft.

## How it works

- xsystem4 and its dependencies (SDL2, FreeType, libjpeg-turbo, libwebp, libpng, libsndfile, libvorbis, libopus, libffi, libdeflate, cglm) are downloaded from their official release archives, built as static arm64 libraries and linked into a single executable.
- OpenGL ES comes from ANGLE's Metal backend. The build script takes the arm64 `libEGL.dylib` and `libGLESv2.dylib` (BSD license) out of an installed Chrome, Edge or Electron app and bundles them.
- The app reads the game folder in place. Saves, settings and logs go to `~/Library/Application Support/Rance10/`.

## Test environment

| Item | Version |
|---|---|
| Machine | Apple M1 Pro (MacBook Pro 16-inch) |
| OS | macOS 27.2.1 (26B131) |
| Xcode | 27.2 (27B52), Apple clang 21.0.0, Swift 6.4.2 |
| Homebrew | cmake 4.5.1, ninja 1.13.2, bison 3.8.2, flex 2.7.3, pkgconf 3.0.11 |

**Requirements**: an Apple Silicon Mac and Xcode 26 or later. We have only built and tested in the environment above; older macOS or Xcode versions may not build or run. The app declares macOS 14 as its minimum, but nothing below 27.2 has been tested.

## Tested game version

The Simplified Chinese edition of *Rance 10*, `Version.txt` 1.04. Other editions (Japanese, English and so on) have not been tested.

| File | SHA-256 |
|---|---|
| `Rance10.ain` | `18dd09207ec62e1543033c4bd7801386132ab1879c82c4425d493f4bb14b9d8f` |

A different hash does not mean the port will fail; it only means that version is untested.

## Dependencies

- Xcode, including the command line tools (which also provide `python3`)
- Homebrew: `brew install cmake ninja bison flex pkgconf`. The bison that ships with macOS is too old, so the build script uses Homebrew's.
- An app with ANGLE inside, installed in `/Applications`: Google Chrome, Microsoft Edge, or any Electron app (Visual Studio Code, for example). Alternatively, set `ANGLE_LIB_DIR` to a folder that holds `libEGL.dylib` and `libGLESv2.dylib`. Once staged, the copy in `macos/build/angle` keeps being used; set `ANGLE_RESTAGE=1` to stage it again.
- Network access: the first build downloads the sources of SDL2 2.30.9, FreeType 2.15.0, libjpeg-turbo 3.1.0, libwebp 1.3.2, libpng 1.6.47, libogg 1.3.5, libvorbis 1.3.7, opus 1.5.2, libsndfile (kichikuou's fork), libffi 3.4.6, libdeflate 1.25 and cglm 0.9.2, plus the Khronos headers. Release archives are checked against hashes; FreeType is fetched by git tag and the Khronos headers come from their main branch.

## Building

```sh
GAME_DIR="/path/to/Rance10" macos/build-app.sh
```

- This produces `~/Applications/兰斯10.app`. Set `APP_OUT_DIR` to put it elsewhere. The bundle is strictly codesign-verified in a temporary directory before atomic install, moving any existing bundle to `~/.Trash` as a rollback copy.
- The first build downloads and compiles every dependency, which takes a few minutes. Subsequent runs automatically detect C/ObjC engine source changes; pass `--rebuild-native` to force an engine rebuild.
- `GAME_DIR` is used to extract the icon from `Rance10.exe` and to bundle the full-recollection saves (below). You can build without it: the icon then falls back to AliceHub's, and the app asks for the game folder on first launch.
- Full-recollection saves: if the game folder contains `补丁/rance10全回想存档/SaveData` (shipped with the Chinese patch), the build packages only the 9 global unlock files on a strict whitelist (never progress slots or config files) for backup-protected menu import.

## Running

- On first launch, if the game is not in the default location (`~/Projects/Gal/Rance/Rance10_CN`), a dialog asks for the game's root folder (the one containing `Rance10.ain`). The choice is remembered.
- Saves, settings and logs: `~/Library/Application Support/Rance10/`. All engine and HLL writes stay strictly inside the save directory and use atomic `tmp → fflush → fsync → rename` + parent-dir `fsync` commits without ever touching the game folder.
- Per-screen refresh-rate awareness locks >60 Hz ProMotion panels to a steady 60 fps (protected against imported PC `GameConfig.asd` disabling VSync) while keeping 60 Hz panels on native VSync. OP movies can be skipped with a single click, Return, Space, or Esc; two-finger trackpad scrolling accumulates precise deltas.
- Menus (in Simplified Chinese):
  - 编辑 (Edit): Undo/Cut/Copy/Paste/Select All supporting `⌘V` paste into in-game text fields and safe multi-byte CJK backspace
  - 显示与缩放 (Display & Scaling): single full-screen entry (`⌃⌘F`, notch-safe), window size presets (including `1920×1080` and `⌘0` fit desktop), UI font and scrollbar scaling, Retina 2× text supersampling (on by default, `3840×2160` internal FBO; toggle preserved in menu & modifier panel, applies after a restart), lossless screenshots (`⇧⌘S`, yielding `⌘S` to the save editor)
  - 修改器 (Modifier): live in-game modifier panel (`⌘M`; Minimize moved to `⌥⌘M`), clear all locks
  - 存档与帮助 (Saves & Help): save & NG+ global editor (`⇧⌘E` toggle; includes 22 global NG+ fields, `allStatusPer`, 4-nation arrays, natural slot sorting), verified ZIP save backups, PC save import (auto-detecting `SaveData`), whitelist full-recollection import (protected against stale-RAM overwrite on quit), keyboard/trackpad guide, digital manual, engine log, choosing the game folder again

## Differences from upstream

The initial commit holds the files used by the macOS build from AliceHub `2816340` unmodified (omitting upstream CI config). Subsequent commits merge upstream AliceHub through `0353203` (PRs #191–#207, including native Windows PC save support across System 4.0–4.3) and layer this macOS port's changes on top:

- added `macos/`: the macOS platform layer, atomic build scripts, and the *Rance 10* AppKit/SwiftUI shell (menus, live modifier, save & NG+ editor)
- changed `xsystem4/`: macOS build & per-screen 60 fps pacing, Retina 2× supersampling & glyph cache, atomic save writes & read-only game dir isolation, focus/dialog key clearing & background save flush, trackpad wheel accumulator, CJK paste/width truncation, modifier hooks, and more

To see every change: `git diff $(git rev-list --max-parents=0 HEAD) HEAD`

## Notes for AI agents

If you are an agent building this for a player:

1. Ask the player for the path of their game folder first. Never copy game files into the repository or commit them.
2. Check the version against the SHA-256 above. If it does not match, tell the player that this version is untested before you continue.
3. Run `GAME_DIR=… macos/build-app.sh`. It replaces an existing `兰斯10.app` in `APP_OUT_DIR` (default `~/Applications`), so ask the player before overwriting one.
4. When something fails, read the script output first; the engine's own build logs are under `macos/build/native/`.

## Layout

| Path | Contents |
|---|---|
| `macos/build-app.sh` | builds and installs `兰斯10.app` |
| `macos/build-native.sh`, `macos/CMakeLists.txt` | download and static build of the engine and its dependencies (versions and hashes live in CMakeLists.txt) |
| `macos/stage-angle.sh` | takes arm64 ANGLE out of an installed app and fetches the Khronos headers |
| `macos/EnginePlatformMac.m`, `.h` | the engine's macOS platform layer: window and Retina handling, 60 fps pacing, the bridge to the shell |
| `macos/App/` | the *Rance 10* AppKit/SwiftUI shell: menus, modifier panel, save and card editor |
| `macos/install-full-saves.sh` | installs the full-recollection saves from the command line (backs up first) |
| `macos/extract_exe_icon.py` | extracts the icon from `Rance10.exe` |
| `xsystem4/` | the engine, including this port's changes |
| `cmake/`, `ios/patch-libffi.cmake`, `project/…/ic_launcher.png` | upstream build helpers and the fallback icon |

## Credits

- [TomorrowX6/AliceHub](https://github.com/TomorrowX6/AliceHub), the multi-platform AliceSoft engine collection this port is based on
- [nunuhara/xsystem4](https://github.com/nunuhara/xsystem4) and libsys4, the open-source implementation of the System 4 engine
- [kichikuou/libsndfile](https://github.com/kichikuou/libsndfile)
- ANGLE (Google), SDL2, FreeType, libjpeg-turbo, libwebp, libpng, Xiph.Org's ogg / vorbis / opus, libffi, libdeflate, cglm
- Fallback fonts: HanaMinA (Hanazono Mincho) and VL Gothic, shipped with xsystem4 (licenses in `xsystem4/fonts/`)

## License

[GPL-2.0-or-later](LICENSE), as upstream. The license does not cover the game itself.
