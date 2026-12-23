import AppKit

private final class CommitRowItem {
    let statusItem: SVNStatusItem
    var isSelected: Bool

    init(statusItem: SVNStatusItem, isSelected: Bool) {
        self.statusItem = statusItem
        self.isSelected = isSelected
    }
}

final class CommitWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSTextViewDelegate {
    private let targetPaths: [String]
    private let workingCopyRoot: String

    private var allRows: [CommitRowItem] = []
    private var visibleRows: [CommitRowItem] = []
    private var availableAccounts: [SVNAccount] = []

    private let repoURLBox = SVNURLTextBox(editable: false)
    private let accountPopup = NSPopUpButton()
    private let searchField = NSSearchField()
    private let showUnversionedCheckbox = NSButton(checkboxWithTitle: "显示未纳入版本控制的文件", target: nil, action: nil)
    private let recentMsgPopup = NSPopUpButton()
    private let charCountLabel = NSTextField(labelWithString: "0 字")

    private let tableView = NSTableView()
    private let messageTextView = NSTextView()
    private let diffTextView = NSTextView()
    private let statusLabel = NSTextField(labelWithString: "正在扫描变更…")
    private let commitButton = NSButton(title: "提交 (Commit)", target: nil, action: nil)
    private let spinner = NSProgressIndicator()

    init(targetPaths: [String], workingCopyRoot: String) {
        self.targetPaths = targetPaths
        self.workingCopyRoot = workingCopyRoot

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 660),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SVN 提交 (Commit) - \(URL(fileURLWithPath: workingCopyRoot).lastPathComponent)"
        window.minSize = NSSize(width: 720, height: 520)
        super.init(window: window)
        setupUI()
        UIHelpers.fitAndCenter(window, width: 900, height: 660)
        loadRepoAndAccounts()
        loadChanges()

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

