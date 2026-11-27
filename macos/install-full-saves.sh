#!/bin/bash
set -euo pipefail

SRC_SAVE_DIR="${1:-$HOME/Projects/Rance10_CN/补丁/rance10全回想存档/SaveData}"
APP_BUNDLE="${APP_BUNDLE:-$HOME/Applications/兰斯10.app}"
APP_SUPPORT="$HOME/Library/Application Support/Rance10"
DST_SAVE_DIR="$APP_SUPPORT/SaveData"
BACKUP_DIR="$APP_SUPPORT/Backups"

if [[ ! -d "$SRC_SAVE_DIR" ]]; then
  echo "Error: 找不到源存档目录: $SRC_SAVE_DIR" >&2
  exit 1
fi

# 1. 检查是否所有文件均已具备读取权限
UNREADABLE_COUNT="$(python3 -c 'import os,sys,pathlib; print(sum(1 for f in pathlib.Path(sys.argv[1]).iterdir() if f.is_file() and not os.access(f, os.R_OK)))' "$SRC_SAVE_DIR")"
if [[ "$UNREADABLE_COUNT" != "0" ]]; then
  echo "Error: 源目录中仍有 $UNREADABLE_COUNT 个文件无读取权限（属主为 root 或 _mds_stores）。" >&2
  echo "请先在终端执行以下命令修复源存档权限后再运行本脚本：" >&2
  echo "  sudo chown -R \"\$USER\":staff \"$(dirname "$SRC_SAVE_DIR")\" && sudo chmod -R u+rwX,go+rX \"$(dirname "$SRC_SAVE_DIR")\"" >&2
  exit 2
fi

mkdir -p "$DST_SAVE_DIR" "$BACKUP_DIR"

# 2. 备份现有存档
if [[ -n "$(ls -A "$DST_SAVE_DIR" 2>/dev/null || true)" ]]; then
  TS="$(date +%Y%m%d_%H%M%S)"
  BACKUP_ZIP="$BACKUP_DIR/SaveBackup_${TS}_before_patch_saves.zip"
  /usr/bin/ditto -c -k --keepParent "$DST_SAVE_DIR" "$BACKUP_ZIP"
  echo "已备份原有存档至: $BACKUP_ZIP"
fi

# 3. 写入全部全回想存档与缩略图至当前生效目录 ~/Library/Application Support/Rance10/SaveData
TMP_STAGE="$(mktemp -d)"
trap 'rm -rf "$TMP_STAGE"' EXIT

cp -f "$SRC_SAVE_DIR"/* "$TMP_STAGE"/
chmod 0644 "$TMP_STAGE"/*
cp -f "$TMP_STAGE"/* "$DST_SAVE_DIR"/
FILE_COUNT="$(ls -1 "$TMP_STAGE" | wc -l | tr -d ' ')"
echo "已将 $FILE_COUNT 个全回想存档与缩略图写入: $DST_SAVE_DIR"

# 4. 同步打入 兰斯10.app 内置资源包 Contents/Resources/full_unlock_saves.zip 并重新深度签名
if [[ -d "$APP_BUNDLE" ]]; then
  RES_ZIP="$APP_BUNDLE/Contents/Resources/full_unlock_saves.zip"
  rm -f "$RES_ZIP"
  (cd "$TMP_STAGE" && /usr/bin/zip -q -9 "$RES_ZIP" ./*)
  xattr -cr "$APP_BUNDLE" 2>/dev/null || true
  codesign --force --sign - "$APP_BUNDLE/Contents/Frameworks/libEGL.dylib"
  codesign --force --sign - "$APP_BUNDLE/Contents/Frameworks/libGLESv2.dylib"
  codesign --force --deep --sign - "$APP_BUNDLE"
  codesign --verify --deep --strict "$APP_BUNDLE"
  echo "已更新应用内置全回想存档包并完成签名校验: $RES_ZIP"
fi
