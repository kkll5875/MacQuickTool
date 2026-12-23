import AppKit

// MARK: - 1. Branch / Tag (`svn copy`)

final class BranchTagWindowController: NSWindowController {
    private let workingCopyRoot: String
    private var sourceURL: String = ""
    private var availableAccounts: [SVNAccount] = []

    private let sourceURLBox = SVNURLTextBox(editable: false)
    private let sourceModePopup = NSPopUpButton()
    private let revField = NSTextField()
    private let targetURLBox = SVNURLTextBox(editable: true)
    private let messageField = NSTextField()
    private let switchAfterCheckbox = NSButton(checkboxWithTitle: "创建完成后立即切换当前工作副本到新分支/标签", target: nil, action: nil)
    private let accountPopup = NSPopUpButton()

    init(workingCopyRoot: String, initialRevision: String? = nil) {
        self.workingCopyRoot = workingCopyRoot
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 440),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SVN 分支 / 标签 (Branch/Tag)"
        window.minSize = NSSize(width: 580, height: 400)
        super.init(window: window)
        setupUI(initialRevision: initialRevision)
        UIHelpers.fitAndCenter(window, width: 680, height: 440)
        loadInfo()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func setupUI(initialRevision: String?) {
        guard let contentView = window?.contentView else { return }
        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16)
        ])

        let wcLabel = UIHelpers.makeTruncatingLabel("工作副本: \(workingCopyRoot)", font: .boldSystemFont(ofSize: 12.5))
        root.addArrangedSubview(wcLabel)
        wcLabel.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let curRow = NSStackView()
        curRow.orientation = .horizontal
        curRow.alignment = .top
        curRow.spacing = 8
        sourceURLBox.displayText = "正在读取仓库信息…"
        curRow.addArrangedSubview(makeLabel("当前 URL:"))
        curRow.addArrangedSubview(sourceURLBox)
        root.addArrangedSubview(curRow)
        curRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Source mode
        let srcRow = NSStackView()
        srcRow.orientation = .horizontal
        srcRow.spacing = 8
        let srcTitle = makeLabel("来源:")
        sourceModePopup.addItems(withTitles: ["仓库 HEAD 最新版本", "仓库指定版本号", "当前本地工作副本（含本地修改）"])
        sourceModePopup.target = self
        sourceModePopup.action = #selector(modeChanged)
        revField.placeholderString = "版本号"
        revField.widthAnchor.constraint(equalToConstant: 88).isActive = true
        if let r = initialRevision, !r.isEmpty {
            sourceModePopup.selectItem(at: 1)
            revField.stringValue = r
            revField.isEnabled = true
        } else {
            revField.isEnabled = false
        }
        srcRow.addArrangedSubview(srcTitle)
        srcRow.addArrangedSubview(sourceModePopup)
        srcRow.addArrangedSubview(revField)
        root.addArrangedSubview(srcRow)
        srcRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Target URL (3-line box)
        let dstRow = NSStackView()
        dstRow.orientation = .horizontal
        dstRow.alignment = .top
        dstRow.spacing = 8
        targetURLBox.onSubmit = { [weak self] in self?.executeCopy() }
        dstRow.addArrangedSubview(makeLabel("目标 URL:"))
        dstRow.addArrangedSubview(targetURLBox)
        root.addArrangedSubview(dstRow)
        dstRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Message
        let msgRow = NSStackView()
        msgRow.orientation = .horizontal
        msgRow.spacing = 8
        messageField.placeholderString = "创建分支/标签的提交说明"
        msgRow.addArrangedSubview(makeLabel("提交说明:"))
        msgRow.addArrangedSubview(messageField)
        root.addArrangedSubview(msgRow)
        msgRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Account
        let accRow = NSStackView()
        accRow.orientation = .horizontal
        accRow.spacing = 8
        accountPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        accRow.addArrangedSubview(makeLabel("认证账号:"))
        accRow.addArrangedSubview(accountPopup)
        root.addArrangedSubview(accRow)
        accRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        root.addArrangedSubview(switchAfterCheckbox)

        // Buttons
        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 10
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let cancelBtn = NSButton(title: "取消", target: self, action: #selector(closeWin))
        cancelBtn.bezelStyle = .rounded
        let okBtn = NSButton(title: "创建分支 / 标签", target: self, action: #selector(executeCopy))
        okBtn.bezelStyle = .rounded
        okBtn.keyEquivalent = "\r"
        btnRow.addArrangedSubview(spacer)
        btnRow.addArrangedSubview(cancelBtn)
        btnRow.addArrangedSubview(okBtn)
        root.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.alignment = .right
        l.widthAnchor.constraint(equalToConstant: 82).isActive = true
        return l
    }

    private func loadInfo() {
        DispatchQueue.global(qos: .userInitiated).async {
            let resolved = SVNService.shared.resolveAccount(for: self.workingCopyRoot)
            DispatchQueue.main.async {
                self.sourceURL = resolved.repoInfo.url
                let pretty = UIHelpers.prettyURL(resolved.repoInfo.url)
                self.sourceURLBox.displayText = pretty
                self.sourceURLBox.toolTip = resolved.repoInfo.url
                if self.targetURLBox.urlString.isEmpty {
                    self.targetURLBox.urlString = resolved.repoInfo.url
                }
                self.availableAccounts = AccountStore.shared.listAccounts()
                self.accountPopup.removeAllItems()
                self.accountPopup.addItem(withTitle: "系统默认 / 本地缓存")
                for a in self.availableAccounts { self.accountPopup.addItem(withTitle: a.displayTitle) }
                if let id = resolved.account?.id, let idx = self.availableAccounts.firstIndex(where: { $0.id == id }) {
                    self.accountPopup.selectItem(at: idx + 1)
                }
            }
        }
    }

    @objc private func modeChanged() {
        revField.isEnabled = (sourceModePopup.indexOfSelectedItem == 1)
    }

    @objc private func executeCopy() {
        let dst = targetURLBox.urlString
        guard !dst.isEmpty else { return }
        let msg = messageField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalMsg = msg.isEmpty ? "Create branch/tag" : msg

        var args = ["copy", "--parents", "-m", finalMsg]
        switch sourceModePopup.indexOfSelectedItem {
        case 1:
            let r = revField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !r.isEmpty { args.append(contentsOf: ["-r", r]) }
            args.append(sourceURL)
        case 2:
            args.append(workingCopyRoot)
        default:
            args.append(sourceURL)
        }
        args.append(dst)

        let idx = accountPopup.indexOfSelectedItem
        let acc = (idx > 0 && idx - 1 < availableAccounts.count) ? availableAccounts[idx - 1] : nil
        let op = OperationLogWindowController(
            title: "SVN 创建分支/标签",
            subtitle: "\(UIHelpers.prettyURL(sourceURL)) → \(UIHelpers.prettyURL(dst))",
            arguments: args,
            workingDirectory: workingCopyRoot,
            refreshBadgesAfter: true,
            includeAuth: true,
            account: acc,
            revealPath: workingCopyRoot
        )
        WindowManager.shared.present(op)
        if switchAfterCheckbox.state == .on {
            let sw = OperationLogWindowController(
                title: "SVN 切换到新分支",
                subtitle: UIHelpers.prettyURL(dst),
                arguments: ["switch", dst, workingCopyRoot],
                workingDirectory: workingCopyRoot,
                refreshBadgesAfter: true,
                includeAuth: true,
                account: acc,
                revealPath: workingCopyRoot
            )
            WindowManager.shared.present(sw)
        }
        close()
    }

    @objc private func closeWin() { close() }
}

