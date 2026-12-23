#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
APP_NAME="Mac快捷助手"
APP_BUNDLE="$BUILD_DIR/${APP_NAME}.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_PLUGINS="$APP_CONTENTS/PlugIns"
APPEX_BUNDLE="$APP_PLUGINS/MacSVNFinderSync.appex"
APPEX_CONTENTS="$APPEX_BUNDLE/Contents"
APPEX_MACOS="$APPEX_CONTENTS/MacOS"

SDK_PATH="$(xcrun --show-sdk-path)"
MIN_MACOS="13.0"
ARCH="$(uname -m)"

DO_INSTALL=false
DO_DMG=false
for arg in "$@"; do
    case "$arg" in
        --install) DO_INSTALL=true ;;
        --dmg)     DO_DMG=true ;;
    esac
done

HOST_SOURCES=(
    "$ROOT_DIR/Sources/Shared/Models.swift"
    "$ROOT_DIR/Sources/Shared/Logger.swift"
    "$ROOT_DIR/Sources/Shared/ConfigStore.swift"
    "$ROOT_DIR/Sources/HostApp/AccountStore.swift"
    "$ROOT_DIR/Sources/HostApp/FSEventsWatcher.swift"
    "$ROOT_DIR/Sources/HostApp/UIHelpers.swift"
    "$ROOT_DIR/Sources/HostApp/SVNService.swift"
    "$ROOT_DIR/Sources/HostApp/SVNService+Extended.swift"
    "$ROOT_DIR/Sources/HostApp/UtilityTools.swift"
    "$ROOT_DIR/Sources/HostApp/HashWindow.swift"
    "$ROOT_DIR/Sources/HostApp/WindowManager.swift"
    "$ROOT_DIR/Sources/HostApp/AccountsWindow.swift"
    "$ROOT_DIR/Sources/HostApp/UpdateWindow.swift"
    "$ROOT_DIR/Sources/HostApp/CheckoutWindow.swift"
    "$ROOT_DIR/Sources/HostApp/CommitWindow.swift"
    "$ROOT_DIR/Sources/HostApp/OperationLogWindow.swift"
    "$ROOT_DIR/Sources/HostApp/StatusWindow.swift"
    "$ROOT_DIR/Sources/HostApp/LogWindow.swift"
    "$ROOT_DIR/Sources/HostApp/DiffWindow.swift"
    "$ROOT_DIR/Sources/HostApp/RepoBrowserWindow.swift"
    "$ROOT_DIR/Sources/HostApp/BranchSwitchMergeWindow.swift"
    "$ROOT_DIR/Sources/HostApp/BlameWindow.swift"
    "$ROOT_DIR/Sources/HostApp/SSLDiagnosticsWindow.swift"
    "$ROOT_DIR/Sources/HostApp/OnboardingWindow.swift"
    "$ROOT_DIR/Sources/HostApp/PreferencesWindow.swift"
    "$ROOT_DIR/Sources/HostApp/AppDelegate.swift"
    "$ROOT_DIR/Sources/HostApp/main.swift"
)

APPEX_SOURCES=(
    "$ROOT_DIR/Sources/Shared/Models.swift"
    "$ROOT_DIR/Sources/Shared/Logger.swift"
    "$ROOT_DIR/Sources/Shared/ConfigStore.swift"
    "$ROOT_DIR/Sources/FinderSync/FinderSync.swift"
)

compile_host() {
    local arch="$1"
    local out="$2"
    swiftc \
        -target "${arch}-apple-macos${MIN_MACOS}" \
        -sdk "$SDK_PATH" \
        -O \
        -module-name MacSVN \
        -framework AppKit \
        -framework CoreServices \
        -framework Foundation \
        -framework Security \
        -framework ServiceManagement \
        "${HOST_SOURCES[@]}" \
        -o "$out"
}

compile_appex() {
    local arch="$1"
    local out="$2"
    swiftc \
        -target "${arch}-apple-macos${MIN_MACOS}" \
        -sdk "$SDK_PATH" \
        -O \
        -module-name MacSVNFinderSync \
        -application-extension \
        -Xlinker -e -Xlinker _NSExtensionMain \
        -framework Cocoa \
        -framework FinderSync \
        -framework Foundation \
        "${APPEX_SOURCES[@]}" \
        -o "$out"
}

echo "==> 清理旧构建产物..."
rm -rf "$BUILD_DIR"
mkdir -p "$APP_MACOS" "$APPEX_MACOS" "$APP_CONTENTS/Resources"

