#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GAME_DIR="${GAME_DIR:-$HOME/Projects/Gal/Rance/Rance10_CN}"
if [[ ! -f "$GAME_DIR/Rance10.ain" ]]; then
  echo "note: no Rance10.ain in GAME_DIR=$GAME_DIR -- the icon falls back to AliceHub's artwork and" >&2
  echo "      the app asks for the game folder on first launch (set GAME_DIR=/path/to/game to avoid both)" >&2
fi
APP_OUT_DIR="${APP_OUT_DIR:-$HOME/Applications}"
APP_NAME="兰斯10"
APP_BUNDLE="$APP_OUT_DIR/$APP_NAME.app"

STAGE_DIR="$ROOT/macos/build/native/stage"
ANGLE_DIR="$ROOT/macos/build/angle"
SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"

rebuild_xsystem4_incremental() {
  echo "Rebuilding libxsystem4.a incrementally in /tmp (offline, arm64, zero Homebrew links)..."
  local tmp_build
  tmp_build="$(mktemp -d /tmp/xsystem4_macos_build.XXXXXX)"
  (
    trap 'rm -rf "$tmp_build"' EXIT
    export PATH="/opt/homebrew/opt/bison/bin:/opt/homebrew/opt/flex/bin:/opt/homebrew/bin:$PATH"
    export PKG_CONFIG_PATH="$STAGE_DIR/lib/pkgconfig"
    local gen_args=()
    if command -v ninja >/dev/null 2>&1; then
      gen_args=(-G Ninja)
    fi
    cmake -S "$ROOT/xsystem4" -B "$tmp_build" "${gen_args[@]+"${gen_args[@]}"}" \
      -DALICEHUB_MACOS=ON \
      -DCMAKE_SYSTEM_NAME=Darwin \
      -DCMAKE_SYSTEM_PROCESSOR=arm64 \
      -DCMAKE_OSX_SYSROOT="$SDK_PATH" \
      -DCMAKE_OSX_ARCHITECTURES=arm64 \
      -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0 \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX="$STAGE_DIR" \
      -DCMAKE_STAGING_PREFIX="$STAGE_DIR" \
      -DCMAKE_PREFIX_PATH="$STAGE_DIR" \
      -DCMAKE_FIND_ROOT_PATH="$STAGE_DIR" \
      -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" \
      -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
      -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
      -DBUILD_SHARED_LIBS=OFF \
      -DBUILD_TESTING=OFF \
      -DALICEHUB_ANGLE_INCLUDE_DIR="$ANGLE_DIR/include" \
      -DALICEHUB_ANGLE_LIB_DIR="$ANGLE_DIR/lib" \
      -DCMAKE_C_FLAGS=-fno-common \
      -DCMAKE_MODULE_PATH="$ROOT/cmake"
    cmake --build "$tmp_build" --parallel
    cmake --install "$tmp_build"
  )
}

needs_xsystem4_rebuild() {
  local lib="$STAGE_DIR/lib/libxsystem4.a"
  [[ ! -f "$lib" ]] && return 0
  [[ -n "$(find "$ROOT/xsystem4/src" "$ROOT/xsystem4/include" "$ROOT/xsystem4/subprojects/libsys4" \
    "$ROOT/xsystem4/CMakeLists.txt" "$ROOT/macos/EnginePlatformMac.h" "$ROOT/macos/EnginePlatformMac.m" \
    -type f \( -name '*.c' -o -name '*.h' -o -name '*.m' -o -name '*.y' -o -name '*.l' -o -name 'CMakeLists.txt' \) \
    -newer "$lib" -print -quit 2>/dev/null)" ]]
}

# 1. Ensure native C/ObjC static libraries and ANGLE Metal dylibs are up to date
if [[ "${1:-}" == "--full-bootstrap-deps" ]]; then
  "$ROOT/macos/build-native.sh"
elif [[ ! -f "$STAGE_DIR/lib/libSDL2.a" ]] || [[ ! -f "$ANGLE_DIR/lib/libGLESv2.dylib" ]]; then
  echo "Error: pre-staged dependencies missing under $STAGE_DIR or $ANGLE_DIR; pass --full-bootstrap-deps to bootstrap." >&2
  exit 1
elif [[ "${1:-}" == "--rebuild-native" ]] || [[ "${1:-}" == "--rebuild-xsystem4" ]] || needs_xsystem4_rebuild; then
  rebuild_xsystem4_incremental
fi

# Check whether FreeType enabled Apple's HVF outline support against MacOSX SDK
HVF_FLAGS=()
if [[ -f "$STAGE_DIR/include/freetype2/freetype/config/ftoption.h" ]] && \
   grep -q '^#define FT_CONFIG_OPTION_HVF' "$STAGE_DIR/include/freetype2/freetype/config/ftoption.h"; then
  echo "FreeType HVF outline support detected -> linking -weak-lhvf"
  HVF_FLAGS=("-Xlinker" "-weak-lhvf")
fi

