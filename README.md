# MacSVN

参考 **SnailSVN.app** 实现的轻量级 macOS 原生访达（Finder）SVN 工具，基于 **Swift + AppKit + FinderSync Extension** 构建，无需安装完整 Xcode，使用 Command Line Tools 即可一键编译。

## 核心功能

- **访达右键菜单 & 工具栏按钮**：
  - 在任意非工作副本目录右键：`MacSVN → 检出 (Checkout)…`
  - 在 SVN 工作副本内右键，提供完整操作：
    - **更新 (Update)**
    - **提交 (Commit)…**（支持勾选文件、自动 `svn add` 未跟踪文件、内嵌差异预览）
    - **状态 (Status)**（表格化查看变更，快捷添加/差异/还原/提交）
    - **查看差异 (Diff)**（着色统一差异视图）
    - **显示日志 (Log)**（历史提交记录与变更文件列表）
    - **添加 (Add)** / **删除 (Delete)** / **还原 (Revert)…**
    - **解决冲突 (Resolve)**（支持 `working` / `mine-full` / `theirs-full` / `base`）
    - **锁定 (Lock)…** / **解锁 (Unlock)**
    - **清理 (Cleanup)** / **导出 (Export)…** / **属性信息 (Info)**
- **状态角标 (Icon Overlay)**：在访达中显示已修改、已添加、已删除、冲突、未纳入版本控制、已锁定、最新等状态角标。
- **顶部菜单栏常驻**：快速检出、查看/操作已监控的工作副本、刷新状态角标、打开扩展与偏好设置。
- **无需终端操作**：所有命令均有原生图形窗口和实时输出日志。

## 目录结构

```text
mac-svn/
├── build.sh                          # 一键编译、签名、安装脚本
├── Resources/
│   ├── HostApp-Info.plist            # 宿主应用 Info.plist（注册 macsvn:// 协议）
│   ├── HostApp.entitlements
│   └── FinderSync.entitlements
└── Sources/
    ├── Shared/
    │   ├── Models.swift              # 动作定义、状态模型、URL IPC 与路径工具
    │   └── ConfigStore.swift         # 配置与角标状态缓存（~/Library/Application Support/MacSVN/）
    ├── HostApp/                      # 菜单栏宿主应用与各操作 GUI 窗口
    └── FinderSync/                   # 访达同步扩展（右键菜单、工具栏按钮、角标）
```

## 依赖环境

- macOS 13.0+
- Xcode Command Line Tools（`swiftc`）
- `svn` 命令行工具（本机已检测到 `/opt/homebrew/bin/svn`；其他机器可通过 `brew install svn` 安装）

## 编译与安装

```bash
chmod +x build.sh
# 仅编译到 build/MacSVN.app
./build.sh

# 编译并安装到 /Applications/MacSVN.app，同时注册访达扩展并启动
./build.sh --install
```

## 启用访达扩展

1. 启动 `MacSVN.app`，点击顶部菜单栏的分支图标 → **启用/管理访达扩展…**；
2. 或手动打开 **系统设置 → 通用 → 登录项与扩展 → 访达扩展**，勾选 **MacSVN 访达扩展**；
3. 如需在访达顶部工具栏使用，可在访达中右键工具栏 → **自定义工具栏…**，将 **MacSVN** 按钮拖入即可。