echo "==> 编译宿主应用 MacSVN (target: ${ARCH}-apple-macos${MIN_MACOS})..."
compile_host "$ARCH" "$APP_MACOS/MacSVN"
echo "==> 编译访达扩展 MacSVNFinderSync.appex..."
compile_appex "$ARCH" "$APPEX_MACOS/MacSVNFinderSync"

cp "$ROOT_DIR/Resources/HostApp-Info.plist" "$APP_CONTENTS/Info.plist"
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_CONTENTS/Resources/AppIcon.icns"
fi
cp "$ROOT_DIR/Sources/FinderSync/Info.plist" "$APPEX_CONTENTS/Info.plist"

echo "==> 打包独立隔离版 SVN 二进制及依赖库到 App 内部 (Resources/svn)..."
python3 - "$APP_CONTENTS/Resources/svn" << 'PYEOF'
import os, shutil, subprocess, sys
from collections import deque

dest_root = sys.argv[1]
bin_dir = os.path.join(dest_root, "bin")
lib_dir = os.path.join(dest_root, "lib")
os.makedirs(bin_dir, exist_ok=True)
os.makedirs(lib_dir, exist_ok=True)

svn_src = None
for cand in ["/opt/homebrew/bin/svn", "/usr/local/bin/svn"]:
    if os.path.exists(cand):
        svn_src = cand
        break
if not svn_src:
    svn_src = shutil.which("svn")
if not svn_src or not os.path.exists(svn_src):
    print("❌ 未找到本机 svn 可执行文件，无法内置打包", file=sys.stderr)
    sys.exit(1)

svn_real = os.path.realpath(svn_src)
svn_dst = os.path.join(bin_dir, "svn")
shutil.copy2(svn_real, svn_dst)
os.chmod(svn_dst, 0o755)

def get_non_system_deps(macho_path):
    out = subprocess.check_output(["otool", "-L", macho_path], text=True)
    deps = []
    for line in out.splitlines()[1:]:
        dep = line.strip().split(" (")[0]
        if not dep:
            continue
        if dep.startswith("/usr/lib/") or dep.startswith("/System/Library/"):
            continue
        deps.append(dep)
    return deps

def resolve_dep_on_disk(dep, referrer_real):
    if os.path.exists(dep):
        return dep
    if dep.startswith("@loader_path"):
        cand = dep.replace("@loader_path", os.path.dirname(referrer_real), 1)
        if os.path.exists(cand):
            return cand
    if dep.startswith("@rpath"):
        base = os.path.basename(dep)
        for search_dir in [os.path.dirname(referrer_real), "/opt/homebrew/lib", "/usr/local/lib"]:
            cand = os.path.join(search_dir, base)
            if os.path.exists(cand):
                return cand
    return None

# Map referenced basename -> (resolved_disk_path, dest_lib_path)
copied_libs = {}
# Track queue of (original_real_path, bundled_path, is_main_bin)
queue = deque([(svn_real, svn_dst, True)])

while queue:
    orig_real, bundled_path, is_main = queue.popleft()
    deps = get_non_system_deps(bundled_path)
    for dep in deps:
        if dep.startswith("@loader_path/"):
            continue
        ref_name = os.path.basename(dep)
        if not is_main and ref_name == os.path.basename(bundled_path):
            continue
        disk_path = resolve_dep_on_disk(dep, orig_real)
        if not disk_path:
            print(f"⚠️ 无法定位依赖库: {dep} (来自 {orig_real})", file=sys.stderr)
            sys.exit(1)
        real_dep = os.path.realpath(disk_path)
        if ref_name not in copied_libs:
            dst_lib = os.path.join(lib_dir, ref_name)
            shutil.copy2(real_dep, dst_lib)
            os.chmod(dst_lib, 0o755)
            copied_libs[ref_name] = (real_dep, dst_lib)
            queue.append((real_dep, dst_lib, False))

# Rewrite install names using @loader_path so bundled svn NEVER depends on Homebrew or DYLD_LIBRARY_PATH
def rewrite_macho(path, is_main):
    if not is_main:
        name = os.path.basename(path)
        subprocess.check_call(["install_name_tool", "-id", f"@loader_path/{name}", path])
    for dep in get_non_system_deps(path):
        if dep.startswith("@loader_path/"):
            continue
        ref_name = os.path.basename(dep)
        if not is_main and ref_name == os.path.basename(path):
            continue
        target = f"@loader_path/../lib/{ref_name}" if is_main else f"@loader_path/{ref_name}"
        subprocess.check_call(["install_name_tool", "-change", dep, target, path])

