import AppKit

final class CheckoutWindowController: NSWindowController, NSTextFieldDelegate, NSTextViewDelegate {
    private var availableAccounts: [SVNAccount] = []
    private var lastCompletedTargetDir: String?

    private let urlTextView = NSTextView()
    private let targetDirField = NSTextField()
    private let accountPopup = NSPopUpButton()
    private let revisionField = NSTextField()
    private let depthPopup = NSPopUpButton()
    private let ignoreExternalsCheckbox = NSButton(checkboxWithTitle: "忽略 Externals", target: nil, action: nil)
    private let addToMonitorCheckbox = NSButton(checkboxWithTitle: "检出后自动加入监控列表（开启访达状态角标）", target: nil, action: nil)

    private let logTextView = NSTextView()
    private let statusLabel = NSTextField(labelWithString: "输入仓库 URL 并选择账号后开始检出")
    private let checkoutButton = NSButton(title: "开始检出 (Checkout)", target: nil, action: nil)
    private let revealButton = NSButton(title: "在访达中打开", target: nil, action: nil)
    private let closeButton = NSButton(title: "取消", target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    private var runningProcess: Process?

    init(defaultParentDir: String) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 560),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SVN 检出 (Checkout)"
        window.minSize = NSSize(width: 580, height: 480)
        super.init(window: window)
        setupUI(defaultParentDir: defaultParentDir)
        reloadAccountsAndAutoMatch()
        UIHelpers.fitAndCenter(window, width: 700, height: 560)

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