        // Header: path + repo + account
        let pathRow = NSStackView()
        pathRow.orientation = .horizontal
        pathRow.spacing = 8
        let pathLabel = UIHelpers.makeTruncatingLabel("工作副本: \(workingCopyRoot)", font: .boldSystemFont(ofSize: 12.5))
        let refreshBtn = NSButton(title: "刷新变更", target: self, action: #selector(loadChanges))
        refreshBtn.bezelStyle = .rounded
        pathRow.addArrangedSubview(pathLabel)
        pathRow.addArrangedSubview(refreshBtn)
        root.addArrangedSubview(pathRow)
        pathRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let repoRow = NSStackView()
        repoRow.orientation = .horizontal
        repoRow.alignment = .top
        repoRow.spacing = 8
        let repoTitle = NSTextField(labelWithString: "仓库 URL:")
        repoTitle.font = .systemFont(ofSize: 12, weight: .medium)
        repoTitle.textColor = .secondaryLabelColor
        repoTitle.widthAnchor.constraint(equalToConstant: 62).isActive = true
        repoURLBox.displayText = "正在读取仓库信息…"
        repoRow.addArrangedSubview(repoTitle)
        repoRow.addArrangedSubview(repoURLBox)
        root.addArrangedSubview(repoRow)
        repoRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Account row
        let accRow = NSStackView()
        accRow.orientation = .horizontal
        accRow.spacing = 8
        let accLabel = NSTextField(labelWithString: "提交账号:")
        let manageAccBtn = NSButton(title: "管理账号…", target: self, action: #selector(openAccounts))
        manageAccBtn.bezelStyle = .rounded
        accRow.addArrangedSubview(accLabel)
        accRow.addArrangedSubview(accountPopup)
        accRow.addArrangedSubview(manageAccBtn)
        root.addArrangedSubview(accRow)
        accRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Filter & Selection toolbar
        let filterRow = NSStackView()
        filterRow.orientation = .horizontal
        filterRow.spacing = 8
        searchField.placeholderString = "按文件名过滤…"
        searchField.delegate = self
        searchField.widthAnchor.constraint(equalToConstant: 200).isActive = true

        showUnversionedCheckbox.state = .on
        showUnversionedCheckbox.target = self
        showUnversionedCheckbox.action = #selector(applyFilter)

        let selAllBtn = NSButton(title: "全选", target: self, action: #selector(selectAllVisible))
        let selNoneBtn = NSButton(title: "全不选", target: self, action: #selector(deselectAllVisible))
        let selModBtn = NSButton(title: "仅选已跟踪", target: self, action: #selector(selectVersionedOnly))
        for b in [selAllBtn, selNoneBtn, selModBtn] {
            b.bezelStyle = .rounded
            b.controlSize = .small
        }

        let spacer1 = NSView()
        spacer1.setContentHuggingPriority(.defaultLow, for: .horizontal)

        filterRow.addArrangedSubview(searchField)
        filterRow.addArrangedSubview(showUnversionedCheckbox)
        filterRow.addArrangedSubview(selAllBtn)
        filterRow.addArrangedSubview(selNoneBtn)
        filterRow.addArrangedSubview(selModBtn)
        filterRow.addArrangedSubview(spacer1)
        filterRow.addArrangedSubview(statusLabel)
        root.addArrangedSubview(filterRow)
        filterRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Main vertical split: Top = File table, Bottom = Horizontal split (Message + Diff)
        let mainSplit = NSSplitView()
        mainSplit.isVertical = false
        mainSplit.dividerStyle = .thin

        // Top: file table
        let tableScroll = NSScrollView()
        tableScroll.hasVerticalScroller = true
        tableScroll.borderType = .bezelBorder

        let checkCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("check"))
        checkCol.title = ""
        checkCol.width = 28
        checkCol.minWidth = 28
        checkCol.maxWidth = 28
        tableView.addTableColumn(checkCol)

        let statusCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("status"))
        statusCol.title = "状态"
        statusCol.width = 96
        statusCol.minWidth = 76
        tableView.addTableColumn(statusCol)

        let nameCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        nameCol.title = "文件名"
        nameCol.width = 300
        nameCol.minWidth = 160
        tableView.addTableColumn(nameCol)

        let pathCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        pathCol.title = "所在目录（右键可查看差异/还原/定位访达）"
        pathCol.width = 420
        pathCol.minWidth = 180
        tableView.addTableColumn(pathCol)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 26
        tableView.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.doubleAction = #selector(openSelectedDiff)
        tableView.target = self
        tableView.menu = makeRowContextMenu()
        tableScroll.documentView = tableView

        // Bottom horizontal split: Left = Commit Message, Right = Diff Preview
        let bottomSplit = NSSplitView()
        bottomSplit.isVertical = true
        bottomSplit.dividerStyle = .thin

        // Left: Commit message pane
        let msgPane = NSView()
        let msgStack = NSStackView()
        msgStack.orientation = .vertical
        msgStack.alignment = .leading
        msgStack.spacing = 6
        msgStack.translatesAutoresizingMaskIntoConstraints = false
        msgPane.addSubview(msgStack)
        NSLayoutConstraint.activate([
            msgStack.topAnchor.constraint(equalTo: msgPane.topAnchor, constant: 6),
            msgStack.leadingAnchor.constraint(equalTo: msgPane.leadingAnchor),
            msgStack.trailingAnchor.constraint(equalTo: msgPane.trailingAnchor, constant: -6),
            msgStack.bottomAnchor.constraint(equalTo: msgPane.bottomAnchor)
        ])

        let msgHeader = NSStackView()
        msgHeader.orientation = .horizontal
        msgHeader.spacing = 8
        let msgLabel = NSTextField(labelWithString: "提交说明:")
        msgLabel.font = .boldSystemFont(ofSize: 12)
        recentMsgPopup.controlSize = .small
        recentMsgPopup.target = self
        recentMsgPopup.action = #selector(insertRecentMessage)
        reloadRecentMessages()
        let msgSpacer = NSView()
        msgSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        charCountLabel.font = .systemFont(ofSize: 11)
        charCountLabel.textColor = .secondaryLabelColor
        msgHeader.addArrangedSubview(msgLabel)
        msgHeader.addArrangedSubview(recentMsgPopup)
        msgHeader.addArrangedSubview(msgSpacer)
        msgHeader.addArrangedSubview(charCountLabel)
        msgStack.addArrangedSubview(msgHeader)
        msgHeader.widthAnchor.constraint(equalTo: msgStack.widthAnchor).isActive = true

        let msgScroll = NSScrollView()
        msgScroll.hasVerticalScroller = true
        msgScroll.borderType = .bezelBorder
        messageTextView.font = .systemFont(ofSize: 13)
        messageTextView.autoresizingMask = [.width]
        messageTextView.textContainerInset = NSSize(width: 6, height: 6)
        messageTextView.delegate = self
        msgScroll.documentView = messageTextView
        msgStack.addArrangedSubview(msgScroll)
        msgScroll.widthAnchor.constraint(equalTo: msgStack.widthAnchor).isActive = true

        // Right: Diff preview pane
        let diffPane = NSView()
        let diffStack = NSStackView()
        diffStack.orientation = .vertical
        diffStack.alignment = .leading
        diffStack.spacing = 6
        diffStack.translatesAutoresizingMaskIntoConstraints = false
        diffPane.addSubview(diffStack)
        NSLayoutConstraint.activate([
            diffStack.topAnchor.constraint(equalTo: diffPane.topAnchor, constant: 6),
            diffStack.leadingAnchor.constraint(equalTo: diffPane.leadingAnchor, constant: 6),
            diffStack.trailingAnchor.constraint(equalTo: diffPane.trailingAnchor),
            diffStack.bottomAnchor.constraint(equalTo: diffPane.bottomAnchor)
        ])

        let diffLabel = NSTextField(labelWithString: "选中文件差异预览 (Diff):")
        diffLabel.font = .boldSystemFont(ofSize: 12)
        diffStack.addArrangedSubview(diffLabel)

        let diffScroll = NSScrollView()
        diffScroll.hasVerticalScroller = true
        diffScroll.hasHorizontalScroller = true
        diffScroll.borderType = .bezelBorder
        diffTextView.isEditable = false
        diffTextView.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        diffTextView.autoresizingMask = [.width]
        diffTextView.textContainerInset = NSSize(width: 6, height: 6)
        diffScroll.documentView = diffTextView
        diffStack.addArrangedSubview(diffScroll)
        diffScroll.widthAnchor.constraint(equalTo: diffStack.widthAnchor).isActive = true

        bottomSplit.addArrangedSubview(msgPane)
        bottomSplit.addArrangedSubview(diffPane)

        mainSplit.addArrangedSubview(tableScroll)
        mainSplit.addArrangedSubview(bottomSplit)
        root.addArrangedSubview(mainSplit)
        mainSplit.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        mainSplit.heightAnchor.constraint(greaterThanOrEqualToConstant: 410).isActive = true

        DispatchQueue.main.async {
            mainSplit.setPosition(230, ofDividerAt: 0)
            bottomSplit.setPosition(340, ofDividerAt: 0)
        }

        // Footer buttons
        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 10
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let spacer2 = NSView()
        spacer2.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let cancelBtn = NSButton(title: "取消", target: self, action: #selector(handleClose))
        cancelBtn.bezelStyle = .rounded
        cancelBtn.keyEquivalent = "\u{1b}"

        commitButton.bezelStyle = .rounded
        commitButton.keyEquivalent = "\r"
        commitButton.keyEquivalentModifierMask = [.command]
        commitButton.target = self
        commitButton.action = #selector(performCommit)

        btnRow.addArrangedSubview(spinner)
        btnRow.addArrangedSubview(spacer2)
        btnRow.addArrangedSubview(cancelBtn)
        btnRow.addArrangedSubview(commitButton)
        root.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func makeRowContextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "在独立窗口查看差异 (Diff)", action: #selector(contextDiff), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "添加到版本控制 (Add)", action: #selector(contextAdd), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "还原此文件修改 (Revert)…", action: #selector(contextRevert), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "在访达中显示", action: #selector(contextReveal), keyEquivalent: ""))
        for item in menu.items { item.target = self }
        return menu
    }

    private func reloadRecentMessages() {
        let msgs = ConfigStore.shared.load().recentCommitMessages
        recentMsgPopup.removeAllItems()
        recentMsgPopup.addItem(withTitle: "历史提交说明…")
        for m in msgs {
            let preview = m.replacingOccurrences(of: "\n", with: " ")
            recentMsgPopup.addItem(withTitle: preview.count > 40 ? String(preview.prefix(40)) + "…" : preview)
            recentMsgPopup.lastItem?.representedObject = m
        }
        recentMsgPopup.isEnabled = !msgs.isEmpty
    }

    @objc private func insertRecentMessage() {
        guard recentMsgPopup.indexOfSelectedItem > 0,
              let full = recentMsgPopup.selectedItem?.representedObject as? String else { return }
        messageTextView.string = full
        charCountLabel.stringValue = "\(full.count) 字"
        recentMsgPopup.selectItem(at: 0)
    }

    func textDidChange(_ notification: Notification) {
        charCountLabel.stringValue = "\(messageTextView.string.count) 字"
    }

    private func loadRepoAndAccounts() {
        DispatchQueue.global(qos: .userInitiated).async {
            let resolved = SVNService.shared.resolveAccount(for: self.workingCopyRoot)
            DispatchQueue.main.async {
                if !resolved.repoInfo.url.isEmpty {
                    let revText = resolved.repoInfo.revision.isEmpty ? "" : " (r\(resolved.repoInfo.revision))"
                    let pretty = UIHelpers.prettyURL(resolved.repoInfo.url)
                    self.repoURLBox.displayText = "\(pretty)\(revText)"
                    self.repoURLBox.toolTip = resolved.repoInfo.url
                } else {
                    self.repoURLBox.displayText = "（未获取到）"
                }
                self.reloadAccountPopup(preferredID: resolved.account?.id)
            }
        }
    }

    @objc private func handleAccountsChanged() {
        let matched = SVNService.shared.resolveAccount(for: workingCopyRoot).account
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

    @objc private func openAccounts() {
        WindowManager.shared.showAccounts()
    }

    @objc private func loadChanges() {
        spinner.startAnimation(nil)
        statusLabel.stringValue = "正在扫描变更…"
        commitButton.isEnabled = false

        DispatchQueue.global(qos: .userInitiated).async {
            var seen = Set<String>()
            var collected: [SVNStatusItem] = []
            for p in self.targetPaths {
                for item in SVNService.shared.fetchStatus(for: p, includeUnversioned: true, includeNormal: false, expandUnversionedDirs: true) {
                    if !seen.contains(item.path) && item.itemStatus != "ignored" && item.itemStatus != "external" {
                        seen.insert(item.path)
                        collected.append(item)
                    }
                }
            }
            collected.sort { $0.relativePath < $1.relativePath }
            let mapped = collected.map { item in
                CommitRowItem(statusItem: item, isSelected: item.itemStatus != "unversioned")
            }

            DispatchQueue.main.async {
                self.allRows = mapped
                self.spinner.stopAnimation(nil)
                self.applyFilter()
                if mapped.isEmpty {
                    self.diffTextView.string = "没有检测到需要提交的变更。"
                } else {
                    self.diffTextView.string = "点击列表中的文件可实时预览差异 (Diff)；双击可在独立窗口打开。"
                }
            }
        }
    }

    @objc private func applyFilter() {
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let showUnversioned = (showUnversionedCheckbox.state == .on)

        visibleRows = allRows.filter { row in
            if !showUnversioned && row.statusItem.itemStatus == "unversioned" {
                return false
            }
            if !query.isEmpty {
                return row.statusItem.relativePath.lowercased().contains(query)
                    || row.statusItem.badge.label.lowercased().contains(query)
            }
            return true
        }
        tableView.reloadData()
        updateSummaryLabel()
        commitButton.isEnabled = !allRows.isEmpty
    }

    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSSearchField === searchField {
            applyFilter()
        }
    }

    private func updateSummaryLabel() {
        let selected = allRows.filter { $0.isSelected }.count
        statusLabel.stringValue = "显示 \(visibleRows.count)/\(allRows.count) 项，已勾选 \(selected) 项"
    }

    @objc private func selectAllVisible() {
        for r in visibleRows { r.isSelected = true }
        tableView.reloadData()
        updateSummaryLabel()
    }

    @objc private func deselectAllVisible() {
        for r in visibleRows { r.isSelected = false }
        tableView.reloadData()
        updateSummaryLabel()
    }

    @objc private func selectVersionedOnly() {
        for r in visibleRows { r.isSelected = (r.statusItem.itemStatus != "unversioned") }
        tableView.reloadData()
        updateSummaryLabel()
    }

    @objc private func handleCheckClicked(_ sender: NSButton) {
        let idx = sender.tag
        guard idx >= 0 && idx < visibleRows.count else { return }
        visibleRows[idx].isSelected = (sender.state == .on)
        updateSummaryLabel()
    }

    private func clickedOrSelectedItem() -> SVNStatusItem? {
        let idx = tableView.clickedRow >= 0 ? tableView.clickedRow : tableView.selectedRow
        guard idx >= 0 && idx < visibleRows.count else { return nil }
        return visibleRows[idx].statusItem
    }

    @objc private func openSelectedDiff() {
        guard let item = clickedOrSelectedItem() else { return }
        WindowManager.shared.handleAction(.diff, paths: [item.path], targetDir: workingCopyRoot)
    }

    @objc private func contextDiff() { openSelectedDiff() }

    @objc private func contextAdd() {
        guard let item = clickedOrSelectedItem() else { return }
        _ = SVNService.shared.runSync(arguments: ["add", "--parents", SVNPathHelper.svnArg(item.path)], workingDirectory: workingCopyRoot)
        loadChanges()
    }

    @objc private func contextRevert() {
        guard let item = clickedOrSelectedItem() else { return }
        let alert = NSAlert()
        alert.messageText = "确认还原「\(item.relativePath)」？"
        alert.informativeText = "该文件的所有本地未提交修改将被丢弃。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "还原")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        _ = SVNService.shared.runSync(arguments: ["revert", "-R", SVNPathHelper.svnArg(item.path)], workingDirectory: workingCopyRoot)
        loadChanges()
        SVNService.shared.refreshBadgeCache()
    }

    @objc private func contextReveal() {
        guard let item = clickedOrSelectedItem() else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
    }

    @objc private func performCommit() {
        let selectedRows = allRows.filter { $0.isSelected }
        guard !selectedRows.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "请至少勾选一个要提交的文件"
            alert.alertStyle = .warning
            alert.runModal()
            return
        }

        let message = messageTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else {
            let alert = NSAlert()
            alert.messageText = "请输入提交说明 (Commit Message)"
            alert.alertStyle = .warning
            alert.runModal()
            return
        }

        ConfigStore.shared.recordCommitMessage(message)

        let unversioned = selectedRows.filter { $0.statusItem.itemStatus == "unversioned" }.map { $0.statusItem.path }
        let missing = selectedRows.filter { $0.statusItem.itemStatus == "missing" }.map { $0.statusItem.path }
        var commitPaths = selectedRows.map { $0.statusItem.path }
        var commitPathSet = Set(commitPaths)
        let fm = FileManager.default

        if !unversioned.isEmpty {
            let addRes = SVNService.shared.runSync(arguments: ["add", "--parents"] + SVNPathHelper.svnArgs(unversioned), workingDirectory: workingCopyRoot)
            for line in addRes.stdout.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("A") else { continue }
                var rawPath = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                if rawPath.hasPrefix("(bin)") {
                    rawPath = String(rawPath.dropFirst("(bin)".count)).trimmingCharacters(in: .whitespaces)
                }
                guard !rawPath.isEmpty else { continue }
                let fullPath: String
                if rawPath.hasPrefix("/") {
                    fullPath = URL(fileURLWithPath: rawPath).standardizedFileURL.path
                } else {
                    fullPath = URL(fileURLWithPath: workingCopyRoot).appendingPathComponent(rawPath).standardizedFileURL.path
                }
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue, !commitPathSet.contains(fullPath) {
                    commitPathSet.insert(fullPath)
                    commitPaths.insert(fullPath, at: 0)
                }
            }
        }

        // Automatically run `svn delete --force` for checked missing (`!`) items (TortoiseSVN behavior)
        if !missing.isEmpty {
            _ = SVNService.shared.runSync(arguments: ["delete", "--force"] + SVNPathHelper.svnArgs(missing), workingDirectory: workingCopyRoot)
        }

        // Also ensure any already-`added` ancestor directories of selected items are included so `svn commit` won't fail with E200009
        let addedDirSet = Set(allRows.filter { $0.statusItem.itemStatus == "added" }.map { SVNPathHelper.normalize($0.statusItem.path) })
        let normRoot = SVNPathHelper.normalize(workingCopyRoot)
        for path in Array(commitPaths) {
            var parent = SVNPathHelper.normalize(URL(fileURLWithPath: path).deletingLastPathComponent().path)
            while parent.hasPrefix(normRoot) && parent.count > normRoot.count {
                if addedDirSet.contains(parent) && !commitPathSet.contains(parent) {
                    commitPathSet.insert(parent)
                    commitPaths.insert(parent, at: 0)
                }
                let next = SVNPathHelper.normalize(URL(fileURLWithPath: parent).deletingLastPathComponent().path)
                if next == parent { break }
                parent = next
            }
        }

        let controller = OperationLogWindowController(
            title: "SVN 提交 (Commit)",
            subtitle: "说明: \(message)\n提交文件数: \(selectedRows.count)",
            arguments: ["commit", "-m", message] + SVNPathHelper.svnArgs(commitPaths),
            workingDirectory: workingCopyRoot,
            refreshBadgesAfter: true,
            includeAuth: true,
            account: selectedAccount(),
            revealPath: workingCopyRoot
        )
        WindowManager.shared.present(controller)
        close()
    }

    @objc private func handleClose() {
        close()
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { visibleRows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = visibleRows[row]
        let id = tableColumn?.identifier.rawValue ?? ""

        if id == "check" {
            let btn = NSButton(checkboxWithTitle: "", target: self, action: #selector(handleCheckClicked(_:)))
            btn.state = entry.isSelected ? .on : .off
            btn.tag = row
            return btn
        } else if id == "status" {
            let lockSuffix = entry.statusItem.isLocked ? " 🔒" : ""
            let text = NSTextField(labelWithString: entry.statusItem.badge.label + lockSuffix)
            if let owner = entry.statusItem.lockOwner, !owner.isEmpty {
                text.toolTip = "已由 \(owner) 锁定"
            }
            text.font = .systemFont(ofSize: 12, weight: .medium)
            switch entry.statusItem.badge {
            case .modified: text.textColor = .systemOrange
            case .added: text.textColor = .systemGreen
            case .deleted, .missing: text.textColor = .systemRed
            case .conflicted: text.textColor = .systemPurple
            case .unversioned: text.textColor = .secondaryLabelColor
            default: text.textColor = .labelColor
            }
            return text
        } else if id == "name" {
            let fileName = URL(fileURLWithPath: entry.statusItem.path).lastPathComponent
            let cell = NSStackView()
            cell.orientation = .horizontal
            cell.alignment = .centerY
            cell.spacing = 6
            let iconView = NSImageView()
            iconView.image = NSWorkspace.shared.icon(forFile: entry.statusItem.path)
            iconView.imageScaling = .scaleProportionallyDown
            iconView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 16),
                iconView.heightAnchor.constraint(equalToConstant: 16)
            ])
            let text = NSTextField(labelWithString: fileName)
            text.font = .systemFont(ofSize: 13, weight: .medium)
            text.textColor = .labelColor
            text.lineBreakMode = .byTruncatingMiddle
            text.toolTip = "\(fileName)\n\(entry.statusItem.path)"
            cell.addArrangedSubview(iconView)
            cell.addArrangedSubview(text)
            cell.toolTip = entry.statusItem.path
            return cell
        } else {
            let relDir = (entry.statusItem.relativePath as NSString).deletingLastPathComponent
            let displayDir = (relDir.isEmpty || relDir == ".") ? "（根目录）" : relDir
            let text = NSTextField(labelWithString: displayDir)
            text.lineBreakMode = .byTruncatingMiddle
            text.font = .systemFont(ofSize: 12, weight: .regular)
            text.textColor = .secondaryLabelColor
            text.toolTip = entry.statusItem.relativePath
            return text
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let idx = tableView.selectedRow
        guard idx >= 0 && idx < visibleRows.count else { return }
        let item = visibleRows[idx].statusItem

        if item.itemStatus == "unversioned" {
            diffTextView.string = "（未纳入版本控制的新文件，提交时将自动执行 svn add）"
            return
        }

        diffTextView.string = "正在加载差异…"
        DispatchQueue.global(qos: .userInitiated).async {
            let diff = SVNService.shared.fetchDiff(for: [item.path], workingDirectory: self.workingCopyRoot)
            DispatchQueue.main.async {
                if diff.isEmpty {
                    self.diffTextView.string = "（无文本差异，可能是二进制文件或仅属性变化）"
                } else {
                    self.diffTextView.textStorage?.setAttributedString(DiffWindowController.colorize(diff: diff))
                }
            }
        }
    }
}
