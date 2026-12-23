import AppKit

final class StatusWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let targetPath: String
    private let workingCopyRoot: String
    private var allItems: [SVNStatusItem] = []
    private var visibleItems: [SVNStatusItem] = []

    private let searchField = NSSearchField()
    private let includeUnversionedCheckbox = NSButton(checkboxWithTitle: "显示未跟踪文件", target: nil, action: nil)
    private let checkRemoteCheckbox = NSButton(checkboxWithTitle: "检查仓库更新 (-u)", target: nil, action: nil)
    private let statsLabel = NSTextField(labelWithString: "正在检查…")
    private let tableView = NSTableView()
    private let diffTextView = NSTextView()
    private let spinner = NSProgressIndicator()

    init(targetPath: String, workingCopyRoot: String) {
        self.targetPath = targetPath
        self.workingCopyRoot = workingCopyRoot

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SVN 状态检查 (Check for Modifications) - \(URL(fileURLWithPath: workingCopyRoot).lastPathComponent)"
        window.minSize = NSSize(width: 680, height: 460)
        super.init(window: window)
        setupUI()
        UIHelpers.fitAndCenter(window, width: 880, height: 600)
        reload()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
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

        // Top bar
        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 8
        let pathLabel = UIHelpers.makeTruncatingLabel(targetPath, font: .boldSystemFont(ofSize: 12))
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let refreshBtn = NSButton(title: "刷新", target: self, action: #selector(reload))
        refreshBtn.bezelStyle = .rounded
        header.addArrangedSubview(pathLabel)
        header.addArrangedSubview(spinner)
        header.addArrangedSubview(refreshBtn)
        root.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Filter row
        let filterRow = NSStackView()
        filterRow.orientation = .horizontal
        filterRow.spacing = 10
        searchField.placeholderString = "按路径/状态过滤…"
        searchField.delegate = self
        searchField.widthAnchor.constraint(equalToConstant: 210).isActive = true

        includeUnversionedCheckbox.state = .on
        includeUnversionedCheckbox.target = self
        includeUnversionedCheckbox.action = #selector(applyFilter)

        checkRemoteCheckbox.state = .off
        checkRemoteCheckbox.target = self
        checkRemoteCheckbox.action = #selector(reload)

        let spacer1 = NSView()
        spacer1.setContentHuggingPriority(.defaultLow, for: .horizontal)
        statsLabel.textColor = .secondaryLabelColor
        statsLabel.font = .systemFont(ofSize: 12)

        filterRow.addArrangedSubview(searchField)
        filterRow.addArrangedSubview(includeUnversionedCheckbox)
        filterRow.addArrangedSubview(checkRemoteCheckbox)
        filterRow.addArrangedSubview(spacer1)
        filterRow.addArrangedSubview(statsLabel)
        root.addArrangedSubview(filterRow)
        filterRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Split view: table + diff preview
        let split = NSSplitView()
        split.isVertical = false
        split.dividerStyle = .thin

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let colStatus = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("status"))
        colStatus.title = "本地状态"
        colStatus.width = 96
        tableView.addTableColumn(colStatus)

        let colRemote = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("remote"))
        colRemote.title = "服务器状态"
        colRemote.width = 84
        tableView.addTableColumn(colRemote)

        let colName = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        colName.title = "文件名"
        colName.width = 250
        colName.minWidth = 140
        tableView.addTableColumn(colName)

        let colPath = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("path"))
        colPath.title = "所在目录"
        colPath.width = 270
        colPath.minWidth = 120
        tableView.addTableColumn(colPath)

        let colRev = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("rev"))
        colRev.title = "版本"
        colRev.width = 64
        tableView.addTableColumn(colRev)

        let colAuthor = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("author"))
        colAuthor.title = "作者"
        colAuthor.width = 88
        tableView.addTableColumn(colAuthor)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 26
        tableView.allowsMultipleSelection = true
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.doubleAction = #selector(actionDiff)
        tableView.target = self
        scroll.documentView = tableView

        let diffScroll = NSScrollView()
        diffScroll.hasVerticalScroller = true
        diffScroll.hasHorizontalScroller = true
        diffScroll.borderType = .bezelBorder
        diffTextView.isEditable = false
        diffTextView.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        diffTextView.autoresizingMask = [.width]
        diffTextView.textContainerInset = NSSize(width: 8, height: 8)
        diffScroll.documentView = diffTextView

        split.addArrangedSubview(scroll)
        split.addArrangedSubview(diffScroll)
        root.addArrangedSubview(split)
        split.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        split.heightAnchor.constraint(greaterThanOrEqualToConstant: 400).isActive = true

        DispatchQueue.main.async {
            split.setPosition(260, ofDividerAt: 0)
        }

        // Action footer
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 8
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let addBtn = NSButton(title: "添加", target: self, action: #selector(actionAdd))
        let diffBtn = NSButton(title: "独立 Diff", target: self, action: #selector(actionDiff))
        let revertBtn = NSButton(title: "还原…", target: self, action: #selector(actionRevert))
        let resolveBtn = NSButton(title: "解决冲突…", target: self, action: #selector(actionResolve))
        let revealBtn = NSButton(title: "访达定位", target: self, action: #selector(actionReveal))
        let updateBtn = NSButton(title: "更新…", target: self, action: #selector(actionUpdate))
        let commitBtn = NSButton(title: "提交…", target: self, action: #selector(actionCommit))
        for b in [addBtn, diffBtn, revertBtn, resolveBtn, revealBtn, updateBtn, commitBtn] {
            b.bezelStyle = .rounded
        }

        footer.addArrangedSubview(addBtn)
        footer.addArrangedSubview(diffBtn)
        footer.addArrangedSubview(revertBtn)
        footer.addArrangedSubview(resolveBtn)
        footer.addArrangedSubview(revealBtn)
        footer.addArrangedSubview(spacer)
        footer.addArrangedSubview(updateBtn)
        footer.addArrangedSubview(commitBtn)
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    @objc func reload() {
        let remote = (checkRemoteCheckbox.state == .on)
        spinner.startAnimation(nil)
        statsLabel.stringValue = remote ? "正在连接服务器检查更新…" : "正在扫描本地变更…"

        DispatchQueue.global(qos: .userInitiated).async {
            let fetched = SVNService.shared.fetchStatus(
                for: self.targetPath,
                includeUnversioned: true,
                includeNormal: false,
                checkRemote: remote,
                expandUnversionedDirs: true
            )
            .filter { $0.itemStatus != "ignored" }
            .sorted { $0.relativePath < $1.relativePath }

            DispatchQueue.main.async {
                self.allItems = fetched
                self.spinner.stopAnimation(nil)
                self.applyFilter()
                self.diffTextView.string = fetched.isEmpty
                    ? "工作副本干净，暂无本地或远程变更。"
                    : "选择任意文件即可在此预览差异 (Diff)。"
            }
        }
    }

    @objc private func applyFilter() {
        let q = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let showUnversioned = (includeUnversionedCheckbox.state == .on)

        visibleItems = allItems.filter { item in
            if !showUnversioned && item.itemStatus == "unversioned" { return false }
            if !q.isEmpty {
                return item.relativePath.lowercased().contains(q)
                    || item.badge.label.lowercased().contains(q)
                    || (item.commitAuthor?.lowercased().contains(q) ?? false)
            }
            return true
        }
        tableView.reloadData()

        let mod = allItems.filter { $0.badge == .modified }.count
        let add = allItems.filter { $0.badge == .added }.count
        let del = allItems.filter { $0.badge == .deleted || $0.badge == .missing }.count
        let conf = allItems.filter { $0.badge == .conflicted }.count
        let unv = allItems.filter { $0.badge == .unversioned }.count
        let rem = allItems.filter { ($0.remoteStatus ?? "none") != "none" && $0.remoteStatus != nil }.count
        statsLabel.stringValue = "共 \(allItems.count) 项（改:\(mod) 增:\(add) 删:\(del) 冲突:\(conf) 未跟踪:\(unv)\(rem > 0 ? " 远程:\(rem)" : "")）"
    }

    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSSearchField === searchField { applyFilter() }
    }

    private func selectedPaths() -> [String] {
        let rows = tableView.selectedRowIndexes
        if rows.isEmpty { return [targetPath] }
        return rows.compactMap { idx in
            (idx >= 0 && idx < visibleItems.count) ? visibleItems[idx].path : nil
        }
    }

    @objc private func actionAdd() {
        WindowManager.shared.handleAction(.add, paths: selectedPaths(), targetDir: workingCopyRoot)
    }

    @objc private func actionDiff() {
        WindowManager.shared.handleAction(.diff, paths: selectedPaths(), targetDir: workingCopyRoot)
    }

    @objc private func actionRevert() {
        WindowManager.shared.handleAction(.revert, paths: selectedPaths(), targetDir: workingCopyRoot)
    }

    @objc private func actionResolve() {
        WindowManager.shared.handleAction(.resolve, paths: selectedPaths(), targetDir: workingCopyRoot)
    }

    @objc private func actionReveal() {
        let urls = selectedPaths().map { URL(fileURLWithPath: $0) }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    @objc private func actionUpdate() {
        WindowManager.shared.handleAction(.update, paths: selectedPaths(), targetDir: workingCopyRoot)
    }

    @objc private func actionCommit() {
        WindowManager.shared.handleAction(.commit, paths: selectedPaths(), targetDir: workingCopyRoot)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { visibleItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = visibleItems[row]
        let id = tableColumn?.identifier.rawValue ?? ""
        if id == "name" {
            let fileName = URL(fileURLWithPath: item.path).lastPathComponent
            let cell = NSStackView()
            cell.orientation = .horizontal
            cell.alignment = .centerY
            cell.spacing = 6
            let iconView = NSImageView()
            iconView.image = NSWorkspace.shared.icon(forFile: item.path)
            iconView.imageScaling = .scaleProportionallyDown
            iconView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 16),
                iconView.heightAnchor.constraint(equalToConstant: 16)
            ])
            let label = NSTextField(labelWithString: fileName)
            label.font = .systemFont(ofSize: 13, weight: .medium)
            label.textColor = .labelColor
            label.lineBreakMode = .byTruncatingMiddle
            label.toolTip = "\(fileName)\n\(item.path)"
            cell.addArrangedSubview(iconView)
            cell.addArrangedSubview(label)
            cell.toolTip = item.path
            return cell
        }
        let text = NSTextField(labelWithString: "")
        switch id {
        case "status":
            let lockSuffix = item.isLocked ? " 🔒" : ""
            text.stringValue = item.badge.label + lockSuffix
            if let owner = item.lockOwner, !owner.isEmpty {
                text.toolTip = "已由 \(owner) 锁定"
            }
            text.font = .systemFont(ofSize: 12, weight: .medium)
            switch item.badge {
            case .modified: text.textColor = .systemOrange
            case .added: text.textColor = .systemGreen
            case .deleted, .missing: text.textColor = .systemRed
            case .conflicted: text.textColor = .systemPurple
            case .unversioned: text.textColor = .secondaryLabelColor
            default: text.textColor = .labelColor
            }
        case "remote":
            if let r = item.remoteStatus, !r.isEmpty && r != "none" {
                text.stringValue = "有更新(\(r))"
                text.textColor = .systemBlue
            } else {
                text.stringValue = "-"
                text.textColor = .tertiaryLabelColor
            }
        case "rev":
            text.stringValue = item.commitRevision ?? item.revision ?? "-"
            text.alignment = .right
        case "author":
            text.stringValue = item.commitAuthor ?? "-"
        default:
            let relDir = (item.relativePath as NSString).deletingLastPathComponent
            text.stringValue = (relDir.isEmpty || relDir == ".") ? "（根目录）" : relDir
            text.font = .systemFont(ofSize: 12, weight: .regular)
            text.textColor = .secondaryLabelColor
            text.lineBreakMode = .byTruncatingMiddle
            text.toolTip = item.relativePath
        }
        return text
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let idx = tableView.selectedRow
        guard idx >= 0 && idx < visibleItems.count else { return }
        let item = visibleItems[idx]
        if item.itemStatus == "unversioned" {
            diffTextView.string = "（未纳入版本控制的新文件）"
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let diff = SVNService.shared.fetchDiff(for: [item.path], workingDirectory: self.workingCopyRoot)
            DispatchQueue.main.async {
                if diff.isEmpty {
                    self.diffTextView.string = "（无本地文本差异）"
                } else {
                    self.diffTextView.textStorage?.setAttributedString(DiffWindowController.colorize(diff: diff))
                }
            }
        }
    }
}
