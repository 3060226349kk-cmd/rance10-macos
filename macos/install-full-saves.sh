#!/bin/bash
set -euo pipefail

INCLUDE_SLOTS=0
POSITIONAL=()
for arg in "$@"; do
  case "$arg" in
    --include-slots)
      INCLUDE_SLOTS=1
      ;;
    -h|--help)
      echo "Usage: $(basename "$0") [--include-slots] [SRC_SAVE_DIR]"
      echo "  Default: installs ONLY the 9 whitelisted global gallery/collection unlock files"
      echo "           (never overwrites player progress save slots or user config files)."
      echo "  --include-slots: also copies preset progress slots and .qnt thumbnails"
      echo "                   (still excluding GameConfig/AFConfig/WindowSetting/Volume)."
      exit 0
      ;;
    *)
      POSITIONAL+=("$arg")
      ;;
  esac
done

SRC_SAVE_DIR="${POSITIONAL[0]:-$HOME/Projects/Gal/Rance/Rance10_CN/补丁/rance10全回想存档/SaveData}"
APP_SUPPORT="${RANCE10_HOME:-$HOME/Library/Application Support/Rance10}"
DST_SAVE_DIR="$APP_SUPPORT/SaveData"
BACKUP_DIR="$APP_SUPPORT/Backups"

if [[ ! -d "$SRC_SAVE_DIR" ]]; then
  echo "Error: 找不到源存档目录: $SRC_SAVE_DIR" >&2
  exit 1
fi

GLOBAL_UNLOCK_WHITELIST=(
  "GlobalSave.asd"
  "Collection.asd"
  "CommonSystemData.sav"
  "AFCGMode.asd"
  "AFBGMMode.asd"
  "AFCommon.asd"
  "AFInfo.asd"
  "After.asd"
  "GameEnquete.asd"
)

# 1. 检查待复制文件是否均具备读取权限
UNREADABLE_COUNT="$(python3 - "$SRC_SAVE_DIR" "$INCLUDE_SLOTS" <<'PY'
import os, pathlib, sys
src = pathlib.Path(sys.argv[1])
include_slots = sys.argv[2] == "1"
whitelist = {
    "globalsave.asd", "collection.asd", "commonsystemdata.sav",
    "afcgmode.asd", "afbgmmode.asd", "afcommon.asd",
    "afinfo.asd", "after.asd", "gameenquete.asd",
}
excluded_cfg = {
    "gameconfig.asd", "afconfig.asd", "3dconfig.vsf",
    "windowsetting.sav", "windowsetting.json", "volume.sav",
    "mousecursorsetting.sav", "showdpsetting.sav", "msgskip.msk",
}
allowed_exts = {".asd", ".vsf", ".sav", ".rsm", ".qnt"}
bad = 0
for f in src.iterdir():
    if not f.is_file():
        continue
    low = f.name.lower()
    if include_slots:
        if f.suffix.lower() not in allowed_exts or low in excluded_cfg:
            continue
    else:
        if low not in whitelist:
            continue
    if not os.access(f, os.R_OK):
        bad += 1
print(bad)
PY
)"

if [[ "$UNREADABLE_COUNT" != "0" ]]; then
  echo "Error: 源目录中有 $UNREADABLE_COUNT 个目标存档文件无读取权限。" >&2
  echo "请先在终端执行以下命令修复源存档权限后再运行本脚本：" >&2
  echo "  sudo chown -R \"\$USER\":staff \"$(dirname "$SRC_SAVE_DIR")\" && sudo chmod -R u+rwX,go+rX \"$(dirname "$SRC_SAVE_DIR")\"" >&2
  exit 2
fi

mkdir -p "$DST_SAVE_DIR" "$BACKUP_DIR"