# 2. Assemble in an isolated temporary directory; replace installed .app atomically at the end
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
STAGE_BUNDLE="$WORK/$APP_NAME.app"
mkdir -p \
  "$STAGE_BUNDLE/Contents/MacOS" \
  "$STAGE_BUNDLE/Contents/Frameworks" \
  "$STAGE_BUNDLE/Contents/Resources/zh-Hans.lproj"

# 3. Extract original high-res icon from Rance10.exe -> AppIcon.icns
python3 "$ROOT/macos/extract_exe_icon.py" \
  "$GAME_DIR/Rance10.exe" \
  "$STAGE_BUNDLE/Contents/Resources/AppIcon.icns" \
  "$ROOT/project/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png"

# 4. Copy shaders, fallback fonts, whitelisted global-unlock saves, and arm64 ANGLE Metal dylibs
cp -R "$ROOT/xsystem4/shaders" "$STAGE_BUNDLE/Contents/Resources/shaders"
cp -R "$ROOT/xsystem4/fonts"   "$STAGE_BUNDLE/Contents/Resources/fonts"

PATCH_SAVE_DIR="$GAME_DIR/补丁/rance10全回想存档/SaveData"
UNLOCK_STAGE="$WORK/unlock_whitelist"
mkdir -p "$UNLOCK_STAGE"
if [[ -d "$PATCH_SAVE_DIR" ]]; then
  UNREADABLE_PATCH="$(python3 - "$PATCH_SAVE_DIR" "$UNLOCK_STAGE" <<'PY'
import os, pathlib, shutil, sys
src = pathlib.Path(sys.argv[1])
dst = pathlib.Path(sys.argv[2])
whitelist = [
    "GlobalSave.asd", "Collection.asd", "CommonSystemData.sav",
    "AFCGMode.asd", "AFBGMMode.asd", "AFCommon.asd",
    "AFInfo.asd", "After.asd", "GameEnquete.asd",
]
by_lower = {f.name.lower(): f for f in src.iterdir() if f.is_file()}
unreadable = []
for canonical in whitelist:
    f = by_lower.get(canonical.lower())
    if f is None:
        continue
    if not os.access(f, os.R_OK):
        unreadable.append(f.name)
        continue
    out = dst / canonical
    shutil.copy2(f, out)
    os.chmod(out, 0o644)
print(",".join(unreadable))
PY
)"
  if [[ -n "$UNREADABLE_PATCH" ]]; then
    echo "warning: unreadable global unlock file(s) in $PATCH_SAVE_DIR ($UNREADABLE_PATCH)" >&2
    echo "         fix with: sudo chown -R \"\$USER\":staff \"$(dirname "$PATCH_SAVE_DIR")\" && sudo chmod -R u+rwX,go+rX \"$(dirname "$PATCH_SAVE_DIR")\"" >&2
  fi
fi

