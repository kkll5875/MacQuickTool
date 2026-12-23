import AppKit
import CryptoKit
import Foundation

final class HashWindowController: NSWindowController, NSTextFieldDelegate {

    private struct FileHashResult {
        let path: String
        let fileName: String
        let isDirectory: Bool
        let sizeBytes: Int64
        let md5: String
        let sha1: String
        let sha256: String
        let errorMessage: String?
    }

    private let paths: [String]
    private var results: [FileHashResult?]
    private var selectedIndex: Int = 0
    private var isCancelled = false

    // UI Elements
    private let iconView = NSImageView()
    private let fileNameLabel = NSTextField(labelWithString: "")
    private let filePopup = NSPopUpButton()
    private let pathLabel = NSTextField(labelWithString: "")
    private let sizeLabel = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let statusLabel = NSTextField(labelWithString: "正在计算 Hash…")

    private let md5Field = NSTextField()
    private let sha1Field = NSTextField()
    private let sha256Field = NSTextField()
    private let copyMD5Button = NSButton(title: "复制", target: nil, action: nil)
    private let copySHA1Button = NSButton(title: "复制", target: nil, action: nil)
    private let copySHA256Button = NSButton(title: "复制", target: nil, action: nil)

    private let compareField = NSTextField()
    private let compareResultLabel = NSTextField(labelWithString: "")

    private let uppercaseCheckbox = NSButton(checkboxWithTitle: "大写显示", target: nil, action: nil)
    private let copyAllButton = NSButton(title: "复制全部", target: nil, action: nil)
    private let revealButton = NSButton(title: "在访达中显示", target: nil, action: nil)

    init(paths: [String]) {
        self.paths = paths
        self.results = Array(repeating: nil, count: paths.count)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 390),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "计算文件 Hash (MD5 / SHA-1 / SHA-256)"
        window.minSize = NSSize(width: 580, height: 370)
        window.center()
        super.init(window: window)

