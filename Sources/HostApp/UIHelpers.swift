import AppKit

/// Reusable 3-line wrapping & scrollable text box for entering or displaying long SVN URLs.
final class SVNURLTextBox: NSScrollView, NSTextViewDelegate {
    let textView = NSTextView()
    var onSubmit: (() -> Void)?
    var onChange: ((String) -> Void)?

    /// Auto Layout initializer (for windows / NSStackView)
    init(
        editable: Bool = true,
        height: CGFloat = 66,
        onSubmit: (() -> Void)? = nil,
        onChange: ((String) -> Void)? = nil
    ) {
        self.onSubmit = onSubmit
        self.onChange = onChange
        super.init(frame: .zero)
        self.translatesAutoresizingMaskIntoConstraints = false
        configure(editable: editable)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height)
        ])
    }

    /// Frame-based initializer (for NSAlert accessoryView)
    init(
        frame: NSRect,
        editable: Bool = true,
        onSubmit: (() -> Void)? = nil,
        onChange: ((String) -> Void)? = nil
    ) {
        self.onSubmit = onSubmit
        self.onChange = onChange
        super.init(frame: frame)
        configure(editable: editable)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func configure(editable: Bool) {
        hasVerticalScroller = true
        hasHorizontalScroller = false
        autohidesScrollers = true
        borderType = .bezelBorder

        textView.isEditable = editable
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.font = .systemFont(ofSize: editable ? 13 : 12)
        textView.textColor = .labelColor
        textView.drawsBackground = true
        textView.backgroundColor = editable ? .textBackgroundColor : .controlBackgroundColor
        textView.textContainerInset = NSSize(width: 4, height: 5)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.lineBreakMode = .byCharWrapping
        textView.delegate = self

        documentView = textView
    }

    /// Cleaned single-line URL string (strips accidental line breaks from pasting).
    var urlString: String {
        get {
            textView.string
                .replacingOccurrences(of: "\r", with: "")
                .replacingOccurrences(of: "\n", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        set {
            textView.string = newValue
            toolTip = newValue
        }
    }

    /// Raw display text (for read-only URL display with revision suffixes, etc.).
    var displayText: String {
        get { textView.string }
        set {
            textView.string = newValue
            toolTip = newValue
        }
    }

    func textDidChange(_ notification: Notification) {
        onChange?(urlString)
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertTab(_:)) {
            window?.selectNextKeyView(textView)
            return true
        }
        if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
            window?.selectPreviousKeyView(textView)
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)), let submit = onSubmit {
            submit()
            return true
        }
        return false
    }
}

enum UIHelpers {
    /// Creates a single-line label that truncates in the middle and NEVER forces its parent window to widen.
    static func makeTruncatingLabel(
        _ text: String = "",
        font: NSFont? = nil,
        color: NSColor? = nil
    ) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.lineBreakMode = .byTruncatingMiddle
        label.usesSingleLineMode = true
        label.cell?.truncatesLastVisibleLine = true
        label.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        if let font = font { label.font = font }
        if let color = color { label.textColor = color }
        label.toolTip = text
        return label
    }

    static func configureTruncating(_ label: NSTextField) {
        label.lineBreakMode = .byTruncatingMiddle
        label.usesSingleLineMode = true
        label.cell?.truncatesLastVisibleLine = true
        label.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
    }

    static func prettyURL(_ raw: String) -> String {
        raw.removingPercentEncoding ?? raw
    }

    static func fitAndCenter(_ window: NSWindow, width: CGFloat, height: CGFloat) {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let clampedW = min(width, max(window.minSize.width, visible.width - 80))
        let clampedH = min(height, max(window.minSize.height, visible.height - 80))
        window.setContentSize(NSSize(width: clampedW, height: clampedH))
        window.maxSize = NSSize(width: visible.width, height: visible.height)
        window.center()
    }
}
