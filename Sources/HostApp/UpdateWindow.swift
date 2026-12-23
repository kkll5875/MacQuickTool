import AppKit

final class UpdateWindowController: NSWindowController {
    private let targetPaths: [String]
    private let workingCopyRoot: String?

    private var availableAccounts: [SVNAccount] = []
    private var runningProcess: Process?
    private var updatedCount = 0
    private var addedCount = 0
    private var deletedCount = 0
    private var conflictCount = 0

    private let repoURLBox = SVNURLTextBox(editable: false)
    private let accountPopup = NSPopUpButton()
    private let revisionModePopup = NSPopUpButton()
    private let revisionField = NSTextField()
    private let depthPopup = NSPopUpButton()
    private let conflictPopup = NSPopUpButton()
    private let ignoreExternalsCheckbox = NSButton(checkboxWithTitle: "忽略 Externals (--ignore-externals)", target: nil, action: nil)

    private let logTextView = NSTextView()
    private let statusLabel = NSTextField(labelWithString: "准备就绪")
    private let spinner = NSProgressIndicator()
    private let runButton = NSButton(title: "开始更新 (Update)", target: nil, action: nil)
    private let closeButton = NSButton(title: "关闭", target: nil, action: nil)
    private let revealButton = NSButton(title: "在访达中显示", target: nil, action: nil)
    private let fixAccountButton = NSButton(title: "配置账号并重试", target: nil, action: nil)

