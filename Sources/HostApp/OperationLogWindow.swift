import AppKit

final class OperationLogWindowController: NSWindowController {
    private let baseArguments: [String]
    private let workingDirectory: String?
    private let refreshBadgesAfter: Bool
    private let includeAuth: Bool
    private let explicitAccount: SVNAccount?
    private let revealPath: String?

    private let subtitleLabel = NSTextField(labelWithString: "")
    private let logTextView = NSTextView()
    private let statusLabel = NSTextField(labelWithString: "正在执行…")
    private let spinner = NSProgressIndicator()
    private let closeButton = NSButton(title: "中止", target: nil, action: nil)
    private let copyButton = NSButton(title: "复制日志", target: nil, action: nil)
    private let revealButton = NSButton(title: "在访达中显示", target: nil, action: nil)
    private let authFixButton = NSButton(title: "配置账号并重试", target: nil, action: nil)
    private var runningProcess: Process?
    private var startTime = Date()

    init(
        title: String,
        subtitle: String,
        arguments: [String],
        workingDirectory: String?,
        refreshBadgesAfter: Bool,
        includeAuth: Bool = true,
        account: SVNAccount? = nil,
        revealPath: String? = nil
    ) {
        self.baseArguments = arguments
        self.workingDirectory = workingDirectory
        self.refreshBadgesAfter = refreshBadgesAfter
        self.includeAuth = includeAuth
        self.explicitAccount = account
        self.revealPath = revealPath ?? workingDirectory

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 420),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.minSize = NSSize(width: 520, height: 300)
        super.init(window: window)
        setupUI(subtitle: subtitle)
        UIHelpers.fitAndCenter(window, width: 700, height: 440)
        run()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI(subtitle: String) {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14)
        ])

        UIHelpers.configureTruncating(subtitleLabel)
        subtitleLabel.stringValue = subtitle.replacingOccurrences(of: "\n", with: " · ")
        subtitleLabel.toolTip = subtitle
        subtitleLabel.textColor = .secondaryLabelColor
        root.addArrangedSubview(subtitleLabel)
        subtitleLabel.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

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
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 220).isActive = true

        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 8
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        authFixButton.bezelStyle = .rounded
        authFixButton.target = self
        authFixButton.action = #selector(openAccountsAndRetry)
        authFixButton.isHidden = true

        copyButton.bezelStyle = .rounded
        copyButton.target = self
        copyButton.action = #selector(copyLog)

        revealButton.bezelStyle = .rounded
        revealButton.target = self
        revealButton.action = #selector(revealInFinder)
        revealButton.isHidden = (revealPath == nil)

        closeButton.bezelStyle = .rounded
        closeButton.keyEquivalent = "\r"
        closeButton.target = self
        closeButton.action = #selector(handleButton)

        footer.addArrangedSubview(spinner)
        footer.addArrangedSubview(statusLabel)
        footer.addArrangedSubview(spacer)
        footer.addArrangedSubview(authFixButton)
        footer.addArrangedSubview(copyButton)
        footer.addArrangedSubview(revealButton)
        footer.addArrangedSubview(closeButton)
        root.addArrangedSubview(footer)
        footer.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    private func buildFinalArguments() -> [String] {
        guard includeAuth else { return baseArguments }
        if baseArguments.contains("--username") || baseArguments.contains("--non-interactive") {
            return baseArguments
        }
        let account: SVNAccount?
        if let explicit = explicitAccount {
            account = explicit
        } else if let dir = workingDirectory {
            account = SVNService.shared.resolveAccount(for: dir).account
        } else {
            account = AccountStore.shared.bestAccount(forRepoURL: nil)
        }
        let authArgs = AccountStore.shared.authArguments(for: account)
        guard !baseArguments.isEmpty else { return authArgs }
        var combined = [baseArguments[0]]
        combined.append(contentsOf: authArgs)
        combined.append(contentsOf: baseArguments.dropFirst())
        return combined
    }

    private func run() {
        startTime = Date()
        authFixButton.isHidden = true
        closeButton.title = "中止"
        statusLabel.stringValue = "正在执行…"
        statusLabel.textColor = .labelColor
        spinner.startAnimation(nil)

        let args = buildFinalArguments()
        logTextView.string = ""
        append(AccountStore.sanitizedCommandString(arguments: args) + "\n\n", color: .secondaryLabelColor)

        runningProcess = SVNService.shared.runStreaming(
            arguments: args,
            workingDirectory: workingDirectory,
            onOutput: { [weak self] text, isError in
                self?.appendOutput(text, isError: isError)
            },
            onComplete: { [weak self] result in
                guard let self = self else { return }
                self.runningProcess = nil
                self.spinner.stopAnimation(nil)
                self.closeButton.title = "完成"
                let elapsed = String(format: "%.1fs", Date().timeIntervalSince(self.startTime))

                if result.isSuccess {
                    self.statusLabel.stringValue = "✅ 操作成功 (\(elapsed))"
                    self.statusLabel.textColor = .systemGreen
                    self.append("\n✅ 执行成功（耗时 \(elapsed)）。\n", color: .systemGreen, bold: true)
                    if self.refreshBadgesAfter {
                        SVNService.shared.refreshBadgeCache()
                    }
                } else {
                    self.statusLabel.stringValue = "❌ 失败 (退出码: \(result.exitCode))"
                    self.statusLabel.textColor = .systemRed
                    self.append("\n❌ 执行失败（退出码: \(result.exitCode)，耗时 \(elapsed)）。\n", color: .systemRed, bold: true)
                    if result.isAuthFailure {
                        self.authFixButton.isHidden = false
                        self.append("💡 检测到 SVN 认证失败，请点击「配置账号并重试」。\n", color: .systemOrange)
                    }
                }
            }
        )
    }

    private func appendOutput(_ text: String, isError: Bool) {
        let lines = text.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            let suffix = i < lines.count - 1 ? "\n" : ""
            if isError {
                append(line + suffix, color: .systemRed)
                continue
            }
            var color: NSColor = .labelColor
            var bold = false
            if line.hasPrefix("A ") || line.hasPrefix("Adding") {
                color = .systemGreen
            } else if line.hasPrefix("U ") || line.hasPrefix("Sending") || line.hasPrefix("Transmitting") {
                color = .systemBlue
            } else if line.hasPrefix("D ") || line.hasPrefix("Deleting") {
                color = .systemRed
            } else if line.hasPrefix("C ") {
                color = .systemPurple; bold = true
            } else if line.hasPrefix("Committed revision") || line.hasPrefix("At revision") || line.hasPrefix("Updated to revision") {
                color = .systemGreen; bold = true
            }
            append(line + suffix, color: color, bold: bold)
        }
    }

    private func append(_ text: String, color: NSColor, bold: Bool = false) {
        guard !text.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: bold ? .semibold : .regular),
            .foregroundColor: color
        ]
        logTextView.textStorage?.append(NSAttributedString(string: text, attributes: attrs))
        logTextView.scrollToEndOfDocument(nil)
    }

    @objc private func copyLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(logTextView.string, forType: .string)
        statusLabel.stringValue = "已复制日志到剪贴板"
    }

    @objc private func revealInFinder() {
        guard let p = revealPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
    }

    @objc private func openAccountsAndRetry() {
        WindowManager.shared.showAccounts()
        let alert = NSAlert()
        alert.messageText = "请在账号管理窗口保存正确凭据后点击重试"
        alert.addButton(withTitle: "立即重试")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            run()
        }
    }

    @objc private func handleButton() {
        if let proc = runningProcess, proc.isRunning {
            proc.terminate()
            runningProcess = nil
            spinner.stopAnimation(nil)
            statusLabel.stringValue = "已中止"
            closeButton.title = "关闭"
            append("\n⚠️ 用户中止了操作。\n", color: .systemOrange)
            return
        }
        close()
    }
}