        setupUI()
        updateHeaderForSelection()
        startHashingAll()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        isCancelled = true
    }

    override func close() {
        isCancelled = true
        super.close()
    }

    // MARK: - UI Setup

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyUpOrDown

        fileNameLabel.translatesAutoresizingMaskIntoConstraints = false
        fileNameLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        fileNameLabel.lineBreakMode = .byTruncatingMiddle

        filePopup.translatesAutoresizingMaskIntoConstraints = false
        filePopup.target = self
        filePopup.action = #selector(fileSelectionChanged)
        for p in paths {
            filePopup.addItem(withTitle: URL(fileURLWithPath: p).lastPathComponent)
        }
        filePopup.isHidden = paths.count <= 1
        fileNameLabel.isHidden = paths.count > 1

        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.font = .systemFont(ofSize: 11)
        pathLabel.textColor = .secondaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        pathLabel.isSelectable = true

        sizeLabel.translatesAutoresizingMaskIntoConstraints = false
        sizeLabel.font = .systemFont(ofSize: 11)
        sizeLabel.textColor = .secondaryLabelColor

        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor

        // Hash rows container
        let hashBox = NSBox()
        hashBox.translatesAutoresizingMaskIntoConstraints = false
        hashBox.title = "哈希校验值"
        hashBox.titleFont = .systemFont(ofSize: 12, weight: .medium)

        let md5Row = makeHashRow(label: "MD5", field: md5Field, button: copyMD5Button, tag: 0)
        let sha1Row = makeHashRow(label: "SHA-1", field: sha1Field, button: copySHA1Button, tag: 1)
        let sha256Row = makeHashRow(label: "SHA-256", field: sha256Field, button: copySHA256Button, tag: 2)

        let hashStack = NSStackView(views: [md5Row, sha1Row, sha256Row])
        hashStack.translatesAutoresizingMaskIntoConstraints = false
        hashStack.orientation = .vertical
        hashStack.spacing = 10
        hashStack.alignment = .leading
        hashBox.contentView?.addSubview(hashStack)

        // Verify / Compare box
        let compareBox = NSBox()
        compareBox.translatesAutoresizingMaskIntoConstraints = false
        compareBox.title = "校验对比（自动识别 MD5 / SHA-1 / SHA-256，忽略大小写与空格）"
        compareBox.titleFont = .systemFont(ofSize: 12, weight: .medium)

        compareField.translatesAutoresizingMaskIntoConstraints = false
        compareField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        compareField.placeholderString = "粘贴官方或期望的 Hash 值即可自动比对…"
        compareField.delegate = self

        compareResultLabel.translatesAutoresizingMaskIntoConstraints = false
        compareResultLabel.font = .systemFont(ofSize: 12, weight: .medium)
        compareResultLabel.textColor = .secondaryLabelColor
        compareResultLabel.stringValue = "等待输入期望值…"

        let compareStack = NSStackView(views: [compareField, compareResultLabel])
        compareStack.translatesAutoresizingMaskIntoConstraints = false
        compareStack.orientation = .vertical
        compareStack.spacing = 6
        compareStack.alignment = .leading
        compareBox.contentView?.addSubview(compareStack)

        // Footer bar
        uppercaseCheckbox.translatesAutoresizingMaskIntoConstraints = false
        uppercaseCheckbox.target = self
        uppercaseCheckbox.action = #selector(uppercaseToggled)

        revealButton.translatesAutoresizingMaskIntoConstraints = false
        revealButton.bezelStyle = .rounded
        revealButton.target = self
        revealButton.action = #selector(revealInFinder)

        copyAllButton.translatesAutoresizingMaskIntoConstraints = false
        copyAllButton.bezelStyle = .rounded
        copyAllButton.target = self
        copyAllButton.action = #selector(copyAllAction)

        let closeButton = NSButton(title: "关闭", target: self, action: #selector(closeAction))
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.bezelStyle = .rounded
        closeButton.keyEquivalent = "\u{1b}"

        contentView.addSubview(iconView)
        contentView.addSubview(fileNameLabel)
        contentView.addSubview(filePopup)
        contentView.addSubview(pathLabel)
        contentView.addSubview(sizeLabel)
        contentView.addSubview(spinner)
        contentView.addSubview(statusLabel)
        contentView.addSubview(hashBox)
        contentView.addSubview(compareBox)
        contentView.addSubview(uppercaseCheckbox)
        contentView.addSubview(revealButton)
        contentView.addSubview(copyAllButton)
        contentView.addSubview(closeButton)

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            iconView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            iconView.widthAnchor.constraint(equalToConstant: 40),
            iconView.heightAnchor.constraint(equalToConstant: 40),

            fileNameLabel.topAnchor.constraint(equalTo: iconView.topAnchor, constant: 1),
            fileNameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            fileNameLabel.trailingAnchor.constraint(lessThanOrEqualTo: spinner.leadingAnchor, constant: -10),

            filePopup.topAnchor.constraint(equalTo: iconView.topAnchor, constant: -1),
            filePopup.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            filePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 240),
            filePopup.trailingAnchor.constraint(lessThanOrEqualTo: spinner.leadingAnchor, constant: -10),

            spinner.centerYAnchor.constraint(equalTo: iconView.centerYAnchor, constant: -8),
            spinner.trailingAnchor.constraint(equalTo: statusLabel.leadingAnchor, constant: -6),

            statusLabel.centerYAnchor.constraint(equalTo: spinner.centerYAnchor),
            statusLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),

            pathLabel.topAnchor.constraint(equalTo: iconView.topAnchor, constant: 24),
            pathLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            pathLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),

            sizeLabel.topAnchor.constraint(equalTo: pathLabel.bottomAnchor, constant: 3),
            sizeLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            sizeLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),

            hashBox.topAnchor.constraint(equalTo: sizeLabel.bottomAnchor, constant: 14),
            hashBox.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            hashBox.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),

            hashStack.topAnchor.constraint(equalTo: hashBox.contentView!.topAnchor, constant: 10),
            hashStack.leadingAnchor.constraint(equalTo: hashBox.contentView!.leadingAnchor, constant: 12),
            hashStack.trailingAnchor.constraint(equalTo: hashBox.contentView!.trailingAnchor, constant: -12),
            hashStack.bottomAnchor.constraint(equalTo: hashBox.contentView!.bottomAnchor, constant: -10),

            md5Row.widthAnchor.constraint(equalTo: hashStack.widthAnchor),
            sha1Row.widthAnchor.constraint(equalTo: hashStack.widthAnchor),
            sha256Row.widthAnchor.constraint(equalTo: hashStack.widthAnchor),

            compareBox.topAnchor.constraint(equalTo: hashBox.bottomAnchor, constant: 12),
            compareBox.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            compareBox.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),

            compareStack.topAnchor.constraint(equalTo: compareBox.contentView!.topAnchor, constant: 10),
            compareStack.leadingAnchor.constraint(equalTo: compareBox.contentView!.leadingAnchor, constant: 12),
            compareStack.trailingAnchor.constraint(equalTo: compareBox.contentView!.trailingAnchor, constant: -12),
            compareStack.bottomAnchor.constraint(equalTo: compareBox.contentView!.bottomAnchor, constant: -10),

            compareField.widthAnchor.constraint(equalTo: compareStack.widthAnchor),

            uppercaseCheckbox.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 18),
            uppercaseCheckbox.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),

            closeButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18),
            closeButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),
            closeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 76),

            copyAllButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -10),
            copyAllButton.bottomAnchor.constraint(equalTo: closeButton.bottomAnchor),

            revealButton.trailingAnchor.constraint(equalTo: copyAllButton.leadingAnchor, constant: -10),
            revealButton.bottomAnchor.constraint(equalTo: closeButton.bottomAnchor)
        ])
    }

    private func makeHashRow(label: String, field: NSTextField, button: NSButton, tag: Int) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: label)
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.alignment = .right

        field.translatesAutoresizingMaskIntoConstraints = false
        field.isEditable = false
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.stringValue = "计算中…"

        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .rounded
        button.controlSize = .regular
        button.tag = tag
        button.target = self
        button.action = #selector(copySingleHash(_:))
        button.isEnabled = false

        row.addSubview(title)
        row.addSubview(field)
        row.addSubview(button)

        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: row.leadingAnchor),
            title.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            title.widthAnchor.constraint(equalToConstant: 64),

            field.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 10),
            field.topAnchor.constraint(equalTo: row.topAnchor),
            field.bottomAnchor.constraint(equalTo: row.bottomAnchor),
            field.trailingAnchor.constraint(equalTo: button.leadingAnchor, constant: -8),

            button.trailingAnchor.constraint(equalTo: row.trailingAnchor),
            button.centerYAnchor.constraint(equalTo: row.centerYAnchor),
            button.widthAnchor.constraint(equalToConstant: 72)
        ])
        return row
    }

    // MARK: - Hashing

    private func startHashingAll() {
        spinner.startAnimation(nil)
        statusLabel.stringValue = paths.count > 1 ? "正在计算 (0/\(paths.count))…" : "正在计算 Hash…"

        let allPaths = paths
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let chunkSize = 1024 * 1024 // 1 MB streaming chunks
            for (idx, p) in allPaths.enumerated() {
                if self?.isCancelled == true { return }
                let result = Self.computeHashes(for: p, chunkSize: chunkSize, isCancelled: { self?.isCancelled ?? true })
                if self?.isCancelled == true { return }

                DispatchQueue.main.async {
                    guard let self = self, !self.isCancelled else { return }
                    self.results[idx] = result
                    let doneCount = self.results.compactMap { $0 }.count
                    if doneCount < allPaths.count {
                        self.statusLabel.stringValue = "正在计算 (\(doneCount)/\(allPaths.count))…"
                    } else {
                        self.spinner.stopAnimation(nil)
                        self.statusLabel.stringValue = "计算完成"
                    }
                    if idx == self.selectedIndex {
                        self.displayCurrentResult()
                    }
                }
            }
        }
    }

    private static func computeHashes(for path: String, chunkSize: Int, isCancelled: () -> Bool) -> FileHashResult {
        let name = URL(fileURLWithPath: path).lastPathComponent
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else {
            return FileHashResult(path: path, fileName: name, isDirectory: false, sizeBytes: 0, md5: "", sha1: "", sha256: "", errorMessage: "文件不存在")
        }
        if isDir.boolValue {
            return FileHashResult(path: path, fileName: name, isDirectory: true, sizeBytes: 0, md5: "", sha1: "", sha256: "", errorMessage: "文件夹不支持直接计算文件 Hash，请选择具体文件")
        }
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
            return FileHashResult(path: path, fileName: name, isDirectory: false, sizeBytes: 0, md5: "", sha1: "", sha256: "", errorMessage: "无法读取文件（请检查访问权限）")
        }
        defer { try? handle.close() }

        var md5Hasher = Insecure.MD5()
        var sha1Hasher = Insecure.SHA1()
        var sha256Hasher = SHA256()
        var totalBytes: Int64 = 0

        while !isCancelled() {
            let chunk = (try? handle.read(upToCount: chunkSize)) ?? Data()
            if chunk.isEmpty { break }
            totalBytes += Int64(chunk.count)
            md5Hasher.update(data: chunk)
            sha1Hasher.update(data: chunk)
            sha256Hasher.update(data: chunk)
        }

        if isCancelled() {
            return FileHashResult(path: path, fileName: name, isDirectory: false, sizeBytes: totalBytes, md5: "", sha1: "", sha256: "", errorMessage: "已取消")
        }

        let md5 = md5Hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let sha1 = sha1Hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let sha256 = sha256Hasher.finalize().map { String(format: "%02x", $0) }.joined()

        return FileHashResult(path: path, fileName: name, isDirectory: false, sizeBytes: totalBytes, md5: md5, sha1: sha1, sha256: sha256, errorMessage: nil)
    }

    // MARK: - Display & Compare

    private func formatHash(_ raw: String) -> String {
        uppercaseCheckbox.state == .on ? raw.uppercased() : raw.lowercased()
    }

    private func updateHeaderForSelection() {
        guard selectedIndex >= 0 && selectedIndex < paths.count else { return }
        let p = paths[selectedIndex]
        iconView.image = NSWorkspace.shared.icon(forFile: p)
        fileNameLabel.stringValue = URL(fileURLWithPath: p).lastPathComponent
        pathLabel.stringValue = p
        displayCurrentResult()
    }

    private func displayCurrentResult() {
        guard selectedIndex >= 0 && selectedIndex < results.count else { return }
        guard let res = results[selectedIndex] else {
            sizeLabel.stringValue = "大小：计算中…"
            md5Field.stringValue = "计算中…"
            sha1Field.stringValue = "计算中…"
            sha256Field.stringValue = "计算中…"
            copyMD5Button.isEnabled = false
            copySHA1Button.isEnabled = false
            copySHA256Button.isEnabled = false
            updateComparison()
            return
        }

        if let err = res.errorMessage {
            sizeLabel.stringValue = res.isDirectory ? "类型：文件夹" : "状态：\(err)"
            md5Field.stringValue = err
            sha1Field.stringValue = err
            sha256Field.stringValue = err
            copyMD5Button.isEnabled = false
            copySHA1Button.isEnabled = false
            copySHA256Button.isEnabled = false
        } else {
            let sizeStr = ByteCountFormatter.string(fromByteCount: res.sizeBytes, countStyle: .file)
            sizeLabel.stringValue = "大小：\(sizeStr)（\(res.sizeBytes) 字节）"
            md5Field.stringValue = formatHash(res.md5)
            sha1Field.stringValue = formatHash(res.sha1)
            sha256Field.stringValue = formatHash(res.sha256)
            copyMD5Button.isEnabled = true
            copySHA1Button.isEnabled = true
            copySHA256Button.isEnabled = true
        }
        updateComparison()
    }

    private func updateComparison() {
        let expected = compareField.stringValue
            .components(separatedBy: .whitespacesAndNewlines)
            .joined()
            .lowercased()

        if expected.isEmpty {
            compareResultLabel.textColor = .secondaryLabelColor
            compareResultLabel.stringValue = "等待输入期望值…"
            return
        }
        guard selectedIndex >= 0 && selectedIndex < results.count,
              let res = results[selectedIndex],
              res.errorMessage == nil else {
            compareResultLabel.textColor = .secondaryLabelColor
            compareResultLabel.stringValue = "等待文件 Hash 计算完成…"
            return
        }

        if expected == res.md5.lowercased() {
            compareResultLabel.textColor = .systemGreen
            compareResultLabel.stringValue = "✅ 校验通过：与 MD5 完全一致"
        } else if expected == res.sha1.lowercased() {
            compareResultLabel.textColor = .systemGreen
            compareResultLabel.stringValue = "✅ 校验通过：与 SHA-1 完全一致"
        } else if expected == res.sha256.lowercased() {
            compareResultLabel.textColor = .systemGreen
            compareResultLabel.stringValue = "✅ 校验通过：与 SHA-256 完全一致"
        } else {
            compareResultLabel.textColor = .systemRed
            compareResultLabel.stringValue = "❌ 不一致：与 MD5 / SHA-1 / SHA-256 均不匹配（已输入 \(expected.count) 位）"
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        updateComparison()
    }

    // MARK: - Actions

    @objc private func fileSelectionChanged() {
        selectedIndex = filePopup.indexOfSelectedItem
        updateHeaderForSelection()
    }

    @objc private func uppercaseToggled() {
        displayCurrentResult()
    }

    @objc private func copySingleHash(_ sender: NSButton) {
        guard selectedIndex >= 0 && selectedIndex < results.count,
              let res = results[selectedIndex],
              res.errorMessage == nil else { return }

        let value: String
        switch sender.tag {
        case 0: value = formatHash(res.md5)
        case 1: value = formatHash(res.sha1)
        default: value = formatHash(res.sha256)
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)

        let originalTitle = sender.title
        sender.title = "已复制 ✓"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak sender] in
            sender?.title = originalTitle
        }
    }

    @objc private func copyAllAction() {
        let validResults = results.compactMap { $0 }
        guard !validResults.isEmpty else { return }

        let blocks: [String] = validResults.map { res in
            if let err = res.errorMessage {
                return "文件: \(res.fileName)\n路径: \(res.path)\n状态: \(err)"
            }
            let sizeStr = ByteCountFormatter.string(fromByteCount: res.sizeBytes, countStyle: .file)
            return """
            文件: \(res.fileName)
            路径: \(res.path)
            大小: \(sizeStr) (\(res.sizeBytes) 字节)
            MD5:     \(formatHash(res.md5))
            SHA-1:   \(formatHash(res.sha1))
            SHA-256: \(formatHash(res.sha256))
            """
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(blocks.joined(separator: "\n\n"), forType: .string)

        let originalTitle = copyAllButton.title
        copyAllButton.title = "已复制 ✓"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            self?.copyAllButton.title = originalTitle
        }
    }

    @objc private func revealInFinder() {
        guard selectedIndex >= 0 && selectedIndex < paths.count else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: paths[selectedIndex])])
    }

    @objc private func closeAction() {
        close()
    }
}
