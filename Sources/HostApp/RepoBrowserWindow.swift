import AppKit

final class RepoBrowserWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private var currentURL: String
    private var historyStack: [String] = []
    private var entries: [SVNListEntry] = []
    private var availableAccounts: [SVNAccount] = []

    private let urlBox = SVNURLTextBox(editable: true)
    private let revisionField = NSTextField()
    private let accountPopup = NSPopUpButton()
    private let tableView = NSTableView()
    private let statusLabel = NSTextField(labelWithString: "就绪")
    private let spinner = NSProgressIndicator()

    init(initialURL: String) {
        self.currentURL = initialURL
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SVN 版本库浏览器 (Repo-Browser)"
        window.minSize = NSSize(width: 700, height: 460)
        super.init(window: window)
        setupUI()
        UIHelpers.fitAndCenter(window, width: 900, height: 600)
        reloadAccounts()
        if !initialURL.isEmpty {
            navigate(to: initialURL, pushHistory: false)
        }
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

        // URL navigation bar (3-line wrapping & scrollable URL box)
        let navRow = NSStackView()
        navRow.orientation = .horizontal
        navRow.alignment = .top
        navRow.spacing = 6
        let upBtn = NSButton(title: "↑ 上级", target: self, action: #selector(goUp))
        upBtn.bezelStyle = .rounded
        urlBox.urlString = currentURL
        urlBox.onSubmit = { [weak self] in self?.goToEnteredURL() }

        revisionField.placeholderString = "HEAD"
        revisionField.stringValue = "HEAD"
        revisionField.widthAnchor.constraint(equalToConstant: 70).isActive = true

        let goBtn = NSButton(title: "前往", target: self, action: #selector(goToEnteredURL))
        goBtn.bezelStyle = .rounded
        goBtn.keyEquivalent = "\r"

        navRow.addArrangedSubview(upBtn)
        navRow.addArrangedSubview(urlBox)
        navRow.addArrangedSubview(revisionField)
        navRow.addArrangedSubview(goBtn)
        root.addArrangedSubview(navRow)
        navRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Account + Toolbar row
        let toolRow = NSStackView()
        toolRow.orientation = .horizontal
        toolRow.spacing = 8
        let accLabel = NSTextField(labelWithString: "账号:")
        accountPopup.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let mkdirBtn = NSButton(title: "新建目录…", target: self, action: #selector(createFolder))
        let checkoutBtn = NSButton(title: "检出此目录…", target: self, action: #selector(checkoutSelected))
        let catBtn = NSButton(title: "预览文件", target: self, action: #selector(previewSelectedFile))
        let copyURLBtn = NSButton(title: "复制 URL", target: self, action: #selector(copySelectedURL))
        let delBtn = NSButton(title: "删除…", target: self, action: #selector(deleteSelected))
        for b in [mkdirBtn, checkoutBtn, catBtn, copyURLBtn, delBtn] {
            b.bezelStyle = .rounded
            b.controlSize = .small
        }

        toolRow.addArrangedSubview(accLabel)
        toolRow.addArrangedSubview(accountPopup)
        toolRow.addArrangedSubview(mkdirBtn)
        toolRow.addArrangedSubview(checkoutBtn)
        toolRow.addArrangedSubview(catBtn)
        toolRow.addArrangedSubview(copyURLBtn)
        toolRow.addArrangedSubview(delBtn)
        root.addArrangedSubview(toolRow)
        toolRow.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        // Table
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let colName = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        colName.title = "名称（双击文件夹进入，双击文件预览）"
        colName.width = 410
        tableView.addTableColumn(colName)

        let colRev = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("rev"))
        colRev.title = "版本"
        colRev.width = 76
        tableView.addTableColumn(colRev)

        let colAuthor = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("author"))
        colAuthor.title = "作者"
        colAuthor.width = 110
        tableView.addTableColumn(colAuthor)

        let colSize = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("size"))
        colSize.title = "大小"
        colSize.width = 86
        tableView.addTableColumn(colSize)

        let colDate = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("date"))
        colDate.title = "修改时间"
        colDate.width = 140
        tableView.addTableColumn(colDate)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 23
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.doubleAction = #selector(handleDoubleClick)
        tableView.target = self
        scroll.documentView = tableView
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 420).isActive = true

        // Footer
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 8
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        UIHelpers.configureTruncating(statusLabel)
        footer.addArrangedSubview(spinner)
        footer.addArrangedSubview(statusLabel)
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func reloadAccounts() {
        availableAccounts = AccountStore.shared.listAccounts()
        accountPopup.removeAllItems()
        accountPopup.addItem(withTitle: "自动匹配 / 系统缓存")
        for acc in availableAccounts {
            accountPopup.addItem(withTitle: acc.displayTitle)
        }
        if let matched = AccountStore.shared.bestAccount(forRepoURL: currentURL),
           let idx = availableAccounts.firstIndex(where: { $0.id == matched.id }) {
            accountPopup.selectItem(at: idx + 1)
        }
    }

    private func selectedAccount() -> SVNAccount? {
        let idx = accountPopup.indexOfSelectedItem
        return (idx > 0 && idx - 1 < availableAccounts.count) ? availableAccounts[idx - 1] : nil
    }

    @objc private func goToEnteredURL() {
        let u = urlBox.urlString
        guard !u.isEmpty else { return }
        navigate(to: u, pushHistory: true)
    }

    @objc private func goUp() {
        guard var comps = URLComponents(string: currentURL) else { return }
        let pathParts = comps.path.split(separator: "/")
        guard pathParts.count > 1 else { return }
        comps.path = "/" + pathParts.dropLast().joined(separator: "/")
        if let parent = comps.url?.absoluteString {
            navigate(to: parent, pushHistory: true)
        }
    }

    private func navigate(to url: String, pushHistory: Bool) {
        if pushHistory && !currentURL.isEmpty && currentURL != url {
            historyStack.append(currentURL)
        }
        currentURL = url
        urlBox.urlString = UIHelpers.prettyURL(url)
        let rev = revisionField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let acc = selectedAccount()

        spinner.startAnimation(nil)
        statusLabel.stringValue = "正在加载 \(UIHelpers.prettyURL(url))…"
        statusLabel.textColor = .secondaryLabelColor

        DispatchQueue.global(qos: .userInitiated).async {
            let res = SVNService.shared.fetchRepoList(url: url, revision: rev.isEmpty ? "HEAD" : rev, account: acc)
            DispatchQueue.main.async {
                self.spinner.stopAnimation(nil)
                if let err = res.error {
                    self.statusLabel.stringValue = "❌ \(err)"
                    self.statusLabel.textColor = .systemRed
                } else {
                    self.entries = res.entries
                    self.tableView.reloadData()
                    self.statusLabel.stringValue = "共 \(res.entries.count) 项 — \(UIHelpers.prettyURL(url))"
                    self.statusLabel.textColor = .secondaryLabelColor
                }
            }
        }
    }

    private func selectedEntry() -> SVNListEntry? {
        let row = tableView.selectedRow
        guard row >= 0 && row < entries.count else { return nil }
        return entries[row]
    }

    @objc private func handleDoubleClick() {
        guard let entry = selectedEntry() else { return }
        if entry.isDirectory {
            navigate(to: entry.fullURL, pushHistory: true)
        } else {
            previewSelectedFile()
        }
    }

    @objc private func previewSelectedFile() {
        guard let entry = selectedEntry(), !entry.isDirectory else { return }
        let rev = revisionField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let acc = selectedAccount()
        spinner.startAnimation(nil)
        DispatchQueue.global(qos: .userInitiated).async {
            let res = SVNService.shared.fetchFileContent(url: entry.fullURL, revision: rev.isEmpty ? "HEAD" : rev, account: acc)
            DispatchQueue.main.async {
                self.spinner.stopAnimation(nil)
                let body = res.error ?? res.content
                let win = InfoTextWindowController(title: "文件预览 - \(entry.name) (r\(entry.revision))", content: body)
                WindowManager.shared.present(win)
            }
        }
    }

    @objc private func checkoutSelected() {
        let url = selectedEntry().map { $0.isDirectory ? $0.fullURL : currentURL } ?? currentURL
        var cfg = ConfigStore.shared.load()
        cfg.lastCheckoutURL = url
        ConfigStore.shared.save(cfg)
        WindowManager.shared.showCheckout(defaultParentDir: cfg.lastCheckoutParentDir)
    }

    @objc private func copySelectedURL() {
        let url = selectedEntry()?.fullURL ?? currentURL
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url, forType: .string)
        statusLabel.stringValue = "已复制 URL: \(UIHelpers.prettyURL(url))"
    }

    @objc private func createFolder() {
        let alert = NSAlert()
        alert.messageText = "在版本库中新建文件夹"
        alert.informativeText = "目标位置: \(UIHelpers.prettyURL(currentURL))"
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 6
        stack.frame = NSRect(x: 0, y: 0, width: 340, height: 56)
        let nameInput = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        nameInput.placeholderString = "新文件夹名称"
        let msgInput = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        msgInput.placeholderString = "提交说明（默认：Create directory）"
        stack.addArrangedSubview(nameInput)
        stack.addArrangedSubview(msgInput)
        alert.accessoryView = stack
        alert.addButton(withTitle: "创建")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let name = nameInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let msg = msgInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let encoded = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
        let base = currentURL.hasSuffix("/") ? String(currentURL.dropLast()) : currentURL
        let newURL = "\(base)/\(encoded)"

        var args = ["mkdir", "--parents", "-m", msg.isEmpty ? "Create directory \(name)" : msg]
        args.append(contentsOf: AccountStore.shared.authArguments(for: selectedAccount()))
        args.append(newURL)
        let res = SVNService.shared.runSync(arguments: args)
        if res.isSuccess {
            navigate(to: currentURL, pushHistory: false)
        } else {
            statusLabel.stringValue = "❌ 创建失败: \(res.stderr)"
            statusLabel.textColor = .systemRed
        }
    }

    @objc private func deleteSelected() {
        guard let entry = selectedEntry() else { return }
        let alert = NSAlert()
        alert.messageText = "确认从版本库直接删除「\(entry.name)」？"
        alert.informativeText = "此操作将直接提交删除到服务器。"
        alert.alertStyle = .warning
        let msgInput = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        msgInput.placeholderString = "删除说明（可选）"
        alert.accessoryView = msgInput
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let msg = msgInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var args = ["delete", "-m", msg.isEmpty ? "Delete \(entry.name)" : msg]
        args.append(contentsOf: AccountStore.shared.authArguments(for: selectedAccount()))
        args.append(entry.fullURL)
        let res = SVNService.shared.runSync(arguments: args)
        if res.isSuccess {
            navigate(to: currentURL, pushHistory: false)
        } else {
            statusLabel.stringValue = "❌ 删除失败: \(res.stderr)"
            statusLabel.textColor = .systemRed
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = entries[row]
        let id = tableColumn?.identifier.rawValue ?? ""
        let text = NSTextField(labelWithString: "")
        switch id {
        case "name":
            text.stringValue = (entry.isDirectory ? "📁 " : "📄 ") + entry.name
            text.font = .systemFont(ofSize: 12.5, weight: entry.isDirectory ? .medium : .regular)
            text.lineBreakMode = .byTruncatingMiddle
        case "rev":
            text.stringValue = entry.revision.isEmpty ? "-" : "r\(entry.revision)"
            text.textColor = .systemBlue
        case "author":
            text.stringValue = entry.author.isEmpty ? "-" : entry.author
        case "size":
            if let sz = entry.size {
                text.stringValue = ByteCountFormatter.string(fromByteCount: sz, countStyle: .file)
            } else {
                text.stringValue = "-"
            }
            text.alignment = .right
        default:
            text.stringValue = entry.date
            text.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        }
        return text
    }
}
