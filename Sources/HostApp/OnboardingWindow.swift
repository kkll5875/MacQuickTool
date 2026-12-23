import AppKit
import ServiceManagement

final class PermissionGuideWindowController: NSWindowController {
    static let hideOnLaunchKey = "MacSVN.hidePermissionGuideOnLaunch"

    private let extStatusLabel = NSTextField(labelWithString: "检测中…")
    private let diskStatusLabel = NSTextField(labelWithString: "请按下方说明开启")
    private let svnStatusLabel = NSTextField(labelWithString: "检测中…")
    private let conflictStatusLabel = NSTextField(labelWithString: "检测中…")

    private let enableExtBtn = NSButton(title: "一键启用并重启访达", target: nil, action: nil)
    private let openExtSettingsBtn = NSButton(title: "打开扩展设置…", target: nil, action: nil)
    private let openPrivacyBtn = NSButton(title: "打开隐私与安全性…", target: nil, action: nil)
    private let copyBrewBtn = NSButton(title: "复制安装命令", target: nil, action: nil)
    private let disableConflictsBtn = NSButton(title: "一键停用冲突扩展", target: nil, action: nil)
    private let launchAtLoginCheckbox = NSButton(checkboxWithTitle: "登录 macOS 时自动启动 Mac快捷助手", target: nil, action: nil)
    private let hideOnLaunchCheckbox = NSButton(checkboxWithTitle: "下次启动不再自动弹出（可随时从顶部菜单栏打开）", target: nil, action: nil)

