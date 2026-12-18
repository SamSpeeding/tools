import XCTest
import AppKit
@testable import SourcetreePlus

final class CommandRunnerTests: XCTestCase {
    func testTerminalIsTheSystemApplication() throws {
        let terminal = try XCTUnwrap(CommandRunner.terminalURL)
        XCTAssertEqual(Bundle(url: terminal)?.bundleIdentifier, "com.apple.Terminal")
    }

    func testTerminalRunsOnceAtQuotedGitRootAndRemovesItsLauncher() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("项目 'A' & $HOME; B")
        try FileManager.default.createDirectory(at: directory.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let rule = ActionRule(title: "测试", command: #"""
        print -r -- 'arg --flag "value"' >> output
        print -r -- 'stderr example' >&2
        exit 23
        """#)
        let script = try CommandRunner(in: directory, rule: rule).makeTerminalScript()
        defer { try? FileManager.default.removeItem(at: script) }
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: script.path))
        let proc = Process()
        proc.executableURL = script
        proc.environment = ProcessInfo.processInfo.environment.merging(["ZDOTDIR": root.path]) { _, new in new }
        proc.standardInput = FileHandle.nullDevice
        let console = Pipe()
        proc.standardOutput = console
        proc.standardError = console
        try proc.run()
        proc.waitUntilExit()
        let printed = String(decoding: console.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertFalse(printed.contains("退出码"))
        XCTAssertTrue(printed.contains("stderr example"), printed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: script.path))
        XCTAssertEqual(try String(contentsOf: directory.appendingPathComponent("output"), encoding: .utf8),
                       "arg --flag \"value\"\n")
    }

    func testBackgroundIsSilentAndRunsOnceAtGitRoot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: directory.appendingPathComponent(".git"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let rule = ActionRule(title: "后台检查", command: #"""
        [[ -t 0 || -t 1 || -t 2 ]] && exit 44
        print 'first message' && print 'second message' >&2
        print -r -- 'test --flag "value"' >> output
        exit 17
        """#, opensTerminal: false)
        try CommandRunner(in: directory, rule: rule).start()
        let result = directory.appendingPathComponent("output")
        let deadline = Date().addingTimeInterval(8)
        while !FileManager.default.fileExists(atPath: result.path) && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.025)
        }
        XCTAssertEqual(try String(contentsOf: result, encoding: .utf8), "test --flag \"value\"\n")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), [".git", "output"])
    }

    func testNoFallbackToAnotherDirectory() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        XCTAssertThrowsError(try CommandRunner(in: root, rule: ActionRule(title: "检查", command: "pwd")))
    }
}

@MainActor
final class ActionStoreTests: XCTestCase {
    func testNoPresetsAndNoDefaultsAfterRemovingLastButton() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("actions.json")
        let store = ActionStore(url: url)
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(store.rules.isEmpty)
        XCTAssertFalse(store.save(ActionRule(title: " ", command: "pwd")))
        XCTAssertFalse(store.save(ActionRule(title: "检查", command: "  \n")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        var rule = ActionRule(title: "测试", command: "pwd")
        let other = ActionRule(title: "状态", command: "git status", opensTerminal: false, symbol: "hammer")
        XCTAssertTrue(store.save(rule))
        XCTAssertTrue(store.save(other))
        rule.command = "git branch"
        rule.title = "分支"
        XCTAssertTrue(store.save(rule))
        store.move(other, by: -1)
        XCTAssertEqual(ActionStore(url: url).rules, [other, rule])
        store.remove(rule)
        store.remove(other)
        XCTAssertTrue(ActionStore(url: url).rules.isEmpty)
    }

    func testImportedIconSurvivesDeletingOriginalAndRelaunch() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("actions.json")
        let original = root.appendingPathComponent("image.png")
        let image = try XCTUnwrap(NSApp.applicationIconImage.tiffRepresentation)
        let png = try XCTUnwrap(NSBitmapImageRep(data: image)?.representation(using: .png, properties: [:]))
        try png.write(to: original)
        let rule = ActionRule(title: "按钮", command: "pwd", iconPNG: try ActionRule.importIcon(from: original))
        XCTAssertTrue(ActionStore(url: url).save(rule))
        try FileManager.default.removeItem(at: original)
        let restored = try XCTUnwrap(ActionStore(url: url).rules.first)
        XCTAssertEqual(restored, rule)
        let bytes = try XCTUnwrap(restored.iconPNG)
        XCTAssertNotNil(NSImage(data: bytes))
        XCTAssertNotNil(restored.icon)
        XCTAssertThrowsError(try ActionRule.importIcon(from: url))
    }
}
