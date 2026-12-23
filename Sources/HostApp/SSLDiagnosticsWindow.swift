import Cocoa

/// TortoiseSVN 风格的 SSL/TLS 与连接诊断工具窗口：
/// 检测系统/Homebrew svn、OpenSSL 兼容配置、TLS 握手（openssl s_client）与 svn info 实测，
/// 帮助快速定位 VisualSVN / 自签名证书 / 老旧 TLS / OpenSSL 3.x 兼容性问题。
final class SSLDiagnosticsWindowController: NSWindowController {
    private let urlBox = SVNURLTextBox(editable: true)
    private let accountPopup = NSPopUpButton()
    private let runButton = NSButton(title: "开始诊断 (Run Diagnostics)", target: nil, action: nil)
    private let copyButton = NSButton(title: "复制报告", target: nil, action: nil)
    private let closeButton = NSButton(title: "关闭", target: nil, action: nil)
    private let outputView = NSTextView()
    private let spinner = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "输入 SVN 仓库 URL 后点击「开始诊断」")

    private var accounts: [SVNAccount] = []

    init(initialURL: String? = nil) {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 560),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "SSL 与连接诊断 (SSL / Connection Diagnostics)"
        win.minSize = NSSize(width: 640, height: 420)
        super.init(window: win)
        setupUI(initialURL: initialURL)
        UIHelpers.fitAndCenter(win, width: 780, height: 560)
        reloadAccounts()
        if let u = initialURL, !u.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.runDiagnostics()
            }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI(initialURL: String?) {
        guard let content = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])

        let hint = UIHelpers.makeTruncatingLabel(
            "检测项：svn 版本与 Serf/OpenSSL 环境、OPENSSL_CONF 兼容文件、openssl s_client 握手证书链、以及带兼容参数的 svn info 实测。",
            font: .systemFont(ofSize: 12),
            color: .secondaryLabelColor
        )
        root.addArrangedSubview(hint)
        hint.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -32).isActive = true

        // URL row (3-line wrapping & scrollable URL box)
        let urlRow = NSStackView()
        urlRow.orientation = .horizontal
        urlRow.alignment = .top
        urlRow.spacing = 8
        let urlLabel = NSTextField(labelWithString: "仓库 URL:")
        urlLabel.font = .systemFont(ofSize: 12, weight: .medium)
        urlLabel.widthAnchor.constraint(equalToConstant: 72).isActive = true
        urlBox.urlString = initialURL ?? ""
        urlBox.onSubmit = { [weak self] in self?.runDiagnostics() }
        urlRow.addArrangedSubview(urlLabel)
        urlRow.addArrangedSubview(urlBox)
        root.addArrangedSubview(urlRow)
        urlRow.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -32).isActive = true

        // Account row
        let accRow = NSStackView()
        accRow.orientation = .horizontal
        accRow.spacing = 8
        let accLabel = NSTextField(labelWithString: "测试账号:")
        accLabel.font = .systemFont(ofSize: 12, weight: .medium)
        accLabel.widthAnchor.constraint(equalToConstant: 72).isActive = true
        accRow.addArrangedSubview(accLabel)
        accRow.addArrangedSubview(accountPopup)
        root.addArrangedSubview(accRow)

        // Output log
        outputView.isEditable = false
        outputView.isSelectable = true
        outputView.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        outputView.backgroundColor = NSColor(calibratedWhite: 0.10, alpha: 1.0)
        outputView.textColor = NSColor(calibratedWhite: 0.92, alpha: 1.0)
        outputView.textContainerInset = NSSize(width: 8, height: 8)
        outputView.isVerticallyResizable = true
        outputView.isHorizontallyResizable = false
        outputView.autoresizingMask = [.width]

        let scroll = NSScrollView()
        scroll.documentView = outputView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -32).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 320).isActive = true

        // Bottom bar
        let bottom = NSStackView()
        bottom.orientation = .horizontal
        bottom.spacing = 8

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        statusLabel.font = .systemFont(ofSize: 11.5)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        copyButton.target = self
        copyButton.action = #selector(copyReport)
        closeButton.target = self
        closeButton.action = #selector(closeWin)
        runButton.target = self
        runButton.action = #selector(runDiagnostics)
        runButton.bezelStyle = .rounded
        runButton.keyEquivalent = "\r"

        bottom.addArrangedSubview(spinner)
        bottom.addArrangedSubview(statusLabel)
        bottom.addArrangedSubview(spacer)
        bottom.addArrangedSubview(copyButton)
        bottom.addArrangedSubview(closeButton)
        bottom.addArrangedSubview(runButton)
        root.addArrangedSubview(bottom)
        bottom.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -32).isActive = true
    }

    private func reloadAccounts() {
        accounts = AccountStore.shared.listAccounts()
        accountPopup.removeAllItems()
        accountPopup.addItem(withTitle: "自动匹配 / 系统默认凭据")
        for acc in accounts {
            accountPopup.addItem(withTitle: acc.displayTitle)
        }
    }

    private func selectedAccount() -> SVNAccount? {
        let idx = accountPopup.indexOfSelectedItem
        if idx <= 0 { return nil }
        return accounts[idx - 1]
    }

    private func append(_ text: String, color: NSColor = NSColor(calibratedWhite: 0.92, alpha: 1.0)) {
        DispatchQueue.main.async {
            let attr = NSAttributedString(
                string: text,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
                    .foregroundColor: color
                ]
            )
            self.outputView.textStorage?.append(attr)
            self.outputView.scrollToEndOfDocument(nil)
        }
    }

    @objc private func runDiagnostics() {
        let rawURL = urlBox.urlString
        outputView.string = ""
        spinner.startAnimation(nil)
        runButton.isEnabled = false
        statusLabel.stringValue = "正在执行诊断..."

        let account = selectedAccount() ?? AccountStore.shared.bestAccount(forRepoURL: rawURL)
        let svnPath = ConfigStore.shared.load().svnExecutablePath

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            self.append("=== MacSVN SSL & 连接诊断报告 ===\n", color: .systemCyan)
            self.append("时间: \(ISO8601DateFormatter().string(from: Date()))\n")
            self.append("SVN 路径: \(svnPath)\n")
            self.append("目标 URL: \(rawURL.isEmpty ? "(未填写，仅检测本地环境)" : UIHelpers.prettyURL(rawURL))\n\n")

            // 1. Check svn --version
            self.append("[1/4] 检查 svn 版本与链接库...\n", color: .systemYellow)
            let verRes = SVNService.shared.runSync(arguments: ["--version"])
            let verLines = verRes.stdout.components(separatedBy: "\n").prefix(6).joined(separator: "\n")
            self.append(verLines + "\n\n")

            // 2. Check OPENSSL_CONF compatibility file
            self.append("[2/4] 检查 OpenSSL 3.x 兼容性配置 (OPENSSL_CONF)...\n", color: .systemYellow)
            let confPath = SVNService.shared.ensureOpenSSLCompatConfig() ?? ""
            if !confPath.isEmpty, let confText = try? String(contentsOfFile: confPath, encoding: .utf8) {
                self.append("配置文件: \(confPath)\n\(confText)\n\n")
            } else {
                self.append("⚠️ 未能生成 OpenSSL 兼容配置文件\n\n", color: .systemOrange)
            }

            guard !rawURL.isEmpty, let parsed = URL(string: rawURL), let host = parsed.host else {
                self.append("[3/4] 跳过 TLS 握手与 svn info（请填写完整的 https://... 仓库 URL）。\n", color: .systemOrange)
                DispatchQueue.main.async {
                    self.spinner.stopAnimation(nil)
                    self.runButton.isEnabled = true
                    self.statusLabel.stringValue = "本地环境检查完成"
                }
                return
            }

            let port = parsed.port ?? (parsed.scheme?.lowercased() == "https" ? 443 : 80)

            // 3. openssl s_client probe (if https)
            if parsed.scheme?.lowercased() == "https" {
                self.append("[3/4] 执行 TLS 握手探测 (openssl s_client -connect \(host):\(port))...\n", color: .systemYellow)
                let opensslBin = ["/opt/homebrew/opt/openssl@3/bin/openssl", "/opt/homebrew/bin/openssl", "/usr/bin/openssl"]
                    .first { FileManager.default.isExecutableFile(atPath: $0) } ?? "/usr/bin/openssl"
                let probe = self.runExternal(
                    executable: opensslBin,
                    args: ["s_client", "-connect", "\(host):\(port)", "-servername", host, "-showcerts"],
                    stdinData: Data("Q\n".utf8),
                    envExtra: confPath.isEmpty ? [:] : ["OPENSSL_CONF": confPath]
                )
                let combined = (probe.stdout + "\n" + probe.stderr)
                    .components(separatedBy: "\n")
                    .filter { line in
                        line.contains("Protocol") || line.contains("Cipher") || line.contains("Verify return code")
                        || line.contains("subject=") || line.contains("issuer=") || line.contains("error:")
                        || line.contains("CONNECTED") || line.contains("Server public key")
                    }
                    .prefix(24)
                    .joined(separator: "\n")
                self.append((combined.isEmpty ? probe.stderr : combined) + "\n\n", color: probe.exitCode == 0 ? .systemGreen : .systemOrange)
            } else {
                self.append("[3/4] 非 HTTPS 协议，跳过 TLS 握手探测。\n\n")
            }

            // 4. Actual svn info with MacSVN's full compatibility flags
            self.append("[4/4] 执行 svn info 实测（含 OpenSSL 兼容与 Serf 防分块配置）...\n", color: .systemYellow)
            let authArgs = AccountStore.shared.authArguments(for: account)
            let infoRes = SVNService.shared.runSync(arguments: ["info", rawURL] + authArgs)
            if infoRes.exitCode == 0 {
                self.append("✅ 连接成功！\n\(infoRes.stdout)\n", color: .systemGreen)
                DispatchQueue.main.async {
                    self.statusLabel.stringValue = "诊断通过：SVN 连接正常"
                }
            } else {
                self.append("❌ svn info 失败（退出码 \(infoRes.exitCode)）:\n\(infoRes.stderr)\n\n", color: .systemRed)
                self.append("排查建议：\n", color: .systemCyan)
                self.append("1. 若出现 E120171 (SSL communication)，请检查上方 Protocol/Cipher 是否为 TLSv1.0/1.1 或弱密钥，或是否被本地代理/抓包工具拦截。\n")
                self.append("2. 在「账号管理」中勾选「信任自签名/异常 SSL 证书」，确保使用对应账号认证。\n")
                self.append("3. 若服务器仅支持 HTTP/1.0 或禁用 chunked，MacSVN 已自动附加 http-chunked-requests=no 与 http-bulk-updates=yes。\n")
                DispatchQueue.main.async {
                    self.statusLabel.stringValue = "诊断发现异常，请查看报告"
                }
            }

            DispatchQueue.main.async {
                self.spinner.stopAnimation(nil)
                self.runButton.isEnabled = true
            }
        }
    }

    private func runExternal(executable: String, args: [String], stdinData: Data? = nil, envExtra: [String: String] = [:]) -> (exitCode: Int32, stdout: String, stderr: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = args
        var env = ProcessInfo.processInfo.environment
        for (k, v) in envExtra { env[k] = v }
        proc.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        if let data = stdinData {
            let inPipe = Pipe()
            proc.standardInput = inPipe
            do {
                try proc.run()
                inPipe.fileHandleForWriting.write(data)
                try? inPipe.fileHandleForWriting.close()
            } catch {
                return (-1, "", error.localizedDescription)
            }
        } else {
            do { try proc.run() } catch { return (-1, "", error.localizedDescription) }
        }

        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (
            proc.terminationStatus,
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? ""
        )
    }

    @objc private func copyReport() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(outputView.string, forType: .string)
        statusLabel.stringValue = "已复制诊断报告到剪贴板"
    }

    @objc private func closeWin() {
        window?.close()
    }
}
