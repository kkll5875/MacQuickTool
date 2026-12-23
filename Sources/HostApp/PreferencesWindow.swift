import AppKit
import ServiceManagement

final class PreferencesWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private var workingCopies: [String] = []
    private var favoriteFolders: [String] = []
    private let wcTableView = NSTableView()
    private let favTableView = NSTableView()
    private let svnPathField = NSTextField()
    private let svnVersionLabel = NSTextField(labelWithString: "")
    private let accountSummaryLabel = NSTextField(labelWithString: "")
    private let terminalPopup = NSPopUpButton()
    private let launchAtLoginCheckbox = NSButton(checkboxWithTitle: "开机自动启动 Mac快捷助手（确保访达角标与右键菜单持续生效）", target: nil, action: nil)
    private let trustCertCheckbox = NSButton(checkboxWithTitle: "默认信任自签名 / 内网 HTTPS 证书", target: nil, action: nil)
    private let badgesCheckbox = NSButton(checkboxWithTitle: "在访达中显示 SVN 状态角标 (Icon Overlay)", target: nil, action: nil)
    private let monitorAllCheckbox = NSButton(checkboxWithTitle: "在访达所有本地目录显示右键菜单（支持任意位置检出与右键助手）", target: nil, action: nil)

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 680),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Mac快捷助手 偏好设置"
        window.minSize = NSSize(width: 580, height: 580)
        super.init(window: window)
        setupUI()
        reload()
        UIHelpers.fitAndCenter(window, width: 660, height: 680)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAccountsChanged),
            name: MacSVNIPC.accountsUpdatedNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])

        // SVN Executable section
        let svnHeader = NSTextField(labelWithString: "SVN 命令行工具:")
        svnHeader.font = .boldSystemFont(ofSize: 12.5)
        root.addArrangedSubview(svnHeader)

        let svnRow = NSStackView()
        svnRow.orientation = .horizontal
        svnRow.spacing = 8
        svnPathField.placeholderString = "/opt/homebrew/bin/svn"
        let browseBtn = NSButton(title: "选择…", target: self, action: #selector(browseSVN))
        browseBtn.bezelStyle = .rounded
        let detectBtn = NSButton(title: "自动检测", target: self, action: #selector(autoDetectSVN))
        detectBtn.bezelStyle = .rounded
        svnRow.addArrangedSubview(svnPathField)
        svnRow.addArrangedSubview(browseBtn)
        svnRow.addArrangedSubview(detectBtn)
        root.addArrangedSubview(svnRow)
        svnRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        svnVersionLabel.textColor = .secondaryLabelColor
        root.addArrangedSubview(svnVersionLabel)

        // Unified Account section
        let accHeader = NSTextField(labelWithString: "统一账号管理 (本地 AES-GCM 加密存储，无钥匙串弹窗):")
        accHeader.font = .boldSystemFont(ofSize: 12.5)
        root.addArrangedSubview(accHeader)

        let accRow = NSStackView()
        accRow.orientation = .horizontal
        accRow.spacing = 10
        accountSummaryLabel.textColor = .secondaryLabelColor
        let accSpacer = NSView()
        accSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let manageAccountsBtn = NSButton(title: "打开统一账号管理…", target: self, action: #selector(openAccounts))
        manageAccountsBtn.bezelStyle = .rounded
        accRow.addArrangedSubview(accountSummaryLabel)
        accRow.addArrangedSubview(accSpacer)
        accRow.addArrangedSubview(manageAccountsBtn)
        root.addArrangedSubview(accRow)
        accRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Terminal preference row
        let termRow = NSStackView()
        termRow.orientation = .horizontal
        termRow.spacing = 8
        let termLabel = NSTextField(labelWithString: "右键「在此打开终端」默认应用:")
        terminalPopup.addItems(withTitles: [
            "自动（优先 iTerm2，否则 Warp / Tabby / 系统终端）",
            "系统终端 (Terminal.app)",
            "Tabby",
            "iTerm2",
            "Warp"
        ])
        terminalPopup.target = self
        terminalPopup.action = #selector(saveOptions)
        termRow.addArrangedSubview(termLabel)
        termRow.addArrangedSubview(terminalPopup)
        root.addArrangedSubview(termRow)
        termRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Checkboxes
        launchAtLoginCheckbox.target = self
        launchAtLoginCheckbox.action = #selector(toggleLaunchAtLogin)
        root.addArrangedSubview(launchAtLoginCheckbox)

        trustCertCheckbox.target = self
        trustCertCheckbox.action = #selector(saveOptions)
        root.addArrangedSubview(trustCertCheckbox)

        badgesCheckbox.target = self
        badgesCheckbox.action = #selector(saveOptions)
        root.addArrangedSubview(badgesCheckbox)

        monitorAllCheckbox.target = self
        monitorAllCheckbox.action = #selector(saveOptions)
        root.addArrangedSubview(monitorAllCheckbox)

        // Favorite folders section
        let favHeader = NSTextField(labelWithString: "右键助手 · 常用目录收藏（一键跳转 / 复制或移动归档）:")
        favHeader.font = .boldSystemFont(ofSize: 12.5)
        root.addArrangedSubview(favHeader)

        let favScroll = NSScrollView()
        favScroll.hasVerticalScroller = true
        favScroll.borderType = .bezelBorder
        let favCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("favPath"))
        favCol.title = "常用目录路径"
        favCol.width = 600
        favTableView.addTableColumn(favCol)
        favTableView.dataSource = self
        favTableView.delegate = self
        favTableView.rowHeight = 22
        favTableView.usesAlternatingRowBackgroundColors = true
        favScroll.documentView = favTableView
        root.addArrangedSubview(favScroll)
        favScroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        favScroll.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let favBtnRow = NSStackView()
        favBtnRow.orientation = .horizontal
        favBtnRow.spacing = 8
        let addFavBtn = NSButton(title: "添加常用目录…", target: self, action: #selector(addFavorite))
        let revealFavBtn = NSButton(title: "访达打开", target: self, action: #selector(revealFavorite))
        let removeFavBtn = NSButton(title: "移除选中", target: self, action: #selector(removeFavorite))
        for b in [addFavBtn, revealFavBtn, removeFavBtn] { b.bezelStyle = .rounded; b.controlSize = .small }
        favBtnRow.addArrangedSubview(addFavBtn)
        favBtnRow.addArrangedSubview(revealFavBtn)
        favBtnRow.addArrangedSubview(removeFavBtn)
        root.addArrangedSubview(favBtnRow)

        // Working copies table
        let wcHeader = NSTextField(labelWithString: "已监控的 SVN 工作副本（自动发现并刷新访达状态角标）:")
        wcHeader.font = .boldSystemFont(ofSize: 12.5)
        root.addArrangedSubview(wcHeader)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        col.title = "本地路径"
        col.width = 600
        wcTableView.addTableColumn(col)
        wcTableView.dataSource = self
        wcTableView.delegate = self
        wcTableView.rowHeight = 22
        wcTableView.usesAlternatingRowBackgroundColors = true
        scroll.documentView = wcTableView
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 110).isActive = true

        // Table action buttons
        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        let addBtn = NSButton(title: "添加工作副本…", target: self, action: #selector(addWC))
        let revealBtn = NSButton(title: "在访达中显示", target: self, action: #selector(revealWC))
        let removeBtn = NSButton(title: "移除选中", target: self, action: #selector(removeWC))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let extBtn = NSButton(title: "打开访达扩展设置…", target: self, action: #selector(openExtensions))
        for b in [addBtn, revealBtn, removeBtn, extBtn] { b.bezelStyle = .rounded }

        btnRow.addArrangedSubview(addBtn)
        btnRow.addArrangedSubview(revealBtn)
        btnRow.addArrangedSubview(removeBtn)
        btnRow.addArrangedSubview(spacer)
        btnRow.addArrangedSubview(extBtn)
        root.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    @objc private func handleAccountsChanged() {
        updateAccountSummary()
    }

    func reload() {
        let config = ConfigStore.shared.load()
        workingCopies = config.workingCopies
        favoriteFolders = config.favoriteFolders
        svnPathField.stringValue = config.svnExecutablePath
        trustCertCheckbox.state = config.trustServerCertByDefault ? .on : .off
        badgesCheckbox.state = config.enableBadges ? .on : .off
        monitorAllCheckbox.state = config.monitorAllLocalFolders ? .on : .off
        launchAtLoginCheckbox.state = (SMAppService.mainApp.status == .enabled) ? .on : .off

        switch config.preferredTerminal {
        case "terminal": terminalPopup.selectItem(at: 1)
        case "tabby": terminalPopup.selectItem(at: 2)
        case "iterm": terminalPopup.selectItem(at: 3)
        case "warp": terminalPopup.selectItem(at: 4)
        default: terminalPopup.selectItem(at: 0)
        }

        wcTableView.reloadData()
        favTableView.reloadData()
        updateVersionLabel()
        updateAccountSummary()
    }

    private func updateAccountSummary() {
        let accounts = AccountStore.shared.listAccounts()
        if accounts.isEmpty {
            accountSummaryLabel.stringValue = "尚未配置 SVN 账号（当前将使用系统默认或本地 SVN 缓存凭据）"
        } else {
            let defName = accounts.first(where: { $0.isDefault })?.name ?? accounts[0].name
            accountSummaryLabel.stringValue = "已保存 \(accounts.count) 个 SVN 账号 · 默认账号：\(defName)"
        }
    }

    private func updateVersionLabel() {
        let avail = SVNService.shared.checkAvailability()
        if avail.available {
            svnVersionLabel.stringValue = "✅ 可用 - svn 版本 \(avail.version) (\(avail.path))"
            svnVersionLabel.textColor = .systemGreen
        } else {
            svnVersionLabel.stringValue = "❌ \(avail.version) - 请运行: brew install svn"
            svnVersionLabel.textColor = .systemRed
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let enable = (launchAtLoginCheckbox.state == .on)
        do {
            if enable {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLoginCheckbox.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
            let alert = NSAlert()
            alert.messageText = "设置开机自启动失败"
            alert.informativeText = "请确认已将 Mac快捷助手.app 安装到「应用程序」目录后再开启，或前往「系统设置 → 通用 → 登录项」手动添加。\n(\(error.localizedDescription))"
            alert.alertStyle = .warning
            alert.runModal()
        }
    }

    @objc private func openAccounts() {
        WindowManager.shared.showAccounts()
    }

    @objc private func browseSVN() {
        let panel = NSOpenPanel()
        panel.title = "选择 svn 可执行文件"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            svnPathField.stringValue = url.path
            saveOptions()
        }
    }

    @objc private func autoDetectSVN() {
        svnPathField.stringValue = SVNPathHelper.detectSVNExecutable()
        saveOptions()
    }

    @objc private func saveOptions() {
        var config = ConfigStore.shared.load()
        config.svnExecutablePath = svnPathField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        config.trustServerCertByDefault = (trustCertCheckbox.state == .on)
        config.enableBadges = (badgesCheckbox.state == .on)
        config.monitorAllLocalFolders = (monitorAllCheckbox.state == .on)
        let termModes = ["auto", "terminal", "tabby", "iterm", "warp"]
        let idx = min(max(terminalPopup.indexOfSelectedItem, 0), termModes.count - 1)
        config.preferredTerminal = termModes[idx]
        ConfigStore.shared.save(config)
        updateVersionLabel()
        SVNService.shared.refreshBadgeCache()
    }

    @objc private func addFavorite() {
        let panel = NSOpenPanel()
        panel.title = "选择常用目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url {
            ConfigStore.shared.addFavoriteFolder(url.path)
            reload()
        }
    }

    @objc private func revealFavorite() {
        let row = favTableView.selectedRow
        guard row >= 0 && row < favoriteFolders.count else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: favoriteFolders[row]))
    }

    @objc private func removeFavorite() {
        let row = favTableView.selectedRow
        guard row >= 0 && row < favoriteFolders.count else { return }
        ConfigStore.shared.removeFavoriteFolder(favoriteFolders[row])
        reload()
    }

    @objc private func addWC() {
        let panel = NSOpenPanel()
        panel.title = "选择 SVN 工作副本根目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url {
            ConfigStore.shared.addWorkingCopy(url.path)
            reload()
            SVNService.shared.refreshBadgeCache()
        }
    }

    @objc private func revealWC() {
        let row = wcTableView.selectedRow
        guard row >= 0 && row < workingCopies.count else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: workingCopies[row])])
    }

    @objc private func removeWC() {
        let row = wcTableView.selectedRow
        guard row >= 0 && row < workingCopies.count else { return }
        ConfigStore.shared.removeWorkingCopy(workingCopies[row])
        reload()
        SVNService.shared.refreshBadgeCache()
    }

    @objc private func openExtensions() {
        let appexPath = Bundle.main.bundleURL
            .appendingPathComponent("Contents/PlugIns/MacSVNFinderSync.appex").path
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        p.arguments = ["-a", appexPath]
        try? p.run()
        p.waitUntilExit()

        let e = Process()
        e.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        e.arguments = ["-e", "use", "-i", MacSVNIPC.extensionBundleID]
        try? e.run()
        e.waitUntilExit()

        if let url = URL(string: "x-apple.systempreferences:com.apple.ExtensionsPreferences") {
            NSWorkspace.shared.open(url)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === favTableView { return favoriteFolders.count }
        return workingCopies.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let path = (tableView === favTableView) ? favoriteFolders[row] : workingCopies[row]
        let text = NSTextField(labelWithString: path)
        text.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        text.lineBreakMode = .byTruncatingMiddle
        text.toolTip = path
        return text
    }
}
