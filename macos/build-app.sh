#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GAME_DIR="${GAME_DIR:-$HOME/Projects/Rance10_CN}"
if [[ ! -f "$GAME_DIR/Rance10.ain" ]]; then
  echo "note: no Rance10.ain in GAME_DIR=$GAME_DIR -- the icon falls back to AliceHub's artwork and" >&2
  echo "      the app asks for the game folder on first launch (set GAME_DIR=/path/to/game to avoid both)" >&2
fi
APP_OUT_DIR="${APP_OUT_DIR:-$HOME/Applications}"
APP_NAME="兰斯10"
APP_BUNDLE="$APP_OUT_DIR/$APP_NAME.app"

STAGE_DIR="$ROOT/macos/build/native/stage"
ANGLE_DIR="$ROOT/macos/build/angle"

# 1. Ensure native C/ObjC static libraries and ANGLE Metal dylibs are built
if [[ "${1:-}" == "--rebuild-native" ]] || [[ ! -f "$STAGE_DIR/lib/libxsystem4.a" ]] || [[ ! -f "$ANGLE_DIR/lib/libGLESv2.dylib" ]]; then
  "$ROOT/macos/build-native.sh"
fi

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"

# Check whether FreeType enabled Apple's HVF outline support against MacOSX27.2.sdk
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

# 4. Copy shaders, fallback fonts, full-unlock saves, and arm64 ANGLE Metal dylibs
cp -R "$ROOT/xsystem4/shaders" "$STAGE_BUNDLE/Contents/Resources/shaders"
cp -R "$ROOT/xsystem4/fonts"   "$STAGE_BUNDLE/Contents/Resources/fonts"
PATCH_SAVE_DIR="$GAME_DIR/补丁/rance10全回想存档/SaveData"
if [[ -d "$PATCH_SAVE_DIR" ]] && [[ "$(python3 -c 'import os,sys,pathlib; print(sum(1 for f in pathlib.Path(sys.argv[1]).iterdir() if f.is_file() and not os.access(f, os.R_OK)))' "$PATCH_SAVE_DIR")" == "0" ]]; then
  (cd "$PATCH_SAVE_DIR" && /usr/bin/zip -q -9 "$STAGE_BUNDLE/Contents/Resources/full_unlock_saves.zip" ./*)
elif [[ -f "$ROOT/project/app/src/main/res/raw/full_unlock_saves.zip" ]]; then
  cp -f "$ROOT/project/app/src/main/res/raw/full_unlock_saves.zip" "$STAGE_BUNDLE/Contents/Resources/full_unlock_saves.zip"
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

# 8. Atomic install
mkdir -p "$APP_OUT_DIR"
rm -rf "$APP_BUNDLE"
mv "$STAGE_BUNDLE" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -f "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "Successfully built native arm64 Metal app: $APP_BUNDLE"