    init(targetPaths: [String], workingCopyRoot: String?) {
        self.targetPaths = targetPaths
        self.workingCopyRoot = workingCopyRoot

        let titleName = targetPaths.count == 1
            ? URL(fileURLWithPath: targetPaths[0]).lastPathComponent
            : "\(targetPaths.count) 个项目"

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 520),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SVN 更新 (Update) - \(titleName)"
        window.minSize = NSSize(width: 580, height: 420)
        super.init(window: window)
        setupUI()
        UIHelpers.fitAndCenter(window, width: 740, height: 540)
        loadContextAndAccounts()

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
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])

        // Target path & repo info
        let targetText = targetPaths.count == 1 ? targetPaths[0] : "\(targetPaths[0]) 等共 \(targetPaths.count) 项"
        let pathLabel = UIHelpers.makeTruncatingLabel("目标路径: \(targetText)", font: .boldSystemFont(ofSize: 12.5))
        root.addArrangedSubview(pathLabel)
        pathLabel.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let repoRow = NSStackView()
        repoRow.orientation = .horizontal
        repoRow.alignment = .top
        repoRow.spacing = 8
        let repoTitle = makeLabel("仓库 URL:")
        repoURLBox.displayText = "正在读取仓库信息…"
        repoRow.addArrangedSubview(repoTitle)
        repoRow.addArrangedSubview(repoURLBox)
        root.addArrangedSubview(repoRow)
        repoRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Account row
        let accRow = NSStackView()
        accRow.orientation = .horizontal
        accRow.spacing = 8
        let accLabel = makeLabel("认证账号:")
        let manageAccBtn = NSButton(title: "管理账号…", target: self, action: #selector(openAccounts))
        manageAccBtn.bezelStyle = .rounded
        accRow.addArrangedSubview(accLabel)
        accRow.addArrangedSubview(accountPopup)
        accRow.addArrangedSubview(manageAccBtn)
        root.addArrangedSubview(accRow)
        accRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Revision & Depth row
        let revRow = NSStackView()
        revRow.orientation = .horizontal
        revRow.spacing = 10
        let revLabel = makeLabel("目标版本:")
        revisionModePopup.addItems(withTitles: ["HEAD (最新版本)", "指定版本号"])
        revisionModePopup.target = self
        revisionModePopup.action = #selector(revisionModeChanged)
        revisionField.placeholderString = "例如 1234"
        revisionField.isEnabled = false
        revisionField.widthAnchor.constraint(equalToConstant: 90).isActive = true

        let depthLabel = NSTextField(labelWithString: "深度:")
        depthPopup.addItems(withTitles: [
            "保持当前 (working)",
            "全部子目录 (infinity)",
            "仅直接子项 (immediates)",
            "仅当前文件 (files)",
            "仅空目录 (empty)"
        ])
        revRow.addArrangedSubview(revLabel)
        revRow.addArrangedSubview(revisionModePopup)
        revRow.addArrangedSubview(revisionField)
        revRow.addArrangedSubview(depthLabel)
        revRow.addArrangedSubview(depthPopup)
        root.addArrangedSubview(revRow)
        revRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Conflict & Externals row
        let optRow = NSStackView()
        optRow.orientation = .horizontal
        optRow.spacing = 12
        let conflictLabel = makeLabel("冲突策略:")
        conflictPopup.addItems(withTitles: [
            "延后手动解决 (postpone)",
            "优先保留本地 (mine-conflict)",
            "优先采用服务器 (theirs-conflict)"
        ])
        optRow.addArrangedSubview(conflictLabel)
        optRow.addArrangedSubview(conflictPopup)
        optRow.addArrangedSubview(ignoreExternalsCheckbox)
        root.addArrangedSubview(optRow)
        optRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Live output log
        let logTitle = NSTextField(labelWithString: "更新进度与变更明细:")
        logTitle.font = .boldSystemFont(ofSize: 12)
        root.addArrangedSubview(logTitle)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        logTextView.isEditable = false
        logTextView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        logTextView.autoresizingMask = [.width]
        logTextView.textContainerInset = NSSize(width: 8, height: 8)
        scroll.documentView = logTextView
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true

        // Footer
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 8
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        fixAccountButton.bezelStyle = .rounded
        fixAccountButton.target = self
        fixAccountButton.action = #selector(openAccounts)
        fixAccountButton.isHidden = true

        revealButton.bezelStyle = .rounded
        revealButton.target = self
        revealButton.action = #selector(revealTarget)

        closeButton.bezelStyle = .rounded
        closeButton.keyEquivalent = "\u{1b}"
        closeButton.target = self
        closeButton.action = #selector(handleClose)

        runButton.bezelStyle = .rounded
        runButton.keyEquivalent = "\r"
        runButton.target = self
        runButton.action = #selector(startUpdate)

        footer.addArrangedSubview(spinner)
        footer.addArrangedSubview(statusLabel)
        footer.addArrangedSubview(spacer)
        footer.addArrangedSubview(fixAccountButton)
        footer.addArrangedSubview(revealButton)
        footer.addArrangedSubview(closeButton)
        footer.addArrangedSubview(runButton)
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.alignment = .right
        l.widthAnchor.constraint(equalToConstant: 78).isActive = true
        return l
    }

    private func loadContextAndAccounts() {
        let primary = targetPaths.first ?? workingCopyRoot ?? ""
        DispatchQueue.global(qos: .userInitiated).async {
            let resolved = SVNService.shared.resolveAccount(for: primary)
            DispatchQueue.main.async {
                if !resolved.repoInfo.url.isEmpty {
                    let revText = resolved.repoInfo.revision.isEmpty ? "" : "  (当前版本 r\(resolved.repoInfo.revision))"
                    let pretty = UIHelpers.prettyURL(resolved.repoInfo.url)
                    self.repoURLBox.displayText = "\(pretty)\(revText)"
                    self.repoURLBox.toolTip = resolved.repoInfo.url
                } else {
                    self.repoURLBox.displayText = "（未获取到仓库信息）"
                }
                self.reloadAccountPopup(preferredID: resolved.account?.id)
            }
        }
    }

    @objc private func handleAccountsChanged() {
        let primary = targetPaths.first ?? workingCopyRoot ?? ""
        let matched = SVNService.shared.resolveAccount(for: primary).account
        reloadAccountPopup(preferredID: matched?.id)
    }

    private func reloadAccountPopup(preferredID: String?) {
        availableAccounts = AccountStore.shared.listAccounts()
        accountPopup.removeAllItems()
        accountPopup.addItem(withTitle: "系统默认 / 本地 SVN 缓存凭据")
        for acc in availableAccounts {
            accountPopup.addItem(withTitle: acc.displayTitle)
        }
        if let pid = preferredID, let idx = availableAccounts.firstIndex(where: { $0.id == pid }) {
            accountPopup.selectItem(at: idx + 1)
        } else {
            accountPopup.selectItem(at: 0)
        }
    }

    private func selectedAccount() -> SVNAccount? {
        let idx = accountPopup.indexOfSelectedItem
        if idx > 0 && idx - 1 < availableAccounts.count {
            return availableAccounts[idx - 1]
        }
        return nil
    }

    @objc private func revisionModeChanged() {
        let isSpecific = (revisionModePopup.indexOfSelectedItem == 1)
        revisionField.isEnabled = isSpecific
        if isSpecific {
            window?.makeFirstResponder(revisionField)
        }
    }

    @objc private func openAccounts() {
        WindowManager.shared.showAccounts()
    }

    @objc private func revealTarget() {
        if let first = targetPaths.first {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: first)])
        }
    }

    @objc private func startUpdate() {
        var args = ["update"]

        if revisionModePopup.indexOfSelectedItem == 1 {
            let rev = revisionField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rev.isEmpty else {
                statusLabel.stringValue = "⚠️ 请输入目标版本号"
                statusLabel.textColor = .systemOrange
                return
            }
            args.append(contentsOf: ["-r", rev])
        }

        let depths = ["", "infinity", "immediates", "files", "empty"]
        let depthIdx = min(max(depthPopup.indexOfSelectedItem, 0), depths.count - 1)
        if !depths[depthIdx].isEmpty {
            args.append(contentsOf: ["--set-depth", depths[depthIdx]])
        }

        let conflicts = ["postpone", "mine-conflict", "theirs-conflict"]
        let conflictIdx = min(max(conflictPopup.indexOfSelectedItem, 0), conflicts.count - 1)
        args.append(contentsOf: ["--accept", conflicts[conflictIdx]])

        if ignoreExternalsCheckbox.state == .on {
            args.append("--ignore-externals")
        }

        args.append(contentsOf: AccountStore.shared.authArguments(for: selectedAccount()))
        args.append(contentsOf: SVNPathHelper.svnArgs(targetPaths))

        updatedCount = 0
        addedCount = 0
        deletedCount = 0
        conflictCount = 0
        fixAccountButton.isHidden = true
        runButton.isEnabled = false
        closeButton.title = "中止"
        spinner.startAnimation(nil)
        statusLabel.stringValue = "正在从服务器更新…"
        statusLabel.textColor = .labelColor

        logTextView.string = ""
        appendStyled(AccountStore.sanitizedCommandString(arguments: args) + "\n\n", color: .secondaryLabelColor)

        runningProcess = SVNService.shared.runStreaming(
            arguments: args,
            workingDirectory: workingCopyRoot,
            onOutput: { [weak self] text, isError in
                self?.processChunk(text, isError: isError)
            },
            onComplete: { [weak self] result in
                guard let self = self else { return }
                self.runningProcess = nil
                self.spinner.stopAnimation(nil)
                self.runButton.isEnabled = true
                self.closeButton.title = "关闭"

                if result.isSuccess {
                    let summary = "更新完成：更新 \(self.updatedCount) · 新增 \(self.addedCount) · 删除 \(self.deletedCount) · 冲突 \(self.conflictCount)"
                    self.statusLabel.stringValue = "✅ \(summary)"
                    self.statusLabel.textColor = self.conflictCount > 0 ? .systemOrange : .systemGreen
                    self.appendStyled("\n✅ \(summary)\n", color: .systemGreen, bold: true)
                    SVNService.shared.refreshBadgeCache()
                } else {
                    self.statusLabel.stringValue = "❌ 更新失败 (退出码: \(result.exitCode))"
                    self.statusLabel.textColor = .systemRed
                    self.appendStyled("\n❌ 更新失败 (退出码: \(result.exitCode))\n", color: .systemRed, bold: true)
                    if result.isAuthFailure {
                        self.fixAccountButton.isHidden = false
                        self.appendStyled("💡 检测到认证失败，请点击下方「配置账号并重试」设置正确的 SVN 用户名和密码。\n", color: .systemOrange)
                    }
                }
            }
        )
    }

    private func processChunk(_ text: String, isError: Bool) {
        let lines = text.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            let suffix = i < lines.count - 1 ? "\n" : ""
            if isError {
                appendStyled(line + suffix, color: .systemRed)
                continue
            }
            var color: NSColor = .labelColor
            var bold = false
            if line.hasPrefix("A    ") || line.hasPrefix("A   ") {
                addedCount += 1; color = .systemGreen
            } else if line.hasPrefix("U    ") || line.hasPrefix("U   ") || line.hasPrefix("G    ") {
                updatedCount += 1; color = .systemBlue
            } else if line.hasPrefix("D    ") || line.hasPrefix("D   ") {
                deletedCount += 1; color = .systemRed
            } else if line.hasPrefix("C    ") || line.hasPrefix("C   ") || line.hasPrefix("   C ") {
                conflictCount += 1; color = .systemPurple; bold = true
            } else if line.hasPrefix("At revision") || line.hasPrefix("Updated to revision") {
                color = .systemGreen; bold = true
            }
            appendStyled(line + suffix, color: color, bold: bold)
        }
    }

    private func appendStyled(_ text: String, color: NSColor, bold: Bool = false) {
        guard !text.isEmpty else { return }
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: bold ? .semibold : .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        logTextView.textStorage?.append(NSAttributedString(string: text, attributes: attrs))
        logTextView.scrollToEndOfDocument(nil)
    }

    @objc private func handleClose() {
        if let proc = runningProcess, proc.isRunning {
            proc.terminate()
            runningProcess = nil
            spinner.stopAnimation(nil)
            runButton.isEnabled = true
            closeButton.title = "关闭"
            statusLabel.stringValue = "已中止更新"
            appendStyled("\n⚠️ 用户中止了更新操作。\n", color: .systemOrange)
            return
        }
        close()
    }
}
