import AppKit
import ApplicationServices

@main @MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private let source = SourcetreeWindow()
    private let actions = ActionStore()
    private var statusWindow: StatusWindow?
    private let panel = UpdatePanel()
    private let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let dockDefaults = UserDefaults(suiteName: "com.apple.dock")
    private var heartbeat: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: {
               $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && !$0.isTerminated
           }) {
            NSApp.terminate(nil)
            return
        }
        // 授权前后保持菜单栏入口一致。
        Self.configureIcon(on: status)
        let menu = NSMenu()
        menu.addItem(withTitle: "管理工具栏按钮…", action: #selector(showStatus), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出 Sourcetree Plus", action: #selector(quit), keyEquivalent: "q").target = self
        status.menu = menu
        source.onChange = { [weak self] in self?.refresh() }
        panel.onClick = { [weak self] rule in self?.start(rule) }
        // AppKit 手动启动的应用需要提供编辑菜单，编辑命令时才能正常使用剪贴板快捷键。
        let bar = NSMenu()
        let application = NSMenu(title: "Sourcetree Plus")
        application.addItem(withTitle: "退出 Sourcetree Plus", action: #selector(quit), keyEquivalent: "q").target = self
        bar.addItem(withTitle: "Sourcetree Plus", action: nil, keyEquivalent: "").submenu = application
        let edit = NSMenu(title: "编辑")
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        bar.addItem(withTitle: "编辑", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = bar
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
                     NSWorkspace.didHideApplicationNotification] {
            center.addObserver(self, selector: #selector(refresh), name: name, object: nil)
        }
        // 授权变更和部分标签页切换不一定产生窗口通知。
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncDockMode()
                self?.refresh()
            }
        }
        syncDockMode()
        if AXIsProcessTrusted(), !actions.rules.isEmpty {
            refresh()
        } else {
            showStatus()
        }
    }

    static func configureIcon(on item: NSStatusItem) {
        guard let button = item.button else { return }
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            let path = NSBezierPath()
            path.lineWidth = 1.55
            path.lineCapStyle = .round
            path.move(to: NSPoint(x: 4, y: 5))
            path.line(to: NSPoint(x: 4, y: 13))
            path.move(to: NSPoint(x: 4, y: 6))
            path.curve(to: NSPoint(x: 13, y: 13), controlPoint1: NSPoint(x: 4, y: 11),
                       controlPoint2: NSPoint(x: 13, y: 8))
            for center in [NSPoint(x: 4, y: 3), NSPoint(x: 4, y: 15), NSPoint(x: 13, y: 15)] {
                path.appendOval(in: NSRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4))
            }
            path.move(to: NSPoint(x: 10.5, y: 4))
            path.line(to: NSPoint(x: 16.5, y: 4))
            path.move(to: NSPoint(x: 13.5, y: 1))
            path.line(to: NSPoint(x: 13.5, y: 7))
            path.stroke()
            return true
        }
        image.isTemplate = true
        button.imagePosition = .imageOnly
        button.image = image
        button.setAccessibilityLabel("Sourcetree Plus")
        item.isVisible = true
    }

    static func dockMode(for tiles: [[String: Any]]) -> NSApplication.ActivationPolicy {
        let pinned = tiles.contains { tile in
            guard let data = tile["tile-data"] as? [String: Any] else { return false }
            return data["bundle-identifier"] as? String == "com.tt.tools.SourcetreePlus"
        }
        return pinned ? .regular : .accessory
    }

    private func syncDockMode() {
        let tiles = dockDefaults?.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
        let mode = Self.dockMode(for: tiles)
        if NSApp.activationPolicy() != mode { NSApp.setActivationPolicy(mode) }
    }

    @objc private func showStatus() {
        if statusWindow == nil { statusWindow = StatusWindow(actions: actions) }
        refresh()
        statusWindow?.makeKeyAndOrderFront(nil)
        if #available(macOS 14, *) {
            NSApp.activate()
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showStatus()
        return false
    }

    @objc private func refresh() {
        let trusted = AXIsProcessTrusted()
        statusWindow?.update(trusted: trusted)
        status.button?.toolTip = trusted ? "Sourcetree Plus" : "Sourcetree Plus 需要辅助功能权限"
        let target = trusted && !actions.rules.isEmpty ? source.currentTarget() : nil
        panel.show(target, rules: actions.rules)
    }

    private func start(_ rule: ActionRule) {
        // 点击时再核对工作副本，避免切换仓库时运行旧按钮。
        guard actions.rules.contains(rule), let current = source.currentTarget(),
              current.directory == panel.repository else {
            refresh()
            return
        }
        try? CommandRunner(in: current.directory, rule: rule).start()
    }

    @objc private func quit() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        heartbeat?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        source.stop()
    }
}