// MARK: - 2. Switch (`svn switch`)

final class SwitchWindowController: NSWindowController {
    private let workingCopyRoot: String
    private var availableAccounts: [SVNAccount] = []

    private let currentURLBox = SVNURLTextBox(editable: false)
    private let targetURLBox = SVNURLTextBox(editable: true)
    private let revisionField = NSTextField()
    private let ignoreAncestryCheckbox = NSButton(checkboxWithTitle: "忽略祖先关系 (--ignore-ancestry)", target: nil, action: nil)
    private let accountPopup = NSPopUpButton()

    init(workingCopyRoot: String) {
        self.workingCopyRoot = workingCopyRoot
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 390),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SVN 切换分支 (Switch)"
        window.minSize = NSSize(width: 560, height: 350)
        super.init(window: window)
        setupUI()
        UIHelpers.fitAndCenter(window, width: 660, height: 390)
        loadInfo()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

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
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16)
        ])

        let wcLabel = UIHelpers.makeTruncatingLabel("工作副本: \(workingCopyRoot)", font: .boldSystemFont(ofSize: 12.5))
        root.addArrangedSubview(wcLabel)
        wcLabel.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let curRow = NSStackView()
        curRow.orientation = .horizontal
        curRow.alignment = .top
        curRow.spacing = 8
        currentURLBox.displayText = "正在读取当前 URL…"
        curRow.addArrangedSubview(makeLabel("当前 URL:"))
        curRow.addArrangedSubview(currentURLBox)
        root.addArrangedSubview(curRow)
        curRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let urlRow = NSStackView()
        urlRow.orientation = .horizontal
        urlRow.alignment = .top
        urlRow.spacing = 8
        targetURLBox.onSubmit = { [weak self] in self?.executeSwitch() }
        urlRow.addArrangedSubview(makeLabel("切换到 URL:"))
        urlRow.addArrangedSubview(targetURLBox)
        root.addArrangedSubview(urlRow)
        urlRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let revRow = NSStackView()
        revRow.orientation = .horizontal
        revRow.spacing = 10
        revisionField.placeholderString = "HEAD"
        revisionField.widthAnchor.constraint(equalToConstant: 100).isActive = true
        revRow.addArrangedSubview(makeLabel("目标版本:"))
        revRow.addArrangedSubview(revisionField)
        revRow.addArrangedSubview(ignoreAncestryCheckbox)
        root.addArrangedSubview(revRow)
        revRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let accRow = NSStackView()
        accRow.orientation = .horizontal
        accRow.spacing = 8
        accountPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        accRow.addArrangedSubview(makeLabel("认证账号:"))
        accRow.addArrangedSubview(accountPopup)
        root.addArrangedSubview(accRow)
        accRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 10
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let cancelBtn = NSButton(title: "取消", target: self, action: #selector(closeWin))
        cancelBtn.bezelStyle = .rounded
        let okBtn = NSButton(title: "执行切换 (Switch)", target: self, action: #selector(executeSwitch))
        okBtn.bezelStyle = .rounded
        okBtn.keyEquivalent = "\r"
        btnRow.addArrangedSubview(spacer)
        btnRow.addArrangedSubview(cancelBtn)
        btnRow.addArrangedSubview(okBtn)
        root.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.alignment = .right
        l.widthAnchor.constraint(equalToConstant: 86).isActive = true
        return l
    }

    private func loadInfo() {
        DispatchQueue.global(qos: .userInitiated).async {
            let resolved = SVNService.shared.resolveAccount(for: self.workingCopyRoot)
            DispatchQueue.main.async {
                self.currentURLBox.displayText = UIHelpers.prettyURL(resolved.repoInfo.url)
                self.targetURLBox.urlString = resolved.repoInfo.url
                self.availableAccounts = AccountStore.shared.listAccounts()
                self.accountPopup.removeAllItems()
                self.accountPopup.addItem(withTitle: "系统默认 / 本地缓存")
                for a in self.availableAccounts { self.accountPopup.addItem(withTitle: a.displayTitle) }
                if let id = resolved.account?.id, let idx = self.availableAccounts.firstIndex(where: { $0.id == id }) {
                    self.accountPopup.selectItem(at: idx + 1)
                }
            }
        }
    }

    @objc private func executeSwitch() {
        let url = targetURLBox.urlString
        guard !url.isEmpty else { return }
        var args = ["switch"]
        let rev = revisionField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rev.isEmpty && rev.uppercased() != "HEAD" { args.append(contentsOf: ["-r", rev]) }
        if ignoreAncestryCheckbox.state == .on { args.append("--ignore-ancestry") }
        args.append(contentsOf: [url, workingCopyRoot])

        let idx = accountPopup.indexOfSelectedItem
        let acc = (idx > 0 && idx - 1 < availableAccounts.count) ? availableAccounts[idx - 1] : nil
        let op = OperationLogWindowController(
            title: "SVN 切换分支 (Switch)",
            subtitle: UIHelpers.prettyURL(url),
            arguments: args,
            workingDirectory: workingCopyRoot,
            refreshBadgesAfter: true,
            includeAuth: true,
            account: acc,
            revealPath: workingCopyRoot
        )
        WindowManager.shared.present(op)
        close()
    }

    @objc private func closeWin() { close() }
}

