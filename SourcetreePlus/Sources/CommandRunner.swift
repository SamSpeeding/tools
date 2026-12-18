import AppKit

/// 只负责启动。终端自己处理交互，Plus 不收集命令输出和退出状态。
struct CommandRunner {
    private let directory: URL
    private let rule: ActionRule

    init(in directory: URL, rule: ActionRule) throws {
        guard rule.isValid, FileManager.default.fileExists(atPath: directory.appendingPathComponent(".git").path)
        else { throw CocoaError(.fileNoSuchFile) }
        self.directory = directory
        self.rule = rule
    }

    static var terminalURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal")
    }

    func start() throws {
        if !rule.opensTerminal {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.currentDirectoryURL = directory
            process.arguments = ["-ilc", "\(changeDirectory)\n\(rule.command)"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            return
        }
        guard let terminal = Self.terminalURL else { throw CocoaError(.fileNoSuchFile) }
        let script = try makeTerminalScript()
        let options = NSWorkspace.OpenConfiguration()
        options.activates = true
        options.addsToRecentItems = false
        NSWorkspace.shared.open([script], withApplicationAt: terminal, configuration: options) { _, error in
            if error != nil { try? FileManager.default.removeItem(at: script) }
        }
    }

    // 路径和回显内容按字面量传入。只有规则中的命令需要 shell 解释。
    private func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private var changeDirectory: String { "builtin cd -- \(quote(directory.path)) || exit 1" }

    func makeTerminalScript() throws -> URL {
        let files = FileManager.default
        let url = files.temporaryDirectory.appendingPathComponent("SourcetreePlus-\(UUID().uuidString).command")
        let script = """
        #!/bin/zsh -il
        /bin/rm -f -- \(quote(url.path))
        \(changeDirectory)
        print -r -- "$PWD %" \(quote(rule.command))
        (
        \(rule.command)
        )
        exec /bin/zsh -i
        """
        guard files.createFile(atPath: url.path, contents: Data(script.utf8), attributes: [.posixPermissions: 0o700])
        else { throw CocoaError(.fileWriteUnknown) }
        return url
    }
}
