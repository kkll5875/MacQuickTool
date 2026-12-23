import AppKit

final class DiffWindowController: NSWindowController {
    private let textView = NSTextView()
    private let statsLabel = NSTextField(labelWithString: "正在计算差异…")
    private var rawDiff: String = ""
    private var loader: (() -> String)!

    init(paths: [String], workingDirectory: String?) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        let titleName = paths.count == 1 ? URL(fileURLWithPath: paths[0]).lastPathComponent : "\(paths.count) 项"
        window.title = "SVN 差异对比 (Diff) - \(titleName)"
        window.minSize = NSSize(width: 560, height: 380)
        super.init(window: window)
        self.loader = { SVNService.shared.fetchDiff(for: paths, workingDirectory: workingDirectory) }
        setupUI()
        window.center()
        reloadDiff()
    }

    init(revision: String, targetPath: String, account: SVNAccount?) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 840, height: 600),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SVN 版本差异 (Diff r\(revision)) - \(URL(fileURLWithPath: targetPath).lastPathComponent)"
        window.minSize = NSSize(width: 560, height: 380)
        super.init(window: window)
        self.loader = { SVNService.shared.fetchRevisionDiff(for: targetPath, revision: revision, account: account) }
        setupUI()
        window.center()
        reloadDiff()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }

        let root = NSStackView()
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 8
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12)
        ])

        let header = NSStackView()
        header.orientation = .horizontal
        header.spacing = 8
        statsLabel.font = .monospacedSystemFont(ofSize: 12, weight: .medium)
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let copyBtn = NSButton(title: "复制差异", target: self, action: #selector(copyDiff))
        let refreshBtn = NSButton(title: "刷新", target: self, action: #selector(reloadDiff))
        copyBtn.bezelStyle = .rounded
        refreshBtn.bezelStyle = .rounded

        header.addArrangedSubview(statsLabel)
        header.addArrangedSubview(spacer)
        header.addArrangedSubview(copyBtn)
        header.addArrangedSubview(refreshBtn)
        root.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true

        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.borderType = .bezelBorder
        textView.isEditable = false
        textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 10, height: 10)
        scroll.documentView = textView
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
    }

    @objc private func reloadDiff() {
        statsLabel.stringValue = "正在计算差异…"
        textView.string = "正在加载…"
        let fetch = loader!
        DispatchQueue.global(qos: .userInitiated).async {
            let diff = fetch()
            var added = 0
            var removed = 0
            for line in diff.components(separatedBy: "\n") {
                if line.hasPrefix("+") && !line.hasPrefix("+++") { added += 1 }
                else if line.hasPrefix("-") && !line.hasPrefix("---") { removed += 1 }
            }
            DispatchQueue.main.async {
                self.rawDiff = diff
                if diff.isEmpty {
                    self.statsLabel.stringValue = "无文本差异"
                    self.textView.string = "没有检测到文本差异。"
                } else {
                    self.statsLabel.stringValue = "新增 +\(added) 行   删除 -\(removed) 行"
                    self.textView.textStorage?.setAttributedString(Self.colorize(diff: diff))
                }
            }
        }
    }

    @objc private func copyDiff() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(rawDiff, forType: .string)
    }

    static func colorize(diff: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let baseFont = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let lines = diff.components(separatedBy: "\n")

        for (index, line) in lines.enumerated() {
            let fullLine = index < lines.count - 1 ? line + "\n" : line
            let fg: NSColor
            let bg: NSColor

            if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("Index:") || line.hasPrefix("===") {
                fg = .secondaryLabelColor
                bg = .clear
            } else if line.hasPrefix("@@") {
                fg = .systemBlue
                bg = NSColor.systemBlue.withAlphaComponent(0.08)
            } else if line.hasPrefix("+") {
                fg = .systemGreen
                bg = NSColor.systemGreen.withAlphaComponent(0.10)
            } else if line.hasPrefix("-") {
                fg = .systemRed
                bg = NSColor.systemRed.withAlphaComponent(0.10)
            } else {
                fg = .labelColor
                bg = .clear
            }

            let attrs: [NSAttributedString.Key: Any] = [
                .font: baseFont,
                .foregroundColor: fg,
                .backgroundColor: bg
            ]
            result.append(NSAttributedString(string: fullLine, attributes: attrs))
        }
        return result
    }
}

final class InfoTextWindowController: NSWindowController {
    init(title: String, content: String) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 420),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        super.init(window: window)

        if let contentView = window.contentView {
            let scroll = NSScrollView(frame: contentView.bounds)
            scroll.autoresizingMask = [.width, .height]
            scroll.hasVerticalScroller = true
            let textView = NSTextView(frame: contentView.bounds)
            textView.isEditable = false
            textView.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            textView.textContainerInset = NSSize(width: 12, height: 12)
            textView.string = content
            scroll.documentView = textView
            contentView.addSubview(scroll)
        }
        window.center()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