    private var detectedConflicts: [String] = []

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 550),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Mac快捷助手 — 权限与访达扩展安装引导"
        window.minSize = NSSize(width: 600, height: 500)
        super.init(window: window)
        setupUI()
        UIHelpers.fitAndCenter(window, width: 660, height: 550)
        refreshStatus()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Live Checks (Static Helpers)

    static func isFinderSyncEnabled() -> Bool {
        let out = runCmd("/usr/bin/pluginkit", args: ["-m", "-i", MacSVNIPC.extensionBundleID])
        for line in out.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.contains(MacSVNIPC.extensionBundleID) && trimmed.hasPrefix("+") {
                return true
            }
        }
        return false
    }

    static func findEnabledConflictingExtensions() -> [String] {
        let known = [
            "com.shrek.rightmouse.extension",
            "com.kingsoft.wpsoffice.mac.WPSFinderMenu",
            "com.vivo.pcsuite.pcsuite-ex",
            "com.aone.keka.KekaFinderIntegration"
        ]
        let out = runCmd("/usr/bin/pluginkit", args: ["-m", "-p", "com.apple.FinderSync"])
        var found: [String] = []
        for line in out.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("+") else { continue }
            guard !trimmed.contains(MacSVNIPC.extensionBundleID) else { continue }
            let lower = trimmed.lowercased()
            for bid in known where lower.contains(bid.lowercased()) {
                found.append(bid)
            }
            if lower.contains("snail") || (lower.contains("svn") && !lower.contains("com.macsvn")) {
                if let token = trimmed.components(separatedBy: .whitespaces).first(where: { $0.contains(".") }) {
                    let clean = token.trimmingCharacters(in: CharacterSet(charactersIn: "()"))
                    if !found.contains(clean) { found.append(clean) }
                }
            }
        }
        return found
    }

    private static func runCmd(_ path: String, args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(data: data, encoding: .utf8) ?? ""
        } catch {
            return ""
        }
    }

    // MARK: - UI

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16)
        ])

        let title = NSTextField(labelWithString: "欢迎使用 Mac快捷助手（MacSVN + 右键助手）")
        title.font = .boldSystemFont(ofSize: 16)
        root.addArrangedSubview(title)

        let subtitle = NSTextField(wrappingLabelWithString: "首次在当前 Mac 上安装使用时，请确认以下权限已开启，即可在访达任意目录右键使用 MacSVN 与右键助手并显示状态角标。")
        subtitle.font = .systemFont(ofSize: 12.5)
        subtitle.textColor = .secondaryLabelColor
        root.addArrangedSubview(subtitle)
        subtitle.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Card 1: FinderSync Extension
        enableExtBtn.bezelStyle = .rounded
        enableExtBtn.target = self
        enableExtBtn.action = #selector(autoEnableExtension)
        openExtSettingsBtn.bezelStyle = .rounded
        openExtSettingsBtn.target = self
        openExtSettingsBtn.action = #selector(openExtensionSettings)
        let card1 = makeCard(
            title: "1. 启用「访达扩展」（右键菜单与角标必需）",
            statusLabel: extStatusLabel,
            detail: "路径：系统设置 → 通用 → 登录项与扩展 → 访达扩展 → 打开「Mac快捷助手」。若已勾选但右键未出现，请点击左侧一键重启访达。",
            buttons: [enableExtBtn, openExtSettingsBtn]
        )
        root.addArrangedSubview(card1)
        card1.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Card 2: Files & Full Disk Access
        openPrivacyBtn.bezelStyle = .rounded
        openPrivacyBtn.target = self
        openPrivacyBtn.action = #selector(openPrivacySettings)
        let card2 = makeCard(
            title: "2. 开启「文件和文件夹 / 完全磁盘访问权限」（推荐）",
            statusLabel: diskStatusLabel,
            detail: "访问桌面、文稿、下载目录时若弹出系统授权提示请点「允许」；如遇无权读取目录，可在「隐私与安全性 → 完全磁盘访问权限」中添加并勾选 Mac快捷助手。",
            buttons: [openPrivacyBtn]
        )
        root.addArrangedSubview(card2)
        card2.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Card 3: SVN CLI
        copyBrewBtn.bezelStyle = .rounded
        copyBrewBtn.target = self
        copyBrewBtn.action = #selector(copyBrewCommand)
        let card3 = makeCard(
            title: "3. SVN 核心引擎状态（已内置，不冲突系统环境）",
            statusLabel: svnStatusLabel,
            detail: "应用已内置独立 SVN 客户端与依赖库于软件目录内，开箱即用，无需额外安装 Homebrew 或配置环境变量。",
            buttons: [copyBrewBtn]
        )
        root.addArrangedSubview(card3)
        card3.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Card 4: Conflicting FinderSync Extensions
        disableConflictsBtn.bezelStyle = .rounded
        disableConflictsBtn.target = self
        disableConflictsBtn.action = #selector(disableConflicts)
        let card4 = makeCard(
            title: "4. 冲突访达扩展检测（保障 SVN 绿色/红色状态角标）",
            statusLabel: conflictStatusLabel,
            detail: "macOS 同目录仅允许一个访达扩展显示角标，如启用了其他右键/云盘扩展可能会覆盖 SVN 状态角标。",
            buttons: [disableConflictsBtn]
        )
        root.addArrangedSubview(card4)
        card4.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Bottom options
        launchAtLoginCheckbox.target = self
        launchAtLoginCheckbox.action = #selector(toggleLaunchAtLogin)
        launchAtLoginCheckbox.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        root.addArrangedSubview(launchAtLoginCheckbox)

        hideOnLaunchCheckbox.target = self
        hideOnLaunchCheckbox.action = #selector(toggleHideOnLaunch)
        hideOnLaunchCheckbox.state = UserDefaults.standard.bool(forKey: Self.hideOnLaunchKey) ? .on : .off
        root.addArrangedSubview(hideOnLaunchCheckbox)

        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 10
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let refreshBtn = NSButton(title: "重新检测", target: self, action: #selector(refreshStatus))
        refreshBtn.bezelStyle = .rounded
        let doneBtn = NSButton(title: "完成", target: self, action: #selector(closeGuide))
        doneBtn.bezelStyle = .rounded
        doneBtn.keyEquivalent = "\r"
        footer.addArrangedSubview(spacer)
        footer.addArrangedSubview(refreshBtn)
        footer.addArrangedSubview(doneBtn)
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func makeCard(title: String, statusLabel: NSTextField, detail: String, buttons: [NSButton]) -> NSBox {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.fillColor = .controlBackgroundColor
        box.contentViewMargins = NSSize(width: 12, height: 10)

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false

        let topRow = NSStackView()
        topRow.orientation = .horizontal
        topRow.spacing = 8
        let titleField = NSTextField(labelWithString: title)
        titleField.font = .boldSystemFont(ofSize: 13)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        topRow.addArrangedSubview(titleField)
        topRow.addArrangedSubview(spacer)
        topRow.addArrangedSubview(statusLabel)

        let detailField = NSTextField(wrappingLabelWithString: detail)
        detailField.font = .systemFont(ofSize: 11.5)
        detailField.textColor = .secondaryLabelColor

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        for b in buttons {
            b.controlSize = .small
            btnRow.addArrangedSubview(b)
        }

        stack.addArrangedSubview(topRow)
        stack.addArrangedSubview(detailField)
        stack.addArrangedSubview(btnRow)

        box.contentView?.addSubview(stack)
        if let cv = box.contentView {
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: cv.topAnchor),
                stack.leadingAnchor.constraint(equalTo: cv.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: cv.trailingAnchor),
                stack.bottomAnchor.constraint(equalTo: cv.bottomAnchor),
                topRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
                detailField.widthAnchor.constraint(equalTo: stack.widthAnchor)
            ])
        }
        return box
    }

    // MARK: - Actions

    @objc func refreshStatus() {
        DispatchQueue.global(qos: .userInitiated).async {
            let extEnabled = Self.isFinderSyncEnabled()
            let svn = SVNService.shared.checkAvailability()
            let conflicts = Self.findEnabledConflictingExtensions()
            DispatchQueue.main.async {
                self.detectedConflicts = conflicts

                if extEnabled {
                    self.extStatusLabel.stringValue = "✅ 已启用"
                    self.extStatusLabel.textColor = .systemGreen
                } else {
                    self.extStatusLabel.stringValue = "⚠️ 未启用"
                    self.extStatusLabel.textColor = .systemOrange
                }

                self.diskStatusLabel.stringValue = "ℹ️ 按需在系统设置授权"
                self.diskStatusLabel.textColor = .secondaryLabelColor

                if svn.available {
                    let isBundled = svn.path.contains(".app/Contents/Resources/svn/")
                    self.svnStatusLabel.stringValue = isBundled ? "✅ 已内置 (v\(svn.version))" : "✅ 已安装 (v\(svn.version))"
                    self.svnStatusLabel.textColor = .systemGreen
                    self.copyBrewBtn.isHidden = true
                } else {
                    self.svnStatusLabel.stringValue = "⚠️ 未检测到 svn"
                    self.svnStatusLabel.textColor = .systemOrange
                    self.copyBrewBtn.isHidden = false
                }

                if conflicts.isEmpty {
                    self.conflictStatusLabel.stringValue = "✅ 无冲突扩展"
                    self.conflictStatusLabel.textColor = .systemGreen
                    self.disableConflictsBtn.isHidden = true
                } else {
                    self.conflictStatusLabel.stringValue = "⚠️ 发现 \(conflicts.count) 个冲突扩展"
                    self.conflictStatusLabel.textColor = .systemOrange
                    self.disableConflictsBtn.isHidden = false
                }

                self.launchAtLoginCheckbox.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
            }
        }
    }

    @objc private func autoEnableExtension() {
        let appexPath = Bundle.main.bundleURL
            .appendingPathComponent("Contents/PlugIns/MacSVNFinderSync.appex").path
        DispatchQueue.global(qos: .userInitiated).async {
            _ = Self.runCmd("/usr/bin/pluginkit", args: ["-a", appexPath])
            _ = Self.runCmd("/usr/bin/pluginkit", args: ["-e", "use", "-i", MacSVNIPC.extensionBundleID])
            _ = Self.runCmd("/usr/bin/killall", args: ["Finder"])
            Thread.sleep(forTimeInterval: 0.8)
            DispatchQueue.main.async {
                self.refreshStatus()
            }
        }
    }

    @objc private func openExtensionSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
            "x-apple.systempreferences:com.apple.ExtensionsPreferences"
        ]
        for str in urls {
            if let url = URL(string: str), NSWorkspace.shared.open(url) {
                break
            }
        }
    }

    @objc private func openPrivacySettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
        ]
        for str in urls {
            if let url = URL(string: str), NSWorkspace.shared.open(url) {
                break
            }
        }
    }

    @objc private func copyBrewCommand() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("brew install subversion", forType: .string)
        copyBrewBtn.title = "已复制：brew install subversion"
    }

    @objc private func disableConflicts() {
        let list = detectedConflicts
        guard !list.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            for bid in list {
                _ = Self.runCmd("/usr/bin/pluginkit", args: ["-e", "ignore", "-i", bid])
            }
            _ = Self.runCmd("/usr/bin/killall", args: ["Finder"])
            Thread.sleep(forTimeInterval: 0.8)
            DispatchQueue.main.async {
                self.refreshStatus()
            }
        }
    }

    @objc private func toggleLaunchAtLogin() {
        let wantOn = (launchAtLoginCheckbox.state == .on)
        do {
            if wantOn {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLoginCheckbox.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
        }
    }

    @objc private func toggleHideOnLaunch() {
        UserDefaults.standard.set(hideOnLaunchCheckbox.state == .on, forKey: Self.hideOnLaunchKey)
    }

    @objc private func closeGuide() {
        close()
    }
}
