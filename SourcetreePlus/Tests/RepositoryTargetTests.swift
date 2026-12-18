import AppKit
import XCTest
@testable import SourcetreePlus

final class RepositoryTargetTests: XCTestCase {
    func testRepositoryIsTakenFromDocumentOrIdentifier() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for folder in ["副本 A/TT-iOS", "副本 B/TT-iOS"] {
            let directory = root.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let id = "repo:" + directory.path
            XCTAssertNil(RepositoryTarget.repository(document: directory, identifier: id))
            // worktree 的 .git 可以是文件。
            try Data().write(to: directory.appendingPathComponent(".git"))
            XCTAssertEqual(RepositoryTarget.repository(document: directory, identifier: nil)?.path, directory.path)
            XCTAssertEqual(RepositoryTarget.repository(document: nil, identifier: id)?.path, directory.path)
        }
    }

    func testInvalidWindowCannotSupplyARepository() {
        XCTAssertNil(RepositoryTarget.repository(document: nil, identifier: "TT-iOS (Git)"))
        XCTAssertNil(RepositoryTarget.repository(document: URL(string: "https://example.org/"), identifier: nil))
        XCTAssertNil(RepositoryTarget.repository(document: nil, identifier: nil))
    }

    func testButtonSitsLeftOfFirstActionOnSecondaryScreen() throws {
        let frame = try XCTUnwrap(RepositoryTarget.availableFrame(
            window: CGRect(x: -1500, y: -200, width: 1400, height: 800),
            title: CGRect(x: -1400, y: -185, width: 90, height: 18), titleText: "TT-iOS (Git)",
            firstButton: CGRect(x: -800, y: -195, width: 40, height: 42), primaryTop: 1000))
        XCTAssertEqual(frame.maxX, -816)
        XCTAssertEqual(frame.midY, 1174)
    }

    func testTitleContainerMaySpanAllFreeToolbarSpace() throws {
        // Sourcetree 4.2.21 的 AX 标题容器包含标题和提交按钮之间的全部空白。
        let frame = try XCTUnwrap(RepositoryTarget.availableFrame(
            window: CGRect(x: 78, y: 133, width: 1744, height: 799),
            title: CGRect(x: 165, y: 133, width: 1051.5, height: 52), titleText: "TT-iOS (Git)",
            firstButton: CGRect(x: 1216.5, y: 133, width: 40, height: 52), primaryTop: 1080))
        XCTAssertEqual(frame.maxX, 1200.5)
        XCTAssertEqual(frame.minY, 895)
        XCTAssertGreaterThan(frame.width, 850)
        XCTAssertEqual(frame.height, 52)
    }

    func testNarrowWindowLeavesNativeButtonsAndTitleAccessible() {
        XCTAssertNil(RepositoryTarget.availableFrame(
            window: CGRect(x: 0, y: 0, width: 720, height: 600),
            title: CGRect(x: 100, y: 5, width: 160, height: 20), titleText: "TT-iOS-MR (Git)",
            firstButton: CGRect(x: 300, y: 6, width: 40, height: 42), primaryTop: 900))
    }
}

@MainActor
final class UpdatePanelTests: XCTestCase {
    func testPanelKeepsActionIconsAndAllowsIndependentClicks() throws {
        let panel = UpdatePanel()
        defer { panel.orderOut(nil) }
        let rule = ActionRule(title: "测试", command: "pwd")
        let other = ActionRule(title: "构建", command: "make", opensTerminal: false)
        let first = RepositoryTarget(directory: URL(fileURLWithPath: "/tmp/TT-iOS-A"),
                                     frame: CGRect(x: 420, y: 600, width: 200, height: 52))
        let second = RepositoryTarget(directory: URL(fileURLWithPath: "/tmp/TT-iOS-B"),
                                      frame: CGRect(x: 640, y: 400, width: 140, height: 52))
        var clicks: [UUID] = []
        panel.onClick = { clicks.append($0.id) }
        panel.show(first, rules: [])
        XCTAssertFalse(panel.isVisible)
        panel.show(first, rules: [rule, other])
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.frame.maxX, first.frame.maxX)
        XCTAssertEqual(panel.frame.width, 80)
        let buttons = try XCTUnwrap(panel.contentView?.subviews as? [NSButton])
        XCTAssertEqual(buttons.map(\.title), ["测试", "构建"])
        let button = try XCTUnwrap(buttons.first)
        XCTAssertEqual(button.bounds.size, CGSize(width: 40, height: 52))
        XCTAssertTrue(button.toolTip?.contains(first.directory.path) == true)
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        let glyph = try XCTUnwrap(button.subviews.compactMap { $0 as? NSImageView }.first)
        let icon = try XCTUnwrap(glyph.image)
        button.performClick(nil)
        panel.show(first, rules: [rule, other])
        XCTAssertTrue(buttons.allSatisfy { $0.isEnabled })
        XCTAssertTrue(icon === glyph.image)
        XCTAssertFalse(button.subviews.contains { $0 is NSProgressIndicator })
        button.performClick(nil)
        panel.show(second, rules: [rule, other])
        XCTAssertEqual(panel.frame.maxX, second.frame.maxX)
        XCTAssertEqual(panel.repository, second.directory)
        let action = try XCTUnwrap(panel.contentView?.subviews.last as? NSButton)
        XCTAssertTrue(action.isEnabled)
        XCTAssertTrue(action.toolTip?.contains(second.directory.path) == true)
        action.performClick(nil)
        XCTAssertEqual(clicks, [rule.id, rule.id, other.id])
        panel.show(second, rules: [])
        XCTAssertFalse(panel.isVisible)
        XCTAssertNil(panel.repository)
    }

    func testOverflowDoesNotBlockTheTitleOrNativeButtons() throws {
        let panel = UpdatePanel()
        defer { panel.orderOut(nil) }
        let target = RepositoryTarget(directory: URL(fileURLWithPath: "/tmp/TT"),
                                      frame: CGRect(x: 420, y: 600, width: 90, height: 52))
        let rules = ["构建", "运行", "检查"].map { ActionRule(title: $0, command: "pwd") }
        panel.show(target, rules: rules)
        XCTAssertTrue(target.frame.contains(panel.frame))
        let buttons = try XCTUnwrap(panel.contentView?.subviews as? [NSButton])
        XCTAssertEqual(buttons.map(\.title), ["构建", "更多"])
    }
}

