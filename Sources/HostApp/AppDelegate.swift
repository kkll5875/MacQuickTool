import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var statusMenu: NSMenu!
    private var refreshTimer: Timer?
    private var cachedSVNAvailability: (available: Bool, version: String, path: String)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let avail = SVNService.shared.checkAvailability()
        cachedSVNAvailability = avail
        MacSVNLogger.shared.log("HostApp launched, bundle=\(Bundle.main.bundlePath), svn=\(avail.path) (v\(avail.version), ok=\(avail.available))", source: "HostApp")
        setupMainMenu()
        setupStatusBar()
        setupDistributedObservers()
        SVNService.shared.refreshBadgeCache()

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { _ in
            SVNService.shared.refreshBadgeCache()
        }

        // Automatically open the permission & extension setup guide on fresh Macs if FinderSync isn't enabled yet
        if !UserDefaults.standard.bool(forKey: PermissionGuideWindowController.hideOnLaunchKey) {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4) {
                let extOK = PermissionGuideWindowController.isFinderSyncEnabled()
                if !extOK {
                    DispatchQueue.main.async {
                        WindowManager.shared.showPermissionGuide()
                    }
                }
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            WindowManager.shared.showPermissionGuide()
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MacSVNLogger.shared.log("application(_:open:) received \(urls.count) URL(s): \(urls.map { $0.absoluteString })", source: "HostApp")
        for url in urls {
            if let parsed = MacSVNIPC.parseActionURL(url) {
                WindowManager.shared.handleAction(
                    parsed.action,
                    paths: parsed.paths,
                    targetDir: parsed.targetDir
                )
            } else {
                MacSVNLogger.shared.log("failed to parse URL: \(url.absoluteString)", source: "HostApp", level: .warn)
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    /// Programmatic AppKit apps without a Storyboard/NIB must install a standard Edit/Window
    /// mainMenu so Command+C/V/X/A/Z/W work in every NSTextField, NSSecureTextField, and NSTextView.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu(title: "Mac快捷助手")
        appMenu.addItem(withTitle: "退出 Mac快捷助手", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu (enables Cmd+Z / Shift+Cmd+Z / Cmd+X / Cmd+C / Cmd+V / Cmd+A globally)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "删除", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Window menu (enables Cmd+W close and Cmd+M minimize)
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            if let img = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Mac快捷助手") {
                img.isTemplate = true
                button.image = img
            } else {
                button.title = "助手"
            }
            button.toolTip = "Mac快捷助手 - SVN 与右键效率工具"
        }

        statusMenu = NSMenu()
        statusMenu.delegate = self
        rebuildMenu()
        statusItem.menu = statusMenu
    }

    private func rebuildMenu() {
        statusMenu.removeAllItems()

        let titleItem = NSMenuItem(title: "Mac快捷助手", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        statusMenu.addItem(titleItem)

        let availability = cachedSVNAvailability ?? SVNService.shared.checkAvailability()
        cachedSVNAvailability = availability
        let statusTitle = availability.available
            ? "SVN 版本: \(availability.version)"
            : "⚠️ 未检测到 svn 命令"
        let infoItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        infoItem.isEnabled = false
        statusMenu.addItem(infoItem)

        statusMenu.addItem(NSMenuItem.separator())

        let checkoutItem = NSMenuItem(title: "检出 (Checkout)…", action: #selector(menuCheckout), keyEquivalent: "c")
        checkoutItem.keyEquivalentModifierMask = [.command, .shift]
        checkoutItem.target = self
        statusMenu.addItem(checkoutItem)

        let repoBrowserItem = NSMenuItem(title: "版本库浏览器 (Repo-Browser)…", action: #selector(menuRepoBrowser), keyEquivalent: "b")
        repoBrowserItem.keyEquivalentModifierMask = [.command, .shift]
        repoBrowserItem.target = self
        statusMenu.addItem(repoBrowserItem)

        let accountsCount = AccountStore.shared.listAccounts().count
        let accountsTitle = accountsCount > 0 ? "统一账号管理 (\(accountsCount))…" : "统一账号管理…"
        let accountsItem = NSMenuItem(title: accountsTitle, action: #selector(menuAccounts), keyEquivalent: "a")
        accountsItem.keyEquivalentModifierMask = [.command, .shift]
        accountsItem.target = self
        statusMenu.addItem(accountsItem)

        let sslDiagItem = NSMenuItem(title: "SSL 与连接诊断…", action: #selector(menuSSLDiagnostics), keyEquivalent: "")
        sslDiagItem.target = self
        statusMenu.addItem(sslDiagItem)

        let config = ConfigStore.shared.load()
        if !config.workingCopies.isEmpty {
            let wcMenu = NSMenu()
            for wc in config.workingCopies {
                let name = URL(fileURLWithPath: wc).lastPathComponent
                let sub = NSMenuItem(title: name, action: nil, keyEquivalent: "")
                let subMenu = NSMenu()

                let openItem = NSMenuItem(title: "在访达中显示", action: #selector(menuRevealInFinder(_:)), keyEquivalent: "")
                openItem.representedObject = wc
                openItem.target = self
                subMenu.addItem(openItem)

                let updateItem = NSMenuItem(title: "更新 (Update)…", action: #selector(menuUpdateWC(_:)), keyEquivalent: "")
                updateItem.representedObject = wc
                updateItem.target = self
                subMenu.addItem(updateItem)

                let commitItem = NSMenuItem(title: "提交 (Commit)…", action: #selector(menuCommitWC(_:)), keyEquivalent: "")
                commitItem.representedObject = wc
                commitItem.target = self
                subMenu.addItem(commitItem)

                let statusItem = NSMenuItem(title: "查看状态 (Status)", action: #selector(menuStatusWC(_:)), keyEquivalent: "")
                statusItem.representedObject = wc
                statusItem.target = self
                subMenu.addItem(statusItem)

                let logItem = NSMenuItem(title: "显示日志 (Log)", action: #selector(menuLogWC(_:)), keyEquivalent: "")
                logItem.representedObject = wc
                logItem.target = self
                subMenu.addItem(logItem)

                sub.submenu = subMenu
                wcMenu.addItem(sub)
            }
            let wcRootItem = NSMenuItem(title: "工作副本 (\(config.workingCopies.count))", action: nil, keyEquivalent: "")
            wcRootItem.submenu = wcMenu
            statusMenu.addItem(wcRootItem)
        }

        let refreshItem = NSMenuItem(title: "刷新状态角标", action: #selector(menuRefreshBadges), keyEquivalent: "r")
        refreshItem.target = self
        statusMenu.addItem(refreshItem)

        statusMenu.addItem(NSMenuItem.separator())

        let guideItem = NSMenuItem(title: "权限与安装引导…", action: #selector(menuPermissionGuide), keyEquivalent: "")
        guideItem.target = self
        statusMenu.addItem(guideItem)

        let extItem = NSMenuItem(title: "启用/管理访达扩展…", action: #selector(menuOpenExtensions), keyEquivalent: "")
        extItem.target = self
        statusMenu.addItem(extItem)

        let logFileItem = NSMenuItem(title: "查看运行日志…", action: #selector(menuOpenLogFile), keyEquivalent: "l")
        logFileItem.target = self
        statusMenu.addItem(logFileItem)

        let prefsItem = NSMenuItem(title: "偏好设置…", action: #selector(menuPreferences), keyEquivalent: ",")
        prefsItem.target = self
        statusMenu.addItem(prefsItem)

        statusMenu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "退出 Mac快捷助手", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        statusMenu.addItem(quitItem)
    }

    private func setupDistributedObservers() {
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(
            self,
            selector: #selector(handleRequestStatusRefresh),
            name: MacSVNIPC.requestStatusRefreshNotification,
            object: nil
        )
        dnc.addObserver(
            self,
            selector: #selector(handlePerformAction(_:)),
            name: MacSVNIPC.performActionNotification,
            object: nil
        )
    }

    @objc private func handleRequestStatusRefresh() {
        SVNService.shared.refreshBadgeCache()
    }

    @objc private func handlePerformAction(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let op = userInfo["op"] as? String,
              let action = SVNAction(rawValue: op) else {
            return
        }
        let paths = userInfo["paths"] as? [String] ?? []
        let targetDir = userInfo["dir"] as? String
        DispatchQueue.main.async {
            WindowManager.shared.handleAction(action, paths: paths, targetDir: targetDir)
        }
    }

    // MARK: - Menu Actions

    @objc private func menuCheckout() {
        let dir = ConfigStore.shared.load().lastCheckoutParentDir
        WindowManager.shared.showCheckout(defaultParentDir: dir)
    }

    @objc private func menuRepoBrowser() {
        let url = ConfigStore.shared.load().lastCheckoutURL
        let controller = RepoBrowserWindowController(initialURL: url)
        WindowManager.shared.present(controller)
    }

    @objc private func menuAccounts() {
        WindowManager.shared.showAccounts()
    }

    @objc private func menuSSLDiagnostics() {
        let url = ConfigStore.shared.load().lastCheckoutURL
        let controller = SSLDiagnosticsWindowController(initialURL: url.isEmpty ? nil : url)
        WindowManager.shared.present(controller)
    }

    @objc private func menuRevealInFinder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    @objc private func menuUpdateWC(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        WindowManager.shared.handleAction(.update, paths: [path], targetDir: path)
    }

    @objc private func menuCommitWC(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        WindowManager.shared.handleAction(.commit, paths: [path], targetDir: path)
    }

    @objc private func menuStatusWC(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        WindowManager.shared.handleAction(.status, paths: [path], targetDir: path)
    }

    @objc private func menuLogWC(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        WindowManager.shared.handleAction(.log, paths: [path], targetDir: path)
    }

    @objc private func menuRefreshBadges() {
        SVNService.shared.refreshBadgeCache()
    }

    @objc private func menuPermissionGuide() {
        WindowManager.shared.showPermissionGuide()
    }

    @objc private func menuOpenExtensions() {
        let appexPath = Bundle.main.bundleURL
            .appendingPathComponent("Contents/PlugIns/MacSVNFinderSync.appex").path
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        task.arguments = ["-a", appexPath]
        try? task.run()
        task.waitUntilExit()

        let enableTask = Process()
        enableTask.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        enableTask.arguments = ["-e", "use", "-i", MacSVNIPC.extensionBundleID]
        try? enableTask.run()
        enableTask.waitUntilExit()

        let urls = [
            "x-apple.systempreferences:com.apple.ExtensionsPreferences",
            "x-apple.systempreferences:com.apple.LoginItems-Settings.extension"
        ]
        for str in urls {
            if let url = URL(string: str), NSWorkspace.shared.open(url) {
                break
            }
        }
    }

    @objc private func menuOpenLogFile() {
        let url = URL(fileURLWithPath: MacSVNLogger.logFilePath)
        if !FileManager.default.fileExists(atPath: url.path) {
            MacSVNLogger.shared.log("Log file opened by user", source: "HostApp")
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func menuPreferences() {
        WindowManager.shared.showPreferences()
    }

    @objc private func menuQuit() {
        NSApplication.shared.terminate(nil)
    }
}

extension AppDelegate: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        rebuildMenu()
    }
}