if compgen -G "$UNLOCK_STAGE/*" >/dev/null; then
  (cd "$UNLOCK_STAGE" && /usr/bin/zip -q -9 "$STAGE_BUNDLE/Contents/Resources/full_unlock_saves.zip" ./*)
elif [[ -f "$ROOT/project/app/src/main/res/raw/full_unlock_saves.zip" ]]; then
  python3 - "$ROOT/project/app/src/main/res/raw/full_unlock_saves.zip" "$UNLOCK_STAGE" <<'PY'
import pathlib, sys, zipfile
whitelist = {
    "globalsave.asd": "GlobalSave.asd",
    "collection.asd": "Collection.asd",
    "commonsystemdata.sav": "CommonSystemData.sav",
    "afcgmode.asd": "AFCGMode.asd",
    "afbgmmode.asd": "AFBGMMode.asd",
    "afcommon.asd": "AFCommon.asd",
    "afinfo.asd": "AFInfo.asd",
    "after.asd": "After.asd",
    "gameenquete.asd": "GameEnquete.asd",
}
dst = pathlib.Path(sys.argv[2])
with zipfile.ZipFile(sys.argv[1], "r") as zf:
    for info in zf.infolist():
        if info.is_dir():
            continue
        base = pathlib.PurePosixPath(info.filename).name.lower()
        if base in whitelist:
            (dst / whitelist[base]).write_bytes(zf.read(info.filename))
PY
  if compgen -G "$UNLOCK_STAGE/*" >/dev/null; then
    (cd "$UNLOCK_STAGE" && /usr/bin/zip -q -9 "$STAGE_BUNDLE/Contents/Resources/full_unlock_saves.zip" ./*)
  fi
else
  echo "warning: no full-unlock saves under $PATCH_SAVE_DIR; the import menu item will report them missing" >&2
fi

cp -f "$ANGLE_DIR/lib/libEGL.dylib"    "$STAGE_BUNDLE/Contents/Frameworks/libEGL.dylib"
cp -f "$ANGLE_DIR/lib/libGLESv2.dylib" "$STAGE_BUNDLE/Contents/Frameworks/libGLESv2.dylib"

# 5. Write Info.plist & zh-Hans localization
cat > "$STAGE_BUNDLE/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>zh_CN</string>
	<key>CFBundleDisplayName</key>
	<string>兰斯10</string>
	<key>CFBundleExecutable</key>
	<string>Rance10</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>io.github.alicehub.rance10.macos</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>兰斯10</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.04</string>
	<key>CFBundleVersion</key>
	<string>104</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.role-playing-games</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSSupportsAutomaticGraphicsSwitching</key>
	<true/>
</dict>
</plist>
EOF
printf 'APPL????' > "$STAGE_BUNDLE/Contents/PkgInfo"

cat > "$STAGE_BUNDLE/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" <<'EOF'
CFBundleName = "兰斯10";
CFBundleDisplayName = "兰斯10";
EOF
printf '\n' > "$STAGE_BUNDLE/Contents/Resources/zh-Hans.lproj/Localizable.strings"

# 6. Compile Swift/AppKit macOS shell and statically link xsystem4 + all static dependencies
echo "Compiling and linking Rance10 native arm64 macOS executable with Xcode swiftc..."
xcrun --sdk macosx swiftc \
  -O \
  -swift-version 5 \
  -target arm64-apple-macos14.0 \
  -sdk "$SDK_PATH" \
  -import-objc-header "$ROOT/macos/App/MacApp-Bridging-Header.h" \
  -I "$ROOT/macos" \
  -I "$STAGE_DIR/include" \
  -I "$STAGE_DIR/include/SDL2" \
  -I "$ANGLE_DIR/include" \
  "$ROOT/macos/App/Rance10Bridge.swift" \
  "$ROOT/macos/App/Rance10ModifierWindow.swift" \
  "$ROOT/macos/App/Rance10SaveEditorWindow.swift" \
  "$ROOT/macos/App/MacMenuBar.swift" \
  "$ROOT/macos/App/main.swift" \
  "$STAGE_DIR/lib/libxsystem4.a" \
  "$STAGE_DIR/lib/libsys4.a" \
  "$STAGE_DIR/lib/libcglm.a" \
  "$STAGE_DIR/lib/libSDL2.a" \
  "$STAGE_DIR/lib/libfreetype.a" \
  "$STAGE_DIR/lib/libffi.a" \
  "$STAGE_DIR/lib/libsndfile.a" \
  "$STAGE_DIR/lib/libvorbisfile.a" \
  "$STAGE_DIR/lib/libvorbisenc.a" \
  "$STAGE_DIR/lib/libvorbis.a" \
  "$STAGE_DIR/lib/libopus.a" \
  "$STAGE_DIR/lib/libogg.a" \
  "$STAGE_DIR/lib/libturbojpeg.a" \
  "$STAGE_DIR/lib/libwebp.a" \
  "$STAGE_DIR/lib/libsharpyuv.a" \
  "$STAGE_DIR/lib/libpng16.a" \
  "$STAGE_DIR/lib/libdeflate.a" \
  "${HVF_FLAGS[@]+"${HVF_FLAGS[@]}"}" \
  -L "$ANGLE_DIR/lib" \
  -lGLESv2 -lEGL \
  -lz -liconv -lm -lc++ \
  -Xlinker -rpath -Xlinker "@executable_path/../Frameworks" \
  -framework Cocoa \
  -framework Metal \
  -framework QuartzCore \
  -framework IOSurface \
  -framework CoreAudio \
  -framework AudioToolbox \
  -framework CoreVideo \
  -framework CoreGraphics \
  -framework CoreText \
  -framework GameController \
  -framework CoreHaptics \
  -framework Carbon \
  -framework IOKit \
  -framework ForceFeedback \
  -o "$STAGE_BUNDLE/Contents/MacOS/Rance10"

# 7. Strip extended attributes and perform deep ad-hoc code signing
xattr -cr "$STAGE_BUNDLE" 2>/dev/null || true
codesign --force --sign - "$STAGE_BUNDLE/Contents/Frameworks/libEGL.dylib"
codesign --force --sign - "$STAGE_BUNDLE/Contents/Frameworks/libGLESv2.dylib"
codesign --force --deep --sign - "$STAGE_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$STAGE_BUNDLE"

# 8. Atomic install (move any previous bundle to Trash as .app.old so emptying Trash won't trigger
# Launch Services unregister and evict the app from macOS Apps -> Games; rename back to .app to roll back)
mkdir -p "$APP_OUT_DIR"
if [[ -e "$APP_BUNDLE" ]]; then
  mkdir -p "$HOME/.Trash"
  TS="$(date +%Y%m%d-%H%M%S)"
  TRASH_COPY="$HOME/.Trash/${APP_NAME}_backup_${TS}.app.old"
  while [[ -e "$TRASH_COPY" ]]; do
    TS="${TS}_1"
    TRASH_COPY="$HOME/.Trash/${APP_NAME}_backup_${TS}.app.old"
  done
  mv "$APP_BUNDLE" "$TRASH_COPY"
  echo "Moved previous app bundle to Trash (rename back to .app to roll back): $TRASH_COPY"
fi
mv "$STAGE_BUNDLE" "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "Successfully built native arm64 Metal app: $APP_BUNDLE"
