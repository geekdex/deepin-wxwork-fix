#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WINE_PREFIX="${WINE_PREFIX:-$HOME/.deepinwine/Deepin-WXWork}"
USER_REG="$WINE_PREFIX/user.reg"
KWIN_RULES="$HOME/.config/kwinrulesrc"
BACKUP_ROOT="$SCRIPT_DIR/.backups"
TIMESTAMP="$(date +%Y%m%d_%H%M%S)"
BACKUP_DIR="$BACKUP_ROOT/$TIMESTAMP"

echo "[1/6] 检查容器目录: $WINE_PREFIX"
if [[ ! -d "$WINE_PREFIX" ]]; then
    echo "错误: 未找到 Wine 容器目录 $WINE_PREFIX，请先启动过一次企业微信。" >&2
    exit 1
fi

echo "[2/6] 安全停止运行中的企业微信与 wineserver 进程..."
stop_wxwork_processes() {
    local pids
    pids=$(ps -eo pid=,args= | awk '
        /WXWork\.exe|WXWorkWeb(\.orig)?\.exe|WeMail\.exe|WeMailNode(_x64)?\.exe|WXDrive_x64\.exe|wecom-agent\.exe|WeChatOCR\.exe|FlutterPlugins\.exe|crashpad_handler\.exe|winedbg|deepin-wine10-stable\/.*wineserver|spark_run_v4\.sh Deepin-WXWork/ && !/awk/ {print $1}
    ' || true)

    if [[ -z "$pids" ]]; then
        echo "  未发现运行中的企业微信进程。"
        return 0
    fi

    echo "  发送 SIGTERM 给进程: $pids"
    echo "$pids" | xargs -r kill 2>/dev/null || true

    local i
    for i in 1 2 3; do
        sleep 1
        pids=$(ps -eo pid=,args= | awk '
            /WXWork\.exe|WXWorkWeb(\.orig)?\.exe|WeMail\.exe|WeMailNode(_x64)?\.exe|WXDrive_x64\.exe|wecom-agent\.exe|WeChatOCR\.exe|FlutterPlugins\.exe|crashpad_handler\.exe|winedbg|deepin-wine10-stable\/.*wineserver|spark_run_v4\.sh Deepin-WXWork/ && !/awk/ {print $1}
        ' || true)
        [[ -z "$pids" ]] && break
    done

    if [[ -n "$pids" ]]; then
        echo "  强制结束残留进程 (SIGKILL): $pids"
        echo "$pids" | xargs -r kill -9 2>/dev/null || true
        sleep 1
    fi
}
stop_wxwork_processes

echo "[3/6] 备份当前配置到: $BACKUP_DIR"
mkdir -p "$BACKUP_DIR"
[[ -f "$USER_REG" ]] && cp -a "$USER_REG" "$BACKUP_DIR/user.reg"
[[ -f "$KWIN_RULES" ]] && cp -a "$KWIN_RULES" "$BACKUP_DIR/kwinrulesrc"

echo "[4/6] 应用 Wine 注册表与 KWin 窗口规则优化..."
python3 "$SCRIPT_DIR/scripts/merge_configs.py" \
    --user-reg "$USER_REG" \
    --patch-reg "$SCRIPT_DIR/configs/wine-wxwork.reg" \
    --kwinrules "$KWIN_RULES" \
    --kwin-snippet "$SCRIPT_DIR/configs/kwinrulesrc.wxwork"

echo "[5/6] 部署内置浏览器 adj.dll (--no-sandbox IAT 注入代理)..."
PROXY_SRC="$SCRIPT_DIR/src/adj_proxy.c"
PROXY_DEF="$SCRIPT_DIR/src/adj_proxy.def"
PROXY_BIN="$SCRIPT_DIR/bin/adj.dll"
if [[ ! -f "$PROXY_BIN" ]] || ([[ -f "$PROXY_SRC" ]] && [[ "$PROXY_SRC" -nt "$PROXY_BIN" ]]) || ([[ -f "$PROXY_DEF" ]] && [[ "$PROXY_DEF" -nt "$PROXY_BIN" ]]); then
    if command -v i686-w64-mingw32-gcc >/dev/null 2>&1; then
        mkdir -p "$SCRIPT_DIR/bin"
        i686-w64-mingw32-gcc -shared -O2 -s -static-libgcc "$PROXY_SRC" "$PROXY_DEF" -o "$PROXY_BIN"
        echo "  已重新编译代理 DLL: $PROXY_BIN"
    fi
fi

if [[ -f "$PROXY_BIN" ]]; then
    PROXY_SHA=$(sha256sum "$PROXY_BIN" | awk '{print $1}')
    shopt -s nullglob
    for web_dir in \
        "$WINE_PREFIX/drive_c/Program Files (x86)/WXWork"/*/compatible_web \
        "$WINE_PREFIX/drive_c/Program Files/WXWork"/*/compatible_web; do
        # 若此前部署过 WXWorkWeb.exe 包装器，先恢复原始 WXWorkWeb.exe（保持 PID 一致）
        if [[ -f "$web_dir/WXWorkWeb.orig.exe" ]]; then
            mv -f "$web_dir/WXWorkWeb.orig.exe" "$web_dir/WXWorkWeb.exe"
            echo "  已恢复原始 WXWorkWeb.exe: $web_dir/WXWorkWeb.exe"
        fi

        # 兼容旧版命名 adj.orig.dll -> 迁移为无点号的 adj_orig.dll（避免 Wine PE 转发器按首个 '.' 解析死循环）
        if [[ -f "$web_dir/adj.orig.dll" && ! -f "$web_dir/adj_orig.dll" ]]; then
            mv -f "$web_dir/adj.orig.dll" "$web_dir/adj_orig.dll"
        fi

        target_dll="$web_dir/adj.dll"
        orig_dll="$web_dir/adj_orig.dll"
        [[ -f "$target_dll" || -f "$orig_dll" ]] || continue

        if [[ -f "$target_dll" ]]; then
            target_sha=$(sha256sum "$target_dll" | awk '{print $1}')
            target_size=$(stat -c%s "$target_dll")
            if [[ "$target_sha" != "$PROXY_SHA" ]] && [[ ! -f "$orig_dll" || "$target_size" -gt 40000 ]]; then
                # 仅在目标不是代理本身且尚未备份（或官方升级覆盖了更大的真实 DLL）时备份为 adj_orig.dll
                mv -f "$target_dll" "$orig_dll"
                echo "  已备份原始浏览器 DLL: $orig_dll"
            fi
        fi

        if [[ ! -f "$target_dll" ]] || [[ "$(sha256sum "$target_dll" | awk '{print $1}')" != "$PROXY_SHA" ]]; then
            cp -f "$PROXY_BIN" "$target_dll"
            echo "  已部署代理 DLL: $target_dll"
        else
            echo "  代理 DLL 已是最新: $target_dll"
        fi
    done
    shopt -u nullglob
else
    echo "  警告: 未找到 $PROXY_BIN，跳过 adj.dll 代理部署。" >&2
fi

echo "[6/6] 清理 CEF 渲染缓存并热重载 KWin 规则..."
WXWORK_DOC_DIR="$WINE_PREFIX/drive_c/users/$USER/Documents/WXWork"
WXWORK_LOCAL_DIR="$WINE_PREFIX/drive_c/users/$USER/AppData/Local"
for cache_dir in \
    "$WXWORK_DOC_DIR/qtCef/GPUCache" \
    "$WXWORK_DOC_DIR/qtCef/DawnCache" \
    "$WXWORK_DOC_DIR/Global/CefCache"; do
    if [[ -d "$cache_dir" ]]; then
        rm -rf "$cache_dir"
        echo "  已清理缓存: $cache_dir"
    fi
done

if command -v qdbus6 >/dev/null 2>&1; then
    qdbus6 org.kde.KWin /KWin reconfigure >/dev/null 2>&1 || true
    echo "  已通知 KWin 重新加载窗口规则 (qdbus6)。"
elif command -v qdbus >/dev/null 2>&1; then
    qdbus org.kde.KWin /KWin reconfigure >/dev/null 2>&1 || true
    echo "  已通知 KWin 重新加载窗口规则 (qdbus)。"
fi

echo ""
echo "=========================================="
echo " 修复完成！请重新启动企业微信进行验证。"
echo " 如需回滚，可执行: $SCRIPT_DIR/restore.sh"
echo "=========================================="
