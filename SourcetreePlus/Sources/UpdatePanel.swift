import AppKit

final class UpdatePanel: NSPanel {
    private(set) var repository: URL?
    var onClick: ((ActionRule) -> Void)?
    private var visibleRules: [ActionRule] = []
    private var buttons: [ToolbarButton] = []
    private var overflow: [ActionRule] = []
    private var availableWidth: CGFloat = 0

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        isReleasedWhenClosed = false
        contentView = ToolbarGroup()
    }

    func show(_ target: RepositoryTarget?, rules: [ActionRule]) {
        guard let target, !rules.isEmpty else {
            repository = nil
            if isVisible { orderOut(nil) }
            return
        }
        repository = target.directory
        let space = target.frame
        if visibleRules != rules || availableWidth != space.width {
            visibleRules = rules
            availableWidth = space.width
            buttons.forEach { $0.removeFromSuperview() }
            buttons = []
            overflow = []
            var remaining = space.width
            for (index, rule) in rules.enumerated() {
                let reserve: CGFloat = index < rules.count - 1 ? 40 : 0
                let width = ToolbarButton.width(for: rule.title)
                if width + reserve > remaining {
                    overflow = Array(rules[index...])
                    buttons.append(ToolbarButton(rule: nil))
                    break
                }
                buttons.append(ToolbarButton(rule: rule))
                remaining -= width
            }
            contentView?.needsDisplay = true
            for button in buttons {
                button.target = self
                button.action = #selector(didClick(_:))
                contentView?.addSubview(button)
            }
        }
        let width = buttons.reduce(CGFloat.zero) { $0 + $1.frame.width }
        let rect = CGRect(x: space.maxX - width, y: space.minY, width: width, height: space.height)
        if frame != rect { setFrame(rect, display: true) }
        var x: CGFloat = 0
        for button in buttons {
            button.frame = CGRect(x: x, y: 0, width: button.frame.width, height: space.height)
            button.updateTooltip(for: target.directory)
            x += button.frame.width
        }
        if !isVisible { orderFrontRegardless() }
    }

    @objc private func didClick(_ sender: ToolbarButton) {
        if let rule = sender.rule {
            onClick?(rule)
            return
        }
        let menu = NSMenu()
        for rule in overflow {
            let item = menu.addItem(withTitle: rule.title, action: #selector(choose(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = rule
            item.image = rule.icon
            item.image?.size = NSSize(width: 16, height: 16)
            item.toolTip = rule.command
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    @objc private func choose(_ item: NSMenuItem) {
        if let rule = item.representedObject as? ActionRule { onClick?(rule) }
    }
}

private final class ToolbarGroup: NSView {
    override func draw(_ dirtyRect: NSRect) {
        // Sourcetree 的浅色工具栏不一定跟随系统外观，用同一套底色与文字色保证对比度。
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 2.5), xRadius: 9, yRadius: 9)
        NSColor(srgbRed: 0.89, green: 0.925, blue: 0.965, alpha: 1).setFill()
        path.fill()
        NSColor(srgbRed: 0.73, green: 0.8, blue: 0.88, alpha: 1).setStroke()
        path.stroke()
        NSColor(srgbRed: 0.7, green: 0.77, blue: 0.85, alpha: 0.72).setFill()
        for item in subviews.dropFirst() {
            NSRect(x: item.frame.minX, y: 11, width: 0.5, height: bounds.height - 22).fill()
        }
    }
}

private final class ToolbarButton: NSButton {
    let rule: ActionRule?
    private let glyph = NSImageView()
    private var hovering = false
    private static let labelFont = NSFont.systemFont(ofSize: 11)

    static func width(for text: String) -> CGFloat {
        let measured = (text as NSString).size(withAttributes: [.font: labelFont]).width
        return min(116, max(40, ceil(measured) + 18))
    }

    init(rule: ActionRule?) {
        self.rule = rule
        let name = rule?.title ?? "更多"
        super.init(frame: CGRect(x: 0, y: 0, width: rule == nil ? 40 : Self.width(for: name), height: 52))
        isBordered = false
        setButtonType(.momentaryPushIn)
        title = name
        setAccessibilityLabel(name)
        glyph.imageScaling = .scaleProportionallyUpOrDown
        glyph.setAccessibilityElement(false)
        addSubview(glyph)
        glyph.image = rule?.icon ?? NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
        if glyph.image?.isTemplate == true {
            glyph.contentTintColor = NSColor(srgbRed: 0.095, green: 0.37, blue: 0.76, alpha: 1)
            glyph.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil))
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    override func layout() {
        super.layout()
        let midY = bounds.height >= 40 ? bounds.height - 31 : bounds.midY
        glyph.frame = CGRect(x: bounds.midX - 8, y: midY - 8, width: 16, height: 16)
    }

    func updateTooltip(for repository: URL) {
        let tip = rule.map { "\($0.title) · \($0.opensTerminal ? "新终端" : "后台")\n\(repository.path)\n\($0.command)" } ?? "更多按钮"
        if toolTip != tip { toolTip = tip }
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHighlighted || hovering {
            NSColor(srgbRed: 0.15, green: 0.39, blue: 0.75, alpha: isHighlighted ? 0.16 : 0.085).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 4), xRadius: 6, yRadius: 6).fill()
        }
        guard bounds.height >= 40 else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let color = NSColor(srgbRed: 0.32, green: 0.37, blue: 0.44, alpha: 1)
        (title as NSString).draw(in: CGRect(x: 4, y: bounds.height - 18, width: bounds.width - 8, height: 16),
                                 withAttributes: [.font: Self.labelFont, .foregroundColor: color, .paragraphStyle: paragraph])
    }
}
