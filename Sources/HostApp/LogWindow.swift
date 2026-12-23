import AppKit

final class LogWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let targetPath: String
    private var allEntries: [SVNLogEntry] = []
    private var visibleEntries: [SVNLogEntry] = []
    private var currentChangedPaths: [SVNLogChangedPath] = []
    private var availableAccounts: [SVNAccount] = []

    private let searchField = NSSearchField()
    private let limitPopup = NSPopUpButton()
    private let accountPopup = NSPopUpButton()
    private let tableView = NSTableView()
    private let pathsTableView = NSTableView()
    private let messageTextView = NSTextView()
    private let viewDiffButton = NSButton(title: "查看该版本差异 (Diff)", target: nil, action: nil)
    private let statusLabel = NSTextField(labelWithString: "正在加载日志…")
    private let spinner = NSProgressIndicator()

    init(targetPath: String) {
        self.targetPath = targetPath
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SVN 提交日志 (Show Log) - \(URL(fileURLWithPath: targetPath).lastPathComponent)"
        window.minSize = NSSize(width: 700, height: 480)
        super.init(window: window)
        setupUI()
        UIHelpers.fitAndCenter(window, width: 920, height: 640)
        loadAccountsThenLog()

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
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 14),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])

        // Top toolbar
        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 8

        searchField.placeholderString = "搜索版本号 / 作者 / 说明 / 路径…"
        searchField.delegate = self
        searchField.widthAnchor.constraint(equalToConstant: 240).isActive = true

        let limitLabel = NSTextField(labelWithString: "条数:")
        limitPopup.addItems(withTitles: ["50", "100", "200", "500"])
        limitPopup.target = self
        limitPopup.action = #selector(loadLog)

        let accLabel = NSTextField(labelWithString: "账号:")
        accountPopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let refreshBtn = NSButton(title: "刷新", target: self, action: #selector(loadLog))
        refreshBtn.bezelStyle = .rounded

        header.addArrangedSubview(searchField)
        header.addArrangedSubview(limitLabel)
        header.addArrangedSubview(limitPopup)
        header.addArrangedSubview(accLabel)
        header.addArrangedSubview(accountPopup)
        header.addArrangedSubview(spinner)
        header.addArrangedSubview(refreshBtn)
        root.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Vertical split: Top = Log table, Bottom = Message + Changed paths
        let mainSplit = NSSplitView()
        mainSplit.isVertical = false
        mainSplit.dividerStyle = .thin

        let logScroll = NSScrollView()
        logScroll.hasVerticalScroller = true
        logScroll.borderType = .bezelBorder

        let colRev = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("rev"))
        colRev.title = "版本"
        colRev.width = 76
        tableView.addTableColumn(colRev)

        let colAuthor = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("author"))
        colAuthor.title = "作者"
        colAuthor.width = 110
        tableView.addTableColumn(colAuthor)

        let colDate = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("date"))
        colDate.title = "提交时间"
        colDate.width = 155
        tableView.addTableColumn(colDate)

        let colMsg = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("msg"))
        colMsg.title = "提交说明"
        colMsg.width = 500
        tableView.addTableColumn(colMsg)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 22
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.menu = buildRevisionContextMenu()
        logScroll.documentView = tableView

        // Bottom horizontal split: Left = Full message, Right = Changed paths table
        let detailSplit = NSSplitView()
        detailSplit.isVertical = true
        detailSplit.dividerStyle = .thin

        let msgScroll = NSScrollView()
        msgScroll.hasVerticalScroller = true
        msgScroll.borderType = .bezelBorder
        messageTextView.isEditable = false
        messageTextView.font = .systemFont(ofSize: 12.5)
        messageTextView.autoresizingMask = [.width]
        messageTextView.textContainerInset = NSSize(width: 8, height: 8)
        msgScroll.documentView = messageTextView

        let pathsScroll = NSScrollView()
        pathsScroll.hasVerticalScroller = true
        pathsScroll.borderType = .bezelBorder

        let colAction = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("action"))
        colAction.title = "动作"
        colAction.width = 48
        pathsTableView.addTableColumn(colAction)

        let colPath = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("changedPath"))
        colPath.title = "变更路径"
        colPath.width = 460
        pathsTableView.addTableColumn(colPath)

        pathsTableView.dataSource = self
        pathsTableView.delegate = self
        pathsTableView.rowHeight = 21
        pathsTableView.usesAlternatingRowBackgroundColors = true
        pathsScroll.documentView = pathsTableView

        detailSplit.addArrangedSubview(msgScroll)
        detailSplit.addArrangedSubview(pathsScroll)

        mainSplit.addArrangedSubview(logScroll)
        mainSplit.addArrangedSubview(detailSplit)
        root.addArrangedSubview(mainSplit)
        mainSplit.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        mainSplit.heightAnchor.constraint(greaterThanOrEqualToConstant: 460).isActive = true

        DispatchQueue.main.async {
            mainSplit.setPosition(280, ofDividerAt: 0)
            detailSplit.setPosition(340, ofDividerAt: 0)
        }

        // Footer
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 8
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        viewDiffButton.bezelStyle = .rounded
        viewDiffButton.target = self
        viewDiffButton.action = #selector(viewSelectedRevisionDiff)
        viewDiffButton.isEnabled = false

        footer.addArrangedSubview(statusLabel)
        footer.addArrangedSubview(spacer)
        footer.addArrangedSubview(viewDiffButton)
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func loadAccountsThenLog() {
        DispatchQueue.global(qos: .userInitiated).async {
            let resolved = SVNService.shared.resolveAccount(for: self.targetPath)
            DispatchQueue.main.async {
                self.reloadAccountPopup(preferredID: resolved.account?.id)
                self.loadLog()
            }
        }
    }

    @objc private func handleAccountsChanged() {
        let matched = SVNService.shared.resolveAccount(for: targetPath).account
        reloadAccountPopup(preferredID: matched?.id)
    }

    private func reloadAccountPopup(preferredID: String?) {
        availableAccounts = AccountStore.shared.listAccounts()
        accountPopup.removeAllItems()
        accountPopup.addItem(withTitle: "系统默认 / 本地缓存")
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

    @objc private func loadLog() {
        let limit = Int(limitPopup.titleOfSelectedItem ?? "50") ?? 50
        let acc = selectedAccount()
        spinner.startAnimation(nil)
        statusLabel.stringValue = "正在获取最近 \(limit) 条提交日志…"
        statusLabel.textColor = .secondaryLabelColor

        DispatchQueue.global(qos: .userInitiated).async {
            let res = SVNService.shared.fetchLog(for: self.targetPath, limit: limit, account: acc)
            DispatchQueue.main.async {
                self.allEntries = res.entries
                self.spinner.stopAnimation(nil)
                if let err = res.error {
                    self.statusLabel.stringValue = "❌ \(err)"
                    self.statusLabel.textColor = .systemRed
                }
                self.applyFilter()
            }
        }
    }

    private func applyFilter() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            visibleEntries = allEntries
        } else {
            visibleEntries = allEntries.filter { e in
                e.revision.lowercased().contains(q)
                    || e.author.lowercased().contains(q)
                    || e.message.lowercased().contains(q)
                    || e.changedPaths.contains { $0.path.lowercased().contains(q) }
            }
        }
        tableView.reloadData()
        if !visibleEntries.isEmpty {
            statusLabel.stringValue = "共 \(visibleEntries.count)/\(allEntries.count) 条提交记录"
            statusLabel.textColor = .secondaryLabelColor
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        } else if allEntries.isEmpty {
            currentChangedPaths = []
            pathsTableView.reloadData()
            messageTextView.string = "未获取到提交日志（请检查网络连接或选择正确的 SVN 账号）。"
            viewDiffButton.isEnabled = false
        } else {
            statusLabel.stringValue = "没有匹配「\(q)」的提交记录"
            currentChangedPaths = []
            pathsTableView.reloadData()
            viewDiffButton.isEnabled = false
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSSearchField === searchField { applyFilter() }
    }

    private func buildRevisionContextMenu() -> NSMenu {
        let menu = NSMenu()
        let items: [(String, Selector)] = [
            ("查看该版本差异 (Compare with Previous)", #selector(ctxViewDiff)),
            ("撤销此版本的更改 (Revert Changes from This Revision)", #selector(ctxReverseMergeRevision)),
            ("回滚工作副本到此版本 (Revert to This Revision)", #selector(ctxRevertToRevision)),
            ("更新到此版本 (Update to Revision)", #selector(ctxUpdateToRevision)),
            ("从此版本创建分支 / 标签… (Create Branch/Tag)", #selector(ctxBranchFromRevision))
        ]
        for (title, sel) in items {
            let mi = NSMenuItem(title: title, action: sel, keyEquivalent: "")
            mi.target = self
            menu.addItem(mi)
        }
        return menu
    }

    private func contextRevision() -> SVNLogEntry? {
        let row = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard row >= 0 && row < visibleEntries.count else { return nil }
        return visibleEntries[row]
    }

    @objc private func ctxViewDiff() {
        guard let entry = contextRevision() else { return }
        let controller = DiffWindowController(revision: entry.revision, targetPath: targetPath, account: selectedAccount())
        WindowManager.shared.present(controller)
    }

    @objc private func ctxReverseMergeRevision() {
        guard let entry = contextRevision() else { return }
        let alert = NSAlert()
        alert.messageText = "确认撤销版本 r\(entry.revision) 的更改？"
        alert.informativeText = "将执行 svn merge -c -\(entry.revision) 并在本地工作副本生成反向修改（需手动提交后生效）。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "撤销此版本")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: targetPath) ?? targetPath
        let op = OperationLogWindowController(
            title: "撤销版本 r\(entry.revision) 的更改",
            subtitle: targetPath,
            arguments: ["merge", "-c", "-\(entry.revision)", targetPath],
            workingDirectory: wcRoot,
            refreshBadgesAfter: true,
            includeAuth: true,
            account: selectedAccount(),
            revealPath: targetPath
        )
        WindowManager.shared.present(op)
    }

    @objc private func ctxRevertToRevision() {
        guard let entry = contextRevision() else { return }
        let alert = NSAlert()
        alert.messageText = "确认将本地工作副本回滚到版本 r\(entry.revision)？"
        alert.informativeText = "将执行 svn merge -r HEAD:\(entry.revision)，撤销 r\(entry.revision) 之后的所有提交更改（需手动提交后生效）。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "回滚到 r\(entry.revision)")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: targetPath) ?? targetPath
        let op = OperationLogWindowController(
            title: "回滚工作副本到 r\(entry.revision)",
            subtitle: targetPath,
            arguments: ["merge", "-r", "HEAD:\(entry.revision)", targetPath],
            workingDirectory: wcRoot,
            refreshBadgesAfter: true,
            includeAuth: true,
            account: selectedAccount(),
            revealPath: targetPath
        )
        WindowManager.shared.present(op)
    }

    @objc private func ctxUpdateToRevision() {
        guard let entry = contextRevision() else { return }
        let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: targetPath) ?? targetPath
        let op = OperationLogWindowController(
            title: "更新到版本 r\(entry.revision)",
            subtitle: targetPath,
            arguments: ["update", "-r", entry.revision, targetPath],
            workingDirectory: wcRoot,
            refreshBadgesAfter: true,
            includeAuth: true,
            account: selectedAccount(),
            revealPath: targetPath
        )
        WindowManager.shared.present(op)
    }

    @objc private func ctxBranchFromRevision() {
        guard let entry = contextRevision() else { return }
        let wcRoot = SVNPathHelper.findWorkingCopyRoot(for: targetPath) ?? targetPath
        let controller = BranchTagWindowController(workingCopyRoot: wcRoot, initialRevision: entry.revision)
        WindowManager.shared.present(controller)
    }

    @objc private func viewSelectedRevisionDiff() {
        let row = tableView.selectedRow
        guard row >= 0 && row < visibleEntries.count else { return }
        let rev = visibleEntries[row].revision
        let controller = DiffWindowController(revision: rev, targetPath: targetPath, account: selectedAccount())
        WindowManager.shared.present(controller)
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        if tableView === pathsTableView { return currentChangedPaths.count }
        return visibleEntries.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = tableColumn?.identifier.rawValue ?? ""
        let text = NSTextField(labelWithString: "")

        if tableView === pathsTableView {
            let cp = currentChangedPaths[row]
            if id == "action" {
                text.stringValue = cp.action
                text.alignment = .center
                text.font = .monospacedSystemFont(ofSize: 11.5, weight: .bold)
                switch cp.action {
                case "A": text.textColor = .systemGreen
                case "M": text.textColor = .systemOrange
                case "D": text.textColor = .systemRed
                case "R": text.textColor = .systemTeal
                default: text.textColor = .labelColor
                }
            } else {
                var display = cp.path
                if let from = cp.copyFromPath, let rev = cp.copyFromRev {
                    display += "  (← \(from)@r\(rev))"
                }
                text.stringValue = display
                text.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
                text.lineBreakMode = .byTruncatingMiddle
            }
            return text
        }

        let entry = visibleEntries[row]
        switch id {
        case "rev":
            text.stringValue = "r\(entry.revision)"
            text.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            text.textColor = .systemBlue
        case "author":
            text.stringValue = entry.author
        case "date":
            text.stringValue = entry.date
            text.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        default:
            text.stringValue = entry.message.replacingOccurrences(of: "\n", with: " ")
            text.lineBreakMode = .byTruncatingTail
        }
        return text
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard (notification.object as? NSTableView) === tableView else { return }
        let idx = tableView.selectedRow
        guard idx >= 0 && idx < visibleEntries.count else {
            viewDiffButton.isEnabled = false
            return
        }
        let entry = visibleEntries[idx]
        viewDiffButton.isEnabled = true
        messageTextView.string = "版本: r\(entry.revision)\n作者: \(entry.author)\n日期: \(entry.date)\n\n\(entry.message.isEmpty ? "(无提交说明)" : entry.message)"
        currentChangedPaths = entry.changedPaths
        pathsTableView.reloadData()
    }
}