rewrite_macho(svn_dst, is_main=True)
for _, (_, dst_lib) in copied_libs.items():
    rewrite_macho(dst_lib, is_main=False)

# Verify ZERO external Homebrew/local references remain
all_bundled = [svn_dst] + [v[1] for v in copied_libs.values()]
for p in all_bundled:
    for dep in get_non_system_deps(p):
        if not dep.startswith("@loader_path/"):
            print(f"❌ 依赖重写不完整: {p} 仍引用 {dep}", file=sys.stderr)
            sys.exit(1)

print(f"    - 已内置独立 svn + {len(copied_libs)} 个动态库到 Contents/Resources/svn (零外部路径依赖)")
PYEOF

echo "==> 代码签名 (ad-hoc, 扩展已启用 App Sandbox)..."
for dylib in "$APP_CONTENTS/Resources/svn/lib/"*.dylib; do
    codesign --force --sign - "$dylib"
done
codesign --force --sign - "$APP_CONTENTS/Resources/svn/bin/svn"

codesign --force --sign - \
    --entitlements "$ROOT_DIR/Resources/FinderSync.entitlements" \
    "$APPEX_BUNDLE"

codesign --force --sign - \
    --entitlements "$ROOT_DIR/Resources/HostApp.entitlements" \
    "$APP_BUNDLE"

echo "==> 验证签名..."
codesign --verify --deep --strict "$APP_BUNDLE"

echo "✅ 构建成功: $APP_BUNDLE"

if [[ "$DO_DMG" == "true" ]]; then
    DMG_VERSION="1.0.0"
    DMG_STAGE="$BUILD_DIR/dmg-stage"
    DMG_PATH="$BUILD_DIR/${APP_NAME}-${DMG_VERSION}.dmg"
    echo "==> 打包 DMG 安装镜像 (${ARCH}): $DMG_PATH ..."
    rm -rf "$DMG_STAGE" "$DMG_PATH"
    mkdir -p "$DMG_STAGE"
    cp -R "$APP_BUNDLE" "$DMG_STAGE/"
    ln -s /Applications "$DMG_STAGE/Applications"
    cat > "$DMG_STAGE/安装与权限说明.txt" << 'READMEEOF'
================================================
  Mac快捷助手（MacSVN + 右键助手）安装与权限说明
  支持 Apple Silicon (M 系列芯片) Mac，macOS 13+
================================================

【第 1 步：安装应用】
将「Mac快捷助手.app」拖拽到旁边的「Applications」文件夹中。

【第 2 步：首次打开若提示“无法验证开发者”或“已损坏”】
由于本应用为团队内部自签名版本，通过微信/钉钉/飞书/浏览器下载后
macOS 会自动添加隔离属性导致拦截。
请打开「终端 (Terminal)」，复制并执行以下一行命令解除隔离：

    xattr -cr /Applications/Mac快捷助手.app

然后双击「应用程序」中的「Mac快捷助手」即可正常启动。

【第 3 步：开启访达右键扩展与磁盘权限】
首次启动后，应用会自动弹出「权限与访达扩展安装引导」窗口，
您也可以随时点击屏幕顶部菜单栏图标 →「权限与安装引导…」重新打开：

  1. 访达扩展（必须，否则无右键菜单和状态角标）：
     点击引导窗口中的「一键启用并重启访达」，或前往：
     系统设置 → 通用 → 登录项与扩展 → 访达扩展 → 打开「Mac快捷助手」

  2. 文件和文件夹 / 完全磁盘访问权限（推荐）：
     访问桌面、文稿、下载目录时若弹出系统授权框请点「允许」；
     也可在「系统设置 → 隐私与安全性 → 完全磁盘访问权限」中
     添加并开启「Mac快捷助手」。

  3. 内置 SVN 客户端（开箱即用）：
     本应用已在软件内部自带独立 SVN 客户端与依赖库，
     同事无需安装 Homebrew 或 svn，也不会与系统环境变量冲突。

  4. 若 SVN 绿色/红色状态角标未显示：
     在引导窗口点击「一键停用冲突扩展」，避免其他右键/云盘插件抢占角标通道。
READMEEOF
    hdiutil create -volname "${APP_NAME}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null
    rm -rf "$DMG_STAGE"
    echo "✅ DMG 打包完成: $DMG_PATH"