    private func setupUI(defaultParentDir: String) {
        guard let contentView = window?.contentView else { return }
        let config = ConfigStore.shared.load()

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 11
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16)
        ])

        // URL row (3-line wrapping & scrollable text box for long SVN URLs)
        let urlRow = NSStackView()
        urlRow.orientation = .horizontal
        urlRow.alignment = .top
        urlRow.spacing = 8
        let urlLabel = makeLabel("仓库 URL:")
        let urlScroll = NSScrollView()
        urlScroll.hasVerticalScroller = true
        urlScroll.autohidesScrollers = true
        urlScroll.borderType = .bezelBorder
        urlScroll.translatesAutoresizingMaskIntoConstraints = false

        urlTextView.isEditable = true
        urlTextView.isSelectable = true
        urlTextView.isRichText = false
        urlTextView.importsGraphics = false
        urlTextView.isAutomaticQuoteSubstitutionEnabled = false
        urlTextView.isAutomaticDashSubstitutionEnabled = false
        urlTextView.isAutomaticTextReplacementEnabled = false
        urlTextView.font = .systemFont(ofSize: 13)
        urlTextView.textContainerInset = NSSize(width: 4, height: 5)
        urlTextView.autoresizingMask = [.width]
        urlTextView.textContainer?.widthTracksTextView = true
        urlTextView.textContainer?.lineBreakMode = .byCharWrapping
        urlTextView.string = config.lastCheckoutURL
        urlTextView.delegate = self
        urlScroll.documentView = urlTextView

        urlRow.addArrangedSubview(urlLabel)
        urlRow.addArrangedSubview(urlScroll)
        stack.addArrangedSubview(urlRow)
        NSLayoutConstraint.activate([
            urlRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
            urlScroll.heightAnchor.constraint(equalToConstant: 66)
        ])

        // Target dir row
        let dirRow = NSStackView()
        dirRow.orientation = .horizontal
        dirRow.spacing = 8
        let dirLabel = makeLabel("本地检出目录:")
        targetDirField.stringValue = defaultParentDir
        targetDirField.placeholderString = "/Users/you/Desktop/project"
        let browseBtn = NSButton(title: "选择…", target: self, action: #selector(chooseDirectory))
        browseBtn.bezelStyle = .rounded
        dirRow.addArrangedSubview(dirLabel)
        dirRow.addArrangedSubview(targetDirField)
        dirRow.addArrangedSubview(browseBtn)
        stack.addArrangedSubview(dirRow)
        dirRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // Unified Account row
        let accRow = NSStackView()
        accRow.orientation = .horizontal
        accRow.spacing = 8
        let accLabel = makeLabel("认证账号:")
        let manageBtn = NSButton(title: "管理账号…", target: self, action: #selector(openAccounts))
        manageBtn.bezelStyle = .rounded
        accRow.addArrangedSubview(accLabel)
        accRow.addArrangedSubview(accountPopup)
        accRow.addArrangedSubview(manageBtn)
        stack.addArrangedSubview(accRow)
        accRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // Revision + Depth + Externals row
        let optRow = NSStackView()
        optRow.orientation = .horizontal
        optRow.spacing = 10
        let revLabel = makeLabel("版本 (Revision):")
        revisionField.placeholderString = "HEAD"
        revisionField.widthAnchor.constraint(equalToConstant: 90).isActive = true
        let depthLabel = NSTextField(labelWithString: "深度:")
        depthPopup.addItems(withTitles: [
            "infinity (全部子目录)",
            "immediates (仅直接子项)",
            "files (仅当前文件)",
            "empty (仅空目录)"
        ])
        optRow.addArrangedSubview(revLabel)
        optRow.addArrangedSubview(revisionField)
        optRow.addArrangedSubview(depthLabel)
        optRow.addArrangedSubview(depthPopup)
        optRow.addArrangedSubview(ignoreExternalsCheckbox)
        stack.addArrangedSubview(optRow)
        optRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        // Monitor checkbox
        addToMonitorCheckbox.state = .on
        stack.addArrangedSubview(addToMonitorCheckbox)

        // Log output
        let logLabel = NSTextField(labelWithString: "检出进度日志:")
        logLabel.font = .boldSystemFont(ofSize: 12)
        stack.addArrangedSubview(logLabel)

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        logTextView.isEditable = false
        logTextView.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        logTextView.autoresizingMask = [.width]
        logTextView.textContainerInset = NSSize(width: 8, height: 8)
        scroll.documentView = logTextView
        stack.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 190).isActive = true

        // Buttons row
        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        revealButton.bezelStyle = .rounded
        revealButton.target = self
        revealButton.action = #selector(revealCheckedOutDir)
        revealButton.isHidden = true

        checkoutButton.bezelStyle = .rounded
        checkoutButton.keyEquivalent = "\r"
        checkoutButton.target = self
        checkoutButton.action = #selector(startCheckout)

        closeButton.bezelStyle = .rounded
        closeButton.keyEquivalent = "\u{1b}"
        closeButton.target = self
        closeButton.action = #selector(handleClose)

        btnRow.addArrangedSubview(spinner)
        btnRow.addArrangedSubview(statusLabel)
        btnRow.addArrangedSubview(spacer)
        btnRow.addArrangedSubview(revealButton)
        btnRow.addArrangedSubview(closeButton)
        btnRow.addArrangedSubview(checkoutButton)
        stack.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.alignment = .right
        label.widthAnchor.constraint(equalToConstant: 105).isActive = true
        return label
    }

    private var currentURLString: String {
        urlTextView.string
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func textDidChange(_ notification: Notification) {
        if notification.object as? NSTextView === urlTextView {
            autoSelectMatchingAccount()
        }
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if textView === urlTextView {
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                window?.selectNextKeyView(textView)
                return true
            }
            if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
                window?.selectPreviousKeyView(textView)
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                startCheckout()
                return true
            }
        }
        return false
    }

    @objc private func handleAccountsChanged() {
        reloadAccountsAndAutoMatch()
    }

    private func reloadAccountsAndAutoMatch() {
        availableAccounts = AccountStore.shared.listAccounts()
        accountPopup.removeAllItems()
        accountPopup.addItem(withTitle: "不使用已保存账号（匿名 / 本地 SVN 缓存）")
        for acc in availableAccounts {
            accountPopup.addItem(withTitle: acc.displayTitle)
        }
        autoSelectMatchingAccount()
    }

    private func autoSelectMatchingAccount() {
        let url = currentURLString
        if let matched = AccountStore.shared.bestAccount(forRepoURL: url),
           let idx = availableAccounts.firstIndex(where: { $0.id == matched.id }) {
            accountPopup.selectItem(at: idx + 1)
        }
    }

    @objc private func openAccounts() {
        WindowManager.shared.showAccounts()
    }

    @objc private func chooseDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择检出目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url {
            targetDirField.stringValue = url.path
        }
    }

    @objc private func revealCheckedOutDir() {
        guard let dir = lastCompletedTargetDir else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: dir)])
    }

    @objc private func startCheckout() {
        let url = currentURLString
        var targetDir = targetDirField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !url.isEmpty else {
            showAlert("请输入 SVN 仓库 URL")
            return
        }
        guard !targetDir.isEmpty else {
            showAlert("请选择本地检出目录")
            return
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: targetDir, isDirectory: &isDir), isDir.boolValue {
            let contents = (try? fm.contentsOfDirectory(atPath: targetDir)) ?? []
            if !contents.isEmpty {
                let repoName = URL(string: url)?.lastPathComponent ?? "checkout"
                let folderName = (repoName == "trunk" || repoName.isEmpty) ? "svn-project" : repoName
                targetDir = URL(fileURLWithPath: targetDir).appendingPathComponent(folderName).path
                targetDirField.stringValue = targetDir
            }
        }

        var config = ConfigStore.shared.load()
        config.lastCheckoutURL = url
        config.lastCheckoutParentDir = URL(fileURLWithPath: targetDir).deletingLastPathComponent().path
        ConfigStore.shared.save(config)

        var args = ["checkout", url, targetDir]
        let rev = revisionField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rev.isEmpty && rev.uppercased() != "HEAD" {
            args.append(contentsOf: ["-r", rev])
        }

        let depths = ["infinity", "immediates", "files", "empty"]
        let chosenDepth = depths[min(max(depthPopup.indexOfSelectedItem, 0), depths.count - 1)]
        args.append(contentsOf: ["--depth", chosenDepth])

        if ignoreExternalsCheckbox.state == .on {
            args.append("--ignore-externals")
        }

        let idx = accountPopup.indexOfSelectedItem
        let selectedAcc = (idx > 0 && idx - 1 < availableAccounts.count) ? availableAccounts[idx - 1] : nil
        args.append(contentsOf: AccountStore.shared.authArguments(for: selectedAcc))

        logTextView.string = ""
        appendLog(AccountStore.sanitizedCommandString(arguments: args) + "\n\n", color: .secondaryLabelColor)
        revealButton.isHidden = true
        checkoutButton.isEnabled = false
        closeButton.title = "中止"
        statusLabel.stringValue = "正在检出…"
        statusLabel.textColor = .labelColor
        spinner.startAnimation(nil)

        runningProcess = SVNService.shared.runStreaming(
            arguments: args,
            onOutput: { [weak self] text, isError in
                self?.appendLog(text, color: isError ? .systemRed : (text.hasPrefix("A ") ? .systemGreen : .labelColor))
            },
            onComplete: { [weak self] result in
                guard let self = self else { return }
                self.runningProcess = nil
                self.spinner.stopAnimation(nil)
                self.checkoutButton.isEnabled = true
                self.closeButton.title = "关闭"

                if result.isSuccess {
                    self.lastCompletedTargetDir = targetDir
                    self.revealButton.isHidden = false
                    self.statusLabel.stringValue = "✅ 检出完成"
                    self.statusLabel.textColor = .systemGreen
                    self.appendLog("\n✅ 检出完成！\n", color: .systemGreen, bold: true)
                    if self.addToMonitorCheckbox.state == .on {
                        ConfigStore.shared.addWorkingCopy(targetDir)
                        SVNService.shared.refreshBadgeCache()
                    }
                } else {
                    self.statusLabel.stringValue = "❌ 检出失败 (退出码: \(result.exitCode))"
                    self.statusLabel.textColor = .systemRed
                    self.appendLog("\n❌ 检出失败 (退出码: \(result.exitCode))\n", color: .systemRed, bold: true)
                }
            }
        )
    }

    @objc private func handleClose() {
        if let proc = runningProcess, proc.isRunning {
            proc.terminate()
            runningProcess = nil
            appendLog("\n⚠️ 已取消检出操作。\n", color: .systemOrange)
            spinner.stopAnimation(nil)
            checkoutButton.isEnabled = true
            closeButton.title = "关闭"
            statusLabel.stringValue = "已取消"
            return
        }
        close()
    }

    private func appendLog(_ text: String, color: NSColor, bold: Bool = false) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: bold ? .semibold : .regular),
            .foregroundColor: color
        ]
        logTextView.textStorage?.append(NSAttributedString(string: text, attributes: attrs))
        logTextView.scrollToEndOfDocument(nil)
    }

    private func showAlert(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.alertStyle = .warning
        alert.runModal()
    }
}