// MARK: - 3. Merge (`svn merge` with Dry Run)

final class MergeWindowController: NSWindowController {
    private let workingCopyRoot: String
    private var availableAccounts: [SVNAccount] = []

    private let sourceURLBox = SVNURLTextBox(editable: true)
    private let revisionsField = NSTextField()
    private let reverseCheckbox = NSButton(checkboxWithTitle: "反向合并（撤销指定版本修改）", target: nil, action: nil)
    private let conflictPopup = NSPopUpButton()
    private let accountPopup = NSPopUpButton()

    init(workingCopyRoot: String) {
        self.workingCopyRoot = workingCopyRoot
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 380),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SVN 合并 (Merge)"
        window.minSize = NSSize(width: 580, height: 340)
        super.init(window: window)
        setupUI()
        UIHelpers.fitAndCenter(window, width: 680, height: 380)
        loadInfo()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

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
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16)
        ])

        let wcLabel = UIHelpers.makeTruncatingLabel("合并目标工作副本: \(workingCopyRoot)", font: .boldSystemFont(ofSize: 12.5))
        root.addArrangedSubview(wcLabel)
        wcLabel.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let srcRow = NSStackView()
        srcRow.orientation = .horizontal
        srcRow.alignment = .top
        srcRow.spacing = 8
        sourceURLBox.onSubmit = { [weak self] in self?.runMerge() }
        srcRow.addArrangedSubview(makeLabel("来源 URL:"))
        srcRow.addArrangedSubview(sourceURLBox)
        root.addArrangedSubview(srcRow)
        srcRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let revRow = NSStackView()
        revRow.orientation = .horizontal
        revRow.spacing = 8
        revisionsField.placeholderString = "留空则同步合并全部未合并版本；或填写如 105,108 或 100:110"
        revRow.addArrangedSubview(makeLabel("版本范围:"))
        revRow.addArrangedSubview(revisionsField)
        root.addArrangedSubview(revRow)
        revRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        root.addArrangedSubview(reverseCheckbox)

        let confRow = NSStackView()
        confRow.orientation = .horizontal
        confRow.spacing = 8
        conflictPopup.addItems(withTitles: ["延后手动解决 (postpone)", "优先本地 (mine-conflict)", "优先来源 (theirs-conflict)"])
        confRow.addArrangedSubview(makeLabel("冲突策略:"))
        confRow.addArrangedSubview(conflictPopup)
        root.addArrangedSubview(confRow)
        confRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let accRow = NSStackView()
        accRow.orientation = .horizontal
        accRow.spacing = 8
        accountPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        accRow.addArrangedSubview(makeLabel("认证账号:"))
        accRow.addArrangedSubview(accountPopup)
        root.addArrangedSubview(accRow)
        accRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 10
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let dryRunBtn = NSButton(title: "预演合并 (Dry Run)", target: self, action: #selector(runDryMerge))
        dryRunBtn.bezelStyle = .rounded
        let cancelBtn = NSButton(title: "取消", target: self, action: #selector(closeWin))
        cancelBtn.bezelStyle = .rounded
        let mergeBtn = NSButton(title: "执行合并 (Merge)", target: self, action: #selector(runMerge))
        mergeBtn.bezelStyle = .rounded
        mergeBtn.keyEquivalent = "\r"

        btnRow.addArrangedSubview(dryRunBtn)
        btnRow.addArrangedSubview(spacer)
        btnRow.addArrangedSubview(cancelBtn)
        btnRow.addArrangedSubview(mergeBtn)
        root.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.alignment = .right
        l.widthAnchor.constraint(equalToConstant: 82).isActive = true
        return l
    }

    private func loadInfo() {
        DispatchQueue.global(qos: .userInitiated).async {
            let resolved = SVNService.shared.resolveAccount(for: self.workingCopyRoot)
            DispatchQueue.main.async {
                self.sourceURLBox.urlString = resolved.repoInfo.url
                self.availableAccounts = AccountStore.shared.listAccounts()
                self.accountPopup.removeAllItems()
                self.accountPopup.addItem(withTitle: "系统默认 / 本地缓存")
                for a in self.availableAccounts { self.accountPopup.addItem(withTitle: a.displayTitle) }
                if let id = resolved.account?.id, let idx = self.availableAccounts.firstIndex(where: { $0.id == id }) {
                    self.accountPopup.selectItem(at: idx + 1)
                }
            }
        }
    }

    private func launchMerge(dryRun: Bool) {
        let src = sourceURLBox.urlString
        guard !src.isEmpty else { return }

        var args = ["merge"]
        if dryRun { args.append("--dry-run") }
        let conflicts = ["postpone", "mine-conflict", "theirs-conflict"]
        args.append(contentsOf: ["--accept", conflicts[min(max(conflictPopup.indexOfSelectedItem, 0), 2)]])

        let revs = revisionsField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !revs.isEmpty {
            if revs.contains(":") {
                args.append(contentsOf: ["-r", revs])
            } else {
                let prefix = (reverseCheckbox.state == .on && !revs.hasPrefix("-")) ? "-" : ""
                args.append(contentsOf: ["-c", prefix + revs])
            }
        }
        args.append(contentsOf: [src, workingCopyRoot])

        let idx = accountPopup.indexOfSelectedItem
        let acc = (idx > 0 && idx - 1 < availableAccounts.count) ? availableAccounts[idx - 1] : nil
        let op = OperationLogWindowController(
            title: dryRun ? "SVN 预演合并 (Dry Run)" : "SVN 合并 (Merge)",
            subtitle: "\(UIHelpers.prettyURL(src)) → \(workingCopyRoot)",
            arguments: args,
            workingDirectory: workingCopyRoot,
            refreshBadgesAfter: !dryRun,
            includeAuth: true,
            account: acc,
            revealPath: workingCopyRoot
        )
        WindowManager.shared.present(op)
        if !dryRun { close() }
    }

    @objc private func runDryMerge() { launchMerge(dryRun: true) }
    @objc private func runMerge() { launchMerge(dryRun: false) }
    @objc private func closeWin() { close() }
}