# 2. 强制完整备份现有存档（备份失败或空包立即中止，绝不覆盖）
EXISTING_ITEMS="$(python3 -c 'import os,sys; print(sum(1 for n in os.listdir(sys.argv[1]) if n != ".DS_Store"))' "$DST_SAVE_DIR")"
if [[ "$EXISTING_ITEMS" != "0" ]]; then
  TS="$(date +%Y%m%d_%H%M%S)"
  REASON="before_global_unlock"
  [[ "$INCLUDE_SLOTS" == "1" ]] && REASON="before_full_patch_saves"
  BACKUP_ZIP="$BACKUP_DIR/SaveBackup_${TS}_${REASON}.zip"
  if ! /usr/bin/ditto -c -k --keepParent "$DST_SAVE_DIR" "$BACKUP_ZIP" || [[ ! -s "$BACKUP_ZIP" ]]; then
    rm -f "$BACKUP_ZIP"
    echo "Error: 自动备份现有存档失败，已中止写入以保护原存档。" >&2
    exit 3
  fi
  echo "已备份原有存档至: $BACKUP_ZIP"
fi

# 3. 严格按白名单暂存并原子安装到目标 SaveData（绝不就地篡改已签名 .app 包）
TMP_STAGE="$(mktemp -d)"
trap 'rm -rf "$TMP_STAGE"' EXIT

COPIED_COUNT="$(python3 - "$SRC_SAVE_DIR" "$TMP_STAGE" "$DST_SAVE_DIR" "$INCLUDE_SLOTS" <<'PY'
import os, pathlib, shutil, sys

src_dir = pathlib.Path(sys.argv[1])
stage_dir = pathlib.Path(sys.argv[2])
dst_dir = pathlib.Path(sys.argv[3])
include_slots = sys.argv[4] == "1"

canonical_whitelist = [
    "GlobalSave.asd", "Collection.asd", "CommonSystemData.sav",
    "AFCGMode.asd", "AFBGMMode.asd", "AFCommon.asd",
    "AFInfo.asd", "After.asd", "GameEnquete.asd",
]
whitelist_map = {n.lower(): n for n in canonical_whitelist}
excluded_cfg = {
    "gameconfig.asd", "afconfig.asd", "3dconfig.vsf",
    "windowsetting.sav", "windowsetting.json", "volume.sav",
    "mousecursorsetting.sav", "showdpsetting.sav", "msgskip.msk",
}
allowed_exts = {".asd", ".vsf", ".sav", ".rsm", ".qnt"}

src_by_lower = {f.name.lower(): f for f in src_dir.iterdir() if f.is_file()}
selected = []
for low, canonical in whitelist_map.items():
    if low in src_by_lower:
        selected.append((src_by_lower[low], canonical))

if include_slots:
    for f in sorted(src_dir.iterdir(), key=lambda p: p.name.lower()):
        if not f.is_file():
            continue
        low = f.name.lower()
        if low in whitelist_map or low in excluded_cfg:
            continue
        if f.suffix.lower() in allowed_exts:
            selected.append((f, f.name))

for src_path, out_name in selected:
    staged = stage_dir / out_name
    shutil.copy2(src_path, staged)
    os.chmod(staged, 0o644)

for staged in sorted(stage_dir.iterdir()):
    tmp_dst = dst_dir / f".{staged.name}.tmp.{os.getpid()}"
    shutil.copy2(staged, tmp_dst)
    os.chmod(tmp_dst, 0o644)
    os.replace(tmp_dst, dst_dir / staged.name)

print(len(selected))
PY
)"

if [[ "$COPIED_COUNT" == "0" ]]; then
  echo "Error: 未在 $SRC_SAVE_DIR 中找到可安装的全局解锁存档文件。" >&2
  exit 4
fi

if [[ "$INCLUDE_SLOTS" == "1" ]]; then
  echo "已安装 $COPIED_COUNT 个全回想全局解锁与预设存档槽文件（已排除本地设置文件）至: $DST_SAVE_DIR"
else
  echo "已按白名单安全安装 $COPIED_COUNT 个全回想/全图鉴全局解锁文件（保留玩家现有进度槽与设置）至: $DST_SAVE_DIR"
fi
