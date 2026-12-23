import AppKit

final class AccountsWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate {
    private var accounts: [SVNAccount] = []
    private var editingAccountID: String?

    private let tableView = NSTableView()
    private let nameField = NSTextField()
    private let usernameField = NSTextField()
    private let passwordSecureField = NSSecureTextField()
    private let passwordPlainField = NSTextField()
    private let showPasswordCheckbox = NSButton(checkboxWithTitle: "显示密码", target: nil, action: nil)
    private let trustCertCheckbox = NSButton(checkboxWithTitle: "自动信任自签名 / 内网 SSL 证书", target: nil, action: nil)
    private let defaultCheckbox = NSButton(checkboxWithTitle: "设为默认账号（各窗口默认选中）", target: nil, action: nil)

    private let saveButton = NSButton(title: "保存账号", target: nil, action: nil)
    private let testButton = NSButton(title: "测试连接…", target: nil, action: nil)
    private let deleteButton = NSButton(title: "删除", target: nil, action: nil)
    private let testSpinner = NSProgressIndicator()
    private let statusBanner = NSTextField(labelWithString: "保存后可在更新、提交、检出、日志等窗口中直接下拉选择账号。")

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 430),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Mac快捷助手 统一账号管理"
        window.minSize = NSSize(width: 660, height: 380)
        super.init(window: window)
        setupUI()
        reloadAccounts(selectID: nil)
        UIHelpers.fitAndCenter(window, width: 760, height: 430)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let split = NSSplitView()
        split.isVertical = true
        split.dividerStyle = .thin
        split.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(split)

        NSLayoutConstraint.activate([
            split.topAnchor.constraint(equalTo: contentView.topAnchor),
            split.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            split.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            split.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])

        // MARK: Left Pane (Account List)
        let leftPane = NSView()
        leftPane.translatesAutoresizingMaskIntoConstraints = false

        let leftStack = NSStackView()
        leftStack.orientation = .vertical
        leftStack.alignment = .leading
        leftStack.spacing = 8
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        leftPane.addSubview(leftStack)

        NSLayoutConstraint.activate([
            leftStack.topAnchor.constraint(equalTo: leftPane.topAnchor, constant: 14),
            leftStack.leadingAnchor.constraint(equalTo: leftPane.leadingAnchor, constant: 14),
            leftStack.trailingAnchor.constraint(equalTo: leftPane.trailingAnchor, constant: -10),
            leftStack.bottomAnchor.constraint(equalTo: leftPane.bottomAnchor, constant: -14),
            leftPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 230),
            leftPane.widthAnchor.constraint(lessThanOrEqualToConstant: 300)
        ])

        let listTitle = NSTextField(labelWithString: "已保存的 SVN 账号")
        listTitle.font = .boldSystemFont(ofSize: 13)
        leftStack.addArrangedSubview(listTitle)

        let tableScroll = NSScrollView()
        tableScroll.hasVerticalScroller = true
        tableScroll.borderType = .bezelBorder
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("account"))
        col.title = "账号"
        col.width = 220
        tableView.addTableColumn(col)
        tableView.headerView = nil
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 46
        tableView.usesAlternatingRowBackgroundColors = true
        tableScroll.documentView = tableView
        leftStack.addArrangedSubview(tableScroll)
        tableScroll.widthAnchor.constraint(equalTo: leftStack.widthAnchor).isActive = true

        let listBtnRow = NSStackView()
        listBtnRow.orientation = .horizontal
        listBtnRow.spacing = 8
        let addBtn = NSButton(title: "+ 新建账号", target: self, action: #selector(newAccount))
        addBtn.bezelStyle = .rounded
        deleteButton.bezelStyle = .rounded
        deleteButton.target = self
        deleteButton.action = #selector(deleteSelectedAccount)
        listBtnRow.addArrangedSubview(addBtn)
        listBtnRow.addArrangedSubview(deleteButton)
        leftStack.addArrangedSubview(listBtnRow)

        // MARK: Right Pane (Editor Form)
        let rightPane = NSView()
        rightPane.translatesAutoresizingMaskIntoConstraints = false

        let form = NSStackView()
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 12
        form.translatesAutoresizingMaskIntoConstraints = false
        rightPane.addSubview(form)

        NSLayoutConstraint.activate([
            form.topAnchor.constraint(equalTo: rightPane.topAnchor, constant: 18),
            form.leadingAnchor.constraint(equalTo: rightPane.leadingAnchor, constant: 18),
            form.trailingAnchor.constraint(equalTo: rightPane.trailingAnchor, constant: -18),
            form.bottomAnchor.constraint(lessThanOrEqualTo: rightPane.bottomAnchor, constant: -16)
        ])

        let formTitle = NSTextField(labelWithString: "账号详情")
        formTitle.font = .boldSystemFont(ofSize: 14)
        form.addArrangedSubview(formTitle)

        nameField.placeholderString = "例如：公司内网 SVN / 项目组账号"
        form.addArrangedSubview(makeFormRow(label: "备注名称:", control: nameField, container: form))

        usernameField.placeholderString = "SVN 用户名"
        form.addArrangedSubview(makeFormRow(label: "用户名:", control: usernameField, container: form))

        // Password row with toggleable secure/plain field
        let pwdRow = NSStackView()
        pwdRow.orientation = .horizontal
        pwdRow.spacing = 8
        let pwdLabel = makeFieldLabel("密码:")
        passwordSecureField.placeholderString = "SVN 密码（本地加密保存）"
        passwordPlainField.placeholderString = "SVN 密码（本地加密保存）"
        passwordPlainField.isHidden = true
        showPasswordCheckbox.target = self
        showPasswordCheckbox.action = #selector(toggleShowPassword)

        let pwdContainer = NSView()
        pwdContainer.translatesAutoresizingMaskIntoConstraints = false
        passwordSecureField.translatesAutoresizingMaskIntoConstraints = false
        passwordPlainField.translatesAutoresizingMaskIntoConstraints = false
        pwdContainer.addSubview(passwordSecureField)
        pwdContainer.addSubview(passwordPlainField)
        NSLayoutConstraint.activate([
            passwordSecureField.topAnchor.constraint(equalTo: pwdContainer.topAnchor),
            passwordSecureField.leadingAnchor.constraint(equalTo: pwdContainer.leadingAnchor),
            passwordSecureField.trailingAnchor.constraint(equalTo: pwdContainer.trailingAnchor),
            passwordSecureField.bottomAnchor.constraint(equalTo: pwdContainer.bottomAnchor),
            passwordPlainField.topAnchor.constraint(equalTo: pwdContainer.topAnchor),
            passwordPlainField.leadingAnchor.constraint(equalTo: pwdContainer.leadingAnchor),
            passwordPlainField.trailingAnchor.constraint(equalTo: pwdContainer.trailingAnchor),
            passwordPlainField.bottomAnchor.constraint(equalTo: pwdContainer.bottomAnchor),
            pwdContainer.heightAnchor.constraint(equalToConstant: 24)
        ])

        pwdRow.addArrangedSubview(pwdLabel)
        pwdRow.addArrangedSubview(pwdContainer)
        pwdRow.addArrangedSubview(showPasswordCheckbox)
        form.addArrangedSubview(pwdRow)
        pwdRow.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true

        trustCertCheckbox.state = .on
        form.addArrangedSubview(trustCertCheckbox)
        form.addArrangedSubview(defaultCheckbox)

        // Status banner
        statusBanner.textColor = .secondaryLabelColor
        statusBanner.maximumNumberOfLines = 3
        statusBanner.lineBreakMode = .byWordWrapping
        form.addArrangedSubview(statusBanner)
        statusBanner.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true

        // Action buttons
        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 10
        testSpinner.style = .spinning
        testSpinner.controlSize = .small
        testSpinner.isDisplayedWhenStopped = false

        testButton.bezelStyle = .rounded
        testButton.target = self
        testButton.action = #selector(testConnection)

        saveButton.bezelStyle = .rounded
        saveButton.keyEquivalent = "\r"
        saveButton.target = self
        saveButton.action = #selector(saveCurrentAccount)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        btnRow.addArrangedSubview(testButton)
        btnRow.addArrangedSubview(testSpinner)
        btnRow.addArrangedSubview(spacer)
        btnRow.addArrangedSubview(saveButton)
        form.addArrangedSubview(btnRow)
        btnRow.widthAnchor.constraint(equalTo: form.widthAnchor).isActive = true

        split.addArrangedSubview(leftPane)
        split.addArrangedSubview(rightPane)
        split.setPosition(250, ofDividerAt: 0)
    }

    private func makeFieldLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.alignment = .right
        label.widthAnchor.constraint(equalToConstant: 82).isActive = true
        return label
    }

    private func makeFormRow(label: String, control: NSControl, container: NSStackView) -> NSStackView {
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        row.addArrangedSubview(makeFieldLabel(label))
        row.addArrangedSubview(control)
        DispatchQueue.main.async {
            row.widthAnchor.constraint(equalTo: container.widthAnchor).isActive = true
        }
        return row
    }

    func reloadAccounts(selectID: String?) {
        accounts = AccountStore.shared.listAccounts()
        tableView.reloadData()

        if let targetID = selectID, let idx = accounts.firstIndex(where: { $0.id == targetID }) {
            tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            populateForm(with: accounts[idx])
        } else if !accounts.isEmpty {
            tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            populateForm(with: accounts[0])
        } else {
            clearFormForNew()
        }
        deleteButton.isEnabled = !accounts.isEmpty && tableView.selectedRow >= 0
    }

    private func populateForm(with account: SVNAccount) {
        editingAccountID = account.id
        nameField.stringValue = account.name
        usernameField.stringValue = account.username
        let pwd = AccountStore.shared.loadPassword(forAccountID: account.id) ?? ""
        passwordSecureField.stringValue = pwd
        passwordPlainField.stringValue = pwd
        trustCertCheckbox.state = account.trustServerCert ? .on : .off
        defaultCheckbox.state = account.isDefault ? .on : .off
        statusBanner.stringValue = "正在编辑账号：\(account.name.isEmpty ? account.username : account.name)（密码本地加密保存，不依赖系统钥匙串）"
        statusBanner.textColor = .secondaryLabelColor
    }

    private func clearFormForNew() {
        editingAccountID = nil
        nameField.stringValue = ""
        usernameField.stringValue = ""
        passwordSecureField.stringValue = ""
        passwordPlainField.stringValue = ""
        trustCertCheckbox.state = .on
        defaultCheckbox.state = accounts.isEmpty ? .on : .off
        statusBanner.stringValue = "填写下方信息后点击「保存账号」，保存后可在各项目窗口中直接下拉选择。"
        statusBanner.textColor = .secondaryLabelColor
        window?.makeFirstResponder(nameField)
    }

    private func currentPassword() -> String {
        showPasswordCheckbox.state == .on ? passwordPlainField.stringValue : passwordSecureField.stringValue
    }

    @objc private func toggleShowPassword() {
        let show = (showPasswordCheckbox.state == .on)
        if show {
            passwordPlainField.stringValue = passwordSecureField.stringValue
            passwordSecureField.isHidden = true
            passwordPlainField.isHidden = false
        } else {
            passwordSecureField.stringValue = passwordPlainField.stringValue
            passwordPlainField.isHidden = true
            passwordSecureField.isHidden = false
        }
    }

    @objc private func newAccount() {
        tableView.deselectAll(nil)
        deleteButton.isEnabled = false
        clearFormForNew()
    }

    @objc private func saveCurrentAccount() {
        let username = usernameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty else {
            statusBanner.stringValue = "⚠️ 请输入 SVN 用户名。"
            statusBanner.textColor = .systemOrange
            return
        }

        let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pwd = currentPassword()
        let account = SVNAccount(
            id: editingAccountID ?? UUID().uuidString,
            name: name.isEmpty ? username : name,
            repositoryPrefix: "",
            username: username,
            isDefault: defaultCheckbox.state == .on,
            trustServerCert: trustCertCheckbox.state == .on
        )

        AccountStore.shared.saveAccount(account, password: pwd)
        reloadAccounts(selectID: account.id)
        statusBanner.stringValue = "✅ 账号「\(account.name)」已保存（已本地加密存储）。"
        statusBanner.textColor = .systemGreen
    }

    @objc private func deleteSelectedAccount() {
        let row = tableView.selectedRow
        guard row >= 0 && row < accounts.count else { return }
        let acc = accounts[row]
        let alert = NSAlert()
        alert.messageText = "确认删除账号「\(acc.name)」？"
        alert.informativeText = "这会同时移除该账号在本地加密保存的密码。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        AccountStore.shared.deleteAccount(id: acc.id)
        reloadAccounts(selectID: nil)
    }

    @objc private func testConnection() {
        let alert = NSAlert()
        alert.messageText = "测试当前账号连接"
        alert.informativeText = "请输入要验证的 SVN 仓库 URL："
        let urlInput = SVNURLTextBox(frame: NSRect(x: 0, y: 0, width: 440, height: 66), editable: true)
        urlInput.urlString = ConfigStore.shared.load().lastCheckoutURL
        alert.accessoryView = urlInput
        alert.addButton(withTitle: "开始测试")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let url = urlInput.urlString
        let user = usernameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pwd = currentPassword()
        let trust = (trustCertCheckbox.state == .on)

        guard url.hasPrefix("http://") || url.hasPrefix("https://") || url.hasPrefix("svn://") || url.hasPrefix("svn+ssh://") else {
            statusBanner.stringValue = "⚠️ 请输入有效的 SVN 仓库 URL（如 https://... 或 svn://...）。"
            statusBanner.textColor = .systemOrange
            return
        }

        testButton.isEnabled = false
        testSpinner.startAnimation(nil)
        statusBanner.stringValue = "正在连接仓库验证凭据…"
        statusBanner.textColor = .secondaryLabelColor

        DispatchQueue.global(qos: .userInitiated).async {
            let res = SVNService.shared.testConnection(url: url, username: user, password: pwd, trustCert: trust)
            DispatchQueue.main.async {
                self.testSpinner.stopAnimation(nil)
                self.testButton.isEnabled = true
                if res.isSuccess {
                    let revLine = res.stdout.components(separatedBy: "\n").first { $0.hasPrefix("Revision:") } ?? ""
                    self.statusBanner.stringValue = "✅ 连接并认证成功！\(revLine)"
                    self.statusBanner.textColor = .systemGreen
                } else {
                    let err = res.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.statusBanner.stringValue = "❌ 连接失败：\(err.isEmpty ? "退出码 \(res.exitCode)" : err)"
                    self.statusBanner.textColor = .systemRed
                }
            }
        }
    }

    // MARK: - NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int { accounts.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let acc = accounts[row]
        let cell = NSStackView()
        cell.orientation = .vertical
        cell.alignment = .leading
        cell.spacing = 2
        cell.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 6)

        let title = NSTextField(labelWithString: (acc.isDefault ? "★ " : "") + acc.name)
        title.font = .boldSystemFont(ofSize: 12.5)
        title.lineBreakMode = .byTruncatingTail

        let sub = NSTextField(labelWithString: "\(acc.username)\(acc.isDefault ? " · 默认账号" : "")")
        sub.font = .systemFont(ofSize: 11)
        sub.textColor = .secondaryLabelColor
        sub.lineBreakMode = .byTruncatingMiddle

        cell.addArrangedSubview(title)
        cell.addArrangedSubview(sub)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        deleteButton.isEnabled = (row >= 0 && row < accounts.count)
        guard row >= 0 && row < accounts.count else { return }
        populateForm(with: accounts[row])
    }
}
