import Foundation

// One instance per verified ENET connection. A KL15 acknowledgement alone never
// establishes PAD. Only PWF (vehicle state) 07 is accepted as confirmation.
final class DiagnosticMode {
    enum Result: Equatable {
        case manual, alreadyActive, confirmed, unconfirmed(String)

        var note: String {
            switch self {
            case .manual: return "手动模式 · 未请求唤醒"
            case .alreadyActive: return "已在诊断模式 · 无需唤醒"
            case .confirmed: return "已唤醒 · 诊断模式已确认"
            case .unconfirmed(let reason): return reason
            }
        }
        var readOnly: Bool {
            if case .unconfirmed = self { return true }
            return false
        }
    }

    private let link: BDCLink
    private let log: SessionLog
    private var started = false
    private(set) var wakeAttempted = false

    init(link: BDCLink, log: SessionLog) {
        self.link = link
        self.log = log
    }

    private func value(_ request: Request) throws -> UInt8? {
        let reply = try link.exchange(request)
        if reply.count == 3 && reply.starts(with: [0x7F, 0x22]) {
            log.record("PAD", "\(request) 读取被拒绝 NRC=\(reply.suffix(1).hex)")
            return nil
        }
        try request.validate(reply)
        log.record("PAD", "\(request) raw=\(reply.dropFirst(3).hex)")
        return reply[3]
    }

    func ensureActive() throws {
        guard try value(.powerState) == 7 else {
            throw DiagnosticError("未能再次确认诊断模式，已取消灯光复位。")
        }
    }

    func enter(automatic: Bool, beforeWake: () throws -> Void,
               progress: (String) -> Void, check: () throws -> Void) throws -> Result {
        guard !started else { throw DiagnosticError("本次连接已检查过诊断模式。") }
        started = true
        try check()
        let id = try link.exchange(.identify)
        try Request.identify.validate(id)
        guard automatic else { return .manual }
        progress("检查诊断模式")
        guard let state = try value(.powerState) else {
            return .unconfirmed("未读到车辆电源状态，未唤醒")
        }
        if state == 7 { return .alreadyActive }
        // Known stationary power states only. Do not request a change for
        // drive-ready, driving, software update, fault or unknown states.
        guard [2, 3, 5].contains(state) else {
            return .unconfirmed("当前电源状态不适合唤醒（\(String(format: "%02X", state))）")
        }
        guard let terminal = try value(.terminals) else {
            return .unconfirmed("未读到端子状态，未唤醒")
        }
        if [9, 10].contains(terminal) {
            // Supply may already be switching. Never retrigger it.
            return try awaitPAD(progress: progress, check: check, sent: false)
        }
        guard [2, 4, 6, 8].contains(terminal) else {
            return .unconfirmed("端子状态不适合唤醒（\(String(format: "%02X", terminal))）")
        }
        try check()
        guard let fresh = try value(.powerState) else { return .unconfirmed("无法复核电源状态，未唤醒") }
        if fresh == 7 { return .alreadyActive }
        guard fresh == state else { return .unconfirmed("车辆电源状态正在变化，未唤醒") }

        progress("请求进入诊断模式")
        log.record("PAD", "BDC 0F2680 · 仅请求一次 KL15，禁止自动重发")
        try log.check()
        try beforeWake()
        try check()
        wakeAttempted = true
        let reply = try link.exchange(.diagnosticWake)
        if reply.count == 3 && reply.starts(with: [0x7F, 0x31]) {
            return .unconfirmed("车辆拒绝唤醒（NRC \(reply.suffix(1).hex)）")
        }
        try Request.diagnosticWake.validate(reply)
        return try awaitPAD(progress: progress, check: check, sent: true)
    }

    private func awaitPAD(progress: (String) -> Void, check: () throws -> Void, sent: Bool) throws -> Result {
        progress("回读诊断模式")
        for step in 1...5 {
            for _ in 0..<3 { try check(); Thread.sleep(forTimeInterval: 0.1) }
            try check()
            guard let state = try value(.powerState) else { break }
            log.record("PAD", "回读 \(step)/5 · PWF=\(state) · requested=\(sent)")
            if state == 7 { return sent ? .confirmed : .alreadyActive }
            if ![2, 3, 5, 6].contains(state) { break }
        }
        return .unconfirmed("未确认进入诊断模式，请查看仪表")
    }
}