fi

if [[ "$DO_INSTALL" == "true" ]]; then
    echo "==> 安装到 /Applications/${APP_NAME}.app ..."
    pkill -x MacSVN 2>/dev/null || true
    pkill -x MacSVNFinderSync 2>/dev/null || true
    if [[ -d "/Applications/MacSVN.app" ]]; then
        pluginkit -r "/Applications/MacSVN.app/Contents/PlugIns/MacSVNFinderSync.appex" 2>/dev/null || true
        rm -rf /Applications/MacSVN.app
    fi
    rm -rf "/Applications/${APP_NAME}.app"
    cp -R "$APP_BUNDLE" "/Applications/${APP_NAME}.app"

    echo "==> 停用已知会抢占访达角标通道的冲突扩展（功能已集成至 Mac快捷助手）..."
    CONFLICT_EXTS=(
        "com.shrek.rightmouse.extension"
        "com.kingsoft.wpsoffice.mac.WPSFinderMenu"
        "com.vivo.pcsuite.pcsuite-ex"
        "com.aone.keka.KekaFinderIntegration"
    )
    for bid in "${CONFLICT_EXTS[@]}"; do
        pluginkit -e ignore -i "$bid" 2>/dev/null || true
    done
    while IFS= read -r bid; do
        if [[ -n "$bid" && "$bid" != "com.macsvn.app.FinderSync" ]]; then
            pluginkit -e ignore -i "$bid" 2>/dev/null || true
        fi
    done < <(pluginkit -m -p com.apple.FinderSync 2>/dev/null | grep -iE "snail|svn" | awk '{print $NF}' | tr -d '()')

    echo "==> 开启全盘监控（全局右键效率工具 + 自动识别 SVN 角标）..."
    python3 - << 'PYEOF'
import json, os, unicodedata

cfg_dir = os.path.expanduser("~/Library/Application Support/MacSVN")
os.makedirs(cfg_dir, exist_ok=True)
cfg_path = os.path.join(cfg_dir, "config.json")
obs_path = "/tmp/macsvn-observed-roots.txt"
scope_path = "/tmp/macsvn-badge-scope.json"

cfg = {}
if os.path.exists(cfg_path):
    try:
        with open(cfg_path, "r", encoding="utf-8") as f:
            cfg = json.load(f)
    except Exception:
        cfg = {}

wcs = set()
for p in cfg.get("workingCopies", []):
    np = unicodedata.normalize("NFC", os.path.normpath(p))
    if os.path.isdir(os.path.join(np, ".svn")):
        wcs.add(np)

if os.path.exists(obs_path):
    with open(obs_path, "r", encoding="utf-8") as f:
        for line in f:
            p = unicodedata.normalize("NFC", os.path.normpath(line.strip()))
            if p and os.path.isdir(os.path.join(p, ".svn")):
                wcs.add(p)

sorted_wcs = sorted(wcs)
cfg["workingCopies"] = sorted_wcs
cfg["enableBadges"] = True
cfg["monitorAllLocalFolders"] = True

with open(cfg_path, "w", encoding="utf-8") as f:
    json.dump(cfg, f, ensure_ascii=False, indent=2, sort_keys=True)

with open(scope_path, "w", encoding="utf-8") as f:
    json.dump({
        "workingCopies": sorted_wcs,
        "enableBadges": True,
        "monitorAllLocalFolders": True,
        "favoriteFolders": cfg.get("favoriteFolders", [])
    }, f, ensure_ascii=False, indent=2)

print(f"    - 已开启全盘监控（已记录 {len(sorted_wcs)} 个 SVN 工作副本）")
PYEOF

    echo "==> 注册应用与访达扩展..."
    LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    if [[ -x "$LSREGISTER" ]]; then
        "$LSREGISTER" -f "/Applications/${APP_NAME}.app" || true
    fi
    pluginkit -r "$APPEX_BUNDLE" 2>/dev/null || true
    pluginkit -a "/Applications/${APP_NAME}.app/Contents/PlugIns/MacSVNFinderSync.appex" || true
    pluginkit -e use -i com.macsvn.app.FinderSync || true

    echo "==> 启动 ${APP_NAME} 并重启访达..."
    open "/Applications/${APP_NAME}.app"
    killall Finder 2>/dev/null || true
    echo "✅ 安装完成：/Applications/${APP_NAME}.app 已启动，访达已重启"
fi
