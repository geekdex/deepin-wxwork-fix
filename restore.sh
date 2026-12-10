#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WINE_PREFIX="${WINE_PREFIX:-$HOME/.deepinwine/Deepin-WXWork}"
USER_REG="$WINE_PREFIX/user.reg"
KWIN_RULES="$HOME/.config/kwinrulesrc"
BACKUP_ROOT="$SCRIPT_DIR/.backups"

if [[ ! -d "$BACKUP_ROOT" ]]; then
    echo "错误: 未找到备份目录 $BACKUP_ROOT" >&2
    exit 1
fi

LATEST_BACKUP=$(ls -1dt "$BACKUP_ROOT"/* 2>/dev/null | head -n 1 || true)
if [[ -z "$LATEST_BACKUP" ]]; then
    echo "错误: $BACKUP_ROOT 下没有任何备份。" >&2
    exit 1
fi

echo "正在从最近一次备份恢复: $LATEST_BACKUP"
echo "请确保企业微信已完全退出，否则退出时 Wine 会覆盖 user.reg。"

if [[ -f "$LATEST_BACKUP/user.reg" ]]; then
    cp -a "$LATEST_BACKUP/user.reg" "$USER_REG"
    echo "  已恢复: $USER_REG"
fi

if [[ -f "$LATEST_BACKUP/kwinrulesrc" ]]; then
    cp -a "$LATEST_BACKUP/kwinrulesrc" "$KWIN_RULES"
    echo "  已恢复: $KWIN_RULES"
else
    rm -f "$KWIN_RULES"
    echo "  已移除修复前不存在的: $KWIN_RULES"
fi

shopt -s nullglob
for orig_dll in \
    "$WINE_PREFIX/drive_c/Program Files (x86)/WXWork"/*/compatible_web/adj_orig.dll \
    "$WINE_PREFIX/drive_c/Program Files/WXWork"/*/compatible_web/adj_orig.dll \
    "$WINE_PREFIX/drive_c/Program Files (x86)/WXWork"/*/compatible_web/adj.orig.dll \
    "$WINE_PREFIX/drive_c/Program Files/WXWork"/*/compatible_web/adj.orig.dll; do
    target_dll="$(dirname "$orig_dll")/adj.dll"
    mv -f "$orig_dll" "$target_dll"
    echo "  已恢复原始浏览器 DLL: $target_dll"
done
for orig_exe in \
    "$WINE_PREFIX/drive_c/Program Files (x86)/WXWork"/*/compatible_web/WXWorkWeb.orig.exe \
    "$WINE_PREFIX/drive_c/Program Files/WXWork"/*/compatible_web/WXWorkWeb.orig.exe; do
    target_exe="$(dirname "$orig_exe")/WXWorkWeb.exe"
    mv -f "$orig_exe" "$target_exe"
    echo "  已恢复原始浏览器程序: $target_exe"
done
shopt -u nullglob

if command -v qdbus6 >/dev/null 2>&1; then
    qdbus6 org.kde.KWin /KWin reconfigure >/dev/null 2>&1 || true
elif command -v qdbus >/dev/null 2>&1; then
    qdbus org.kde.KWin /KWin reconfigure >/dev/null 2>&1 || true
fi

echo "回滚完成。"
