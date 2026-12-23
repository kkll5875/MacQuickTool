import AppKit

final class BlameWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private let targetPath: String
    private var lines: [SVNBlameLine] = []
    private var logMap: [String: SVNLogEntry] = [:]

    private let tableView = NSTableView()
    private let detailLabel = UIHelpers.makeTruncatingLabel("选择任意代码行查看对应版本的提交说明", font: .systemFont(ofSize: 12), color: .secondaryLabelColor)
    private let diffButton = NSButton(title: "查看该版本差异 (Diff)", target: nil, action: nil)
    private let spinner = NSProgressIndicator()

    init(targetPath: String) {
        self.targetPath = targetPath
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 620),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SVN 逐行追溯 (Blame) - \(URL(fileURLWithPath: targetPath).lastPathComponent)"
        window.minSize = NSSize(width: 680, height: 440)
        super.init(window: window)
        setupUI()
        UIHelpers.fitAndCenter(window, width: 920, height: 620)
        loadBlame()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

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

        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 8
        let pathLabel = UIHelpers.makeTruncatingLabel(targetPath, font: .boldSystemFont(ofSize: 12))
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        header.addArrangedSubview(pathLabel)
        header.addArrangedSubview(spinner)
        root.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder

        let colLine = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("line"))
        colLine.title = "行"
        colLine.width = 48
        tableView.addTableColumn(colLine)

        let colRev = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("rev"))
        colRev.title = "版本"
        colRev.width = 66
        tableView.addTableColumn(colRev)

        let colAuthor = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("author"))
        colAuthor.title = "作者"
        colAuthor.width = 96
        tableView.addTableColumn(colAuthor)

        let colDate = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("date"))
        colDate.title = "日期"
        colDate.width = 88
        tableView.addTableColumn(colDate)

        let colCode = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("code"))
        colCode.title = "内容"
        colCode.width = 580
        tableView.addTableColumn(colCode)

        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 20
        tableView.usesAlternatingRowBackgroundColors = true
        scroll.documentView = tableView
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 470).isActive = true

        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 10
        diffButton.bezelStyle = .rounded
        diffButton.target = self
        diffButton.action = #selector(viewRevisionDiff)
        diffButton.isEnabled = false
        footer.addArrangedSubview(detailLabel)
        footer.addArrangedSubview(diffButton)
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func loadBlame() {
        spinner.startAnimation(nil)
        detailLabel.stringValue = "正在执行 svn blame --xml…"
        DispatchQueue.global(qos: .userInitiated).async {
            let blameRes = SVNService.shared.fetchBlame(for: self.targetPath)
            let logRes = SVNService.shared.fetchLog(for: self.targetPath, limit: 100)
            var map: [String: SVNLogEntry] = [:]
            for e in logRes.entries { map[e.revision] = e }

            DispatchQueue.main.async {
                self.spinner.stopAnimation(nil)
                self.logMap = map
                if let err = blameRes.error {
                    self.detailLabel.stringValue = "❌ \(err)"
                    self.detailLabel.textColor = .systemRed
                } else {
                    self.lines = blameRes.lines
                    self.tableView.reloadData()
                    self.detailLabel.stringValue = "共 \(blameRes.lines.count) 行 · 点击任意行查看提交说明"
                }
            }
        }
    }

    @objc private func viewRevisionDiff() {
        let row = tableView.selectedRow
        guard row >= 0 && row < lines.count else { return }
        let rev = lines[row].revision
        guard rev != "-" else { return }
        let win = DiffWindowController(revision: rev, targetPath: targetPath, account: nil)
        WindowManager.shared.present(win)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { lines.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = lines[row]
        let id = tableColumn?.identifier.rawValue ?? ""
        let text = NSTextField(labelWithString: "")
        text.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        switch id {
        case "line":
            text.stringValue = "\(item.lineNumber)"
            text.alignment = .right
            text.textColor = .tertiaryLabelColor
        case "rev":
            text.stringValue = item.revision == "-" ? "-" : "r\(item.revision)"
            text.textColor = .systemBlue
        case "author":
            text.stringValue = item.author
            text.textColor = .secondaryLabelColor
        case "date":
            text.stringValue = item.date
            text.textColor = .secondaryLabelColor
        default:
            text.stringValue = item.content
            text.lineBreakMode = .byTruncatingTail
        }
        return text
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        guard row >= 0 && row < lines.count else {
            diffButton.isEnabled = false
            return
        }
        let rev = lines[row].revision
        diffButton.isEnabled = (rev != "-")
        if let entry = logMap[rev] {
            let msg = entry.message.replacingOccurrences(of: "\n", with: " ")
            detailLabel.stringValue = "r\(entry.revision) · \(entry.author) · \(entry.date) — \(msg)"
            detailLabel.toolTip = entry.message
        } else {
            detailLabel.stringValue = "r\(rev) · \(lines[row].author) · \(lines[row].date)"
        }
    }
}