@MainActor
final class StatusWindowTests: XCTestCase {
    func testStatusWindowStaysCompactAfterLayout() async throws {
        let window = StatusWindow(actions: ActionStore(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        defer { window.close() }
        window.makeKeyAndOrderFront(nil)
        for trusted in [false, true, false] {
            window.update(trusted: trusted)
            await Task.yield()
            window.layoutIfNeeded()
            let view = try XCTUnwrap(window.contentView)
            view.layoutSubtreeIfNeeded()
            XCTAssertEqual(view.bounds.width, 560, accuracy: 1)
            XCTAssertEqual(view.bounds.height, 420, accuracy: 1, "权限窗口不应被 SwiftUI 撑高")
            let screen = try XCTUnwrap(window.screen)
            XCTAssertTrue(screen.visibleFrame.contains(window.frame), "底部操作区应在屏幕内")
        }
    }

    func testMenuBarAppCanReopenStatusWithoutDockIcon() throws {
        XCTAssertEqual(NSApp.activationPolicy(), .accessory)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "LSUIElement") as? Bool, true)
        let window = StatusWindow(actions: ActionStore(url: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        defer { window.close() }
        window.update(trusted: false)
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.isVisible)
        XCTAssertFalse(window.isReleasedWhenClosed)
        let view = try XCTUnwrap(window.contentView)
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.bounds.width >= 450)
        window.close()
        XCTAssertFalse(window.isVisible)
        window.update(trusted: true)
        window.makeKeyAndOrderFront(nil)
        XCTAssertTrue(window.isVisible)
    }

    func testResetOnlyTargetsThisAppsAccessibilityEntry() {
        XCTAssertNil(StatusModel.resetArguments(for: nil))
        XCTAssertNil(StatusModel.resetArguments(for: ""))
        XCTAssertNil(StatusModel.resetArguments(for: "com.torusknot.SourceTreeNotMAS"))
        XCTAssertEqual(StatusModel.resetArguments(for: "com.tt.tools.SourcetreePlus"),
                       ["reset", "Accessibility", "com.tt.tools.SourcetreePlus"])
    }
}

@MainActor
final class AppearanceTests: XCTestCase {
    func testPinningOnlyPlusEnablesDockPresence() {
        let sourcetree = ["tile-data": ["bundle-identifier": "com.torusknot.SourceTreeNotMAS"]]
        let plus = ["tile-data": ["bundle-identifier": "com.tt.tools.SourcetreePlus"]]
        XCTAssertEqual(AppDelegate.dockMode(for: []), .accessory)
        XCTAssertEqual(AppDelegate.dockMode(for: [sourcetree]), .accessory)
        XCTAssertEqual(AppDelegate.dockMode(for: [sourcetree, plus]), .regular)
    }

    func testMenuBarItemSurvivesSwitchingDockPresence() throws {
        let original = NSApp.activationPolicy()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer {
            NSStatusBar.system.removeStatusItem(item)
            NSApp.setActivationPolicy(original)
        }
        AppDelegate.configureIcon(on: item)
        let icon = try XCTUnwrap(item.button?.image)
        for policy in [NSApplication.ActivationPolicy.regular, .accessory] {
            XCTAssertTrue(NSApp.setActivationPolicy(policy))
            XCTAssertEqual(NSApp.activationPolicy(), policy)
            XCTAssertTrue(item.isVisible)
            XCTAssertTrue(item.button?.image === icon)
        }
    }

    func testMenuBarIconHasImageAndWidthWithoutText() throws {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        defer { NSStatusBar.system.removeStatusItem(item) }
        AppDelegate.configureIcon(on: item)
        let button = try XCTUnwrap(item.button)
        XCTAssertTrue(item.isVisible)
        XCTAssertEqual(button.imagePosition, .imageOnly)
        XCTAssertEqual(button.title, "")
        XCTAssertEqual(button.image?.size, NSSize(width: 18, height: 18))
        XCTAssertTrue(button.image?.isTemplate == true)
        XCTAssertNotNil(button.image?.tiffRepresentation)
    }
}
