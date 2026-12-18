import Foundation

enum ENETMode: String, CaseIterable {
    case hsfz = "HSFZ"
    case doip = "DoIP"

    var port: UInt16 { self == .hsfz ? 6801 : 13400 }
    var headerLength: Int { self == .hsfz ? 6 : 8 }
    var tester: [UInt8] { self == .hsfz ? [0xF4] : [0x0E, 0xF3] }
    func address(of ecu: ECU) -> [UInt8] { self == .hsfz ? [ecu.rawValue] : [0, ecu.rawValue] }
    var diagnosticType: UInt16 { self == .hsfz ? 1 : 0x8001 }

    func frame(_ type: UInt16, _ body: [UInt8]) -> [UInt8] {
        let size = withUnsafeBytes(of: UInt32(body.count).bigEndian, Array.init)
        let command = withUnsafeBytes(of: type.bigEndian, Array.init)
        switch self {
        case .hsfz: return size + command + body
        case .doip: return [3, 0xFC] + command + size + body
        }
    }

    func parseHeader(_ header: [UInt8]) throws -> (UInt16, Int) {
        guard header.count == headerLength else { throw DiagnosticError("网关帧头不完整。") }
        let typeIndex = self == .hsfz ? 4 : 2
        let lengthIndex = self == .hsfz ? 0 : 4
        if self == .doip {
            guard [2,3].contains(header[0]), header[0] ^ header[1] == 0xFF else {
                throw DiagnosticError("DoIP 版本或帧头校验异常。")
            }
        }
        let type = UInt16(header[typeIndex]) << 8 | UInt16(header[typeIndex + 1])
        let size = header[lengthIndex..<(lengthIndex + 4)].reduce(0) { $0 << 8 | Int($1) }
        guard size <= 4096 else { throw DiagnosticError("网关帧过长（\(size) 字节）。") }
        return (type, size)
    }
}

enum ECU: UInt8 {
    case bdc = 0x40, dme = 0x12
    var label: String { self == .bdc ? "BDC 40" : "DME 12" }
}

final class ENETLink: BDCLink, BatteryLink, LampLink {
    private(set) var receivedBDC = false
    let socket: CableSocket
    let mode: ENETMode
    let log: SessionLog

    init(socket: CableSocket, mode: ENETMode, log: SessionLog) {
        self.socket = socket
        self.mode = mode
        self.log = log
    }

    private func nextFrame(until end: TimeInterval) throws -> (UInt16, [UInt8]) {
        let header = try socket.read(mode.headerLength, until: end)
        let (type, count) = try mode.parseHeader(header)
        let body = try socket.read(count, until: end)
        log.record(mode.rawValue, "RX type=\(String(format: "%04X", type)) len=\(count) payload=\(body.hex)")
        return (type, body)
    }

    private func handleAlive(_ type: UInt16, until end: TimeInterval) throws -> Bool {
        switch (mode, type) {
        case (.hsfz, 0x12):
            try socket.send(mode.frame(0x13, [0, 0xF4]), until: end)
        case (.doip, 7):
            try socket.send(mode.frame(8, mode.tester), until: end)
        default:
            return false
        }
        log.record("ALIVE", "已回复网关保活")
        return true
    }

    func activate() throws {
        guard mode == .doip else { return }
        let end = uptime + 4
        try socket.send(mode.frame(5, mode.tester + Array(repeating: 0, count: 9)), until: end)
        while true {
            let (type, body) = try nextFrame(until: end)
            if try handleAlive(type, until: end) { continue }
            guard type == 6, body.count >= 9, body.starts(with: mode.tester), body[4] == 0x10 else {
                throw DiagnosticError("DoIP 路由激活失败，响应 \(body.prefix(5).hex)。")
            }
            log.record("ROUTE", "DoIP 路由已激活")
            return
        }
    }

    func idle() throws {
        if try socket.ready(until: uptime + 0.15) {
            let end = uptime + 2
            let (type, _) = try nextFrame(until: end)
            if try handleAlive(type, until: end) { return }
            if isAck(type) { return }
            throw DiagnosticError("等待确认时收到意外报文，请重新读取状态。")
        }
    }

    private func isAck(_ type: UInt16) -> Bool {
        (mode == .doip && type == 0x8002) || (mode == .hsfz && type == 2)
    }

    func exchange(_ request: Request) throws -> [UInt8] {
        try exchange(request.bytes, name: String(describing: request), ecu: .bdc)
    }

    func readBattery(_ query: BatteryQuery) throws -> [UInt8] {
        try exchange(query.bytes, name: String(describing: query), ecu: .dme)
    }

    func lamp(_ query: LampQuery, deadline: TimeInterval) throws -> [UInt8] {
        try exchange(query.bytes, name: query.rawValue, ecu: .bdc, deadline: deadline)
    }

    private func exchange(_ command: [UInt8], name: String, ecu: ECU, deadline: TimeInterval = .infinity) throws -> [UInt8] {
        let start = uptime
        var end = min(start + 5, deadline)
        let address = mode.address(of: ecu)
        let message = mode.frame(mode.diagnosticType, mode.tester + address + command)
        log.record("UDS TX", "\(name) → \(ecu.label) | \(command.hex)")
        try log.check()
        try socket.send(message, until: end)
        var pending = 0
        while true {
            let (type, body) = try nextFrame(until: end)
            if try handleAlive(type, until: end) { continue }
            if isAck(type) {
                log.record("ACK", "网关确认，继续等待 \(ecu.label) 响应")
                continue
            }
            guard type == mode.diagnosticType else {
                throw DiagnosticError("\(mode.rawValue) 网关异常，类型 \(String(format: "%04X",type))，详情见日志。")
            }
            let expected = address + mode.tester
            guard body.starts(with: expected), body.count > expected.count else {
                throw DiagnosticError("响应来源或目标与当前 \(ecu.label) 会话不符。")
            }
            let reply = Array(body.dropFirst(expected.count))
            if ecu == .bdc { receivedBDC = true }
            log.record("UDS RX", "\(name) ← \(ecu.label) | \(reply.hex) | \(Int((uptime-start)*1000))ms")
            if reply == [0x7F, command[0], 0x78] {
                pending += 1
                guard pending <= 3 else { throw DiagnosticError("\(ecu.label) 仍在处理，结果未知。") }
                end = min(uptime + 5, deadline)
                log.record("PENDING", "等待最终应答 \(pending)/3，无重发")
                continue
            }
            return reply
        }
    }
}

struct Gateway {
    let host: String
    let modes: [ENETMode]

    // 1.3 only saved the gateway address. Fall back to HSFZ for that format.
    static func cached(on local: WiredAddress, defaults: UserDefaults = .standard) -> Gateway? {
        guard local.canDiscover, let host = defaults.string(forKey: "verifiedGateway"),
              host.hasPrefix("169.254."), local.accepts(host) else { return nil }
        let saved = defaults.string(forKey: "verifiedGatewayMode").flatMap(ENETMode.init(rawValue:)) ?? .hsfz
        return Gateway(host: host, modes: [saved] + ENETMode.allCases.filter { $0 != saved })
    }

    static func remember(_ host: String, mode: ENETMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: "verifiedGatewayMode")
        defaults.set(host, forKey: "verifiedGateway")
    }

    static func extractAddresses(_ text: String) -> [String] {
        let pattern = #"\b169\.254\.[0-9]{1,3}\.[0-9]{1,3}\b"#
        let prefix = #"(?i)ENET gateway ident \((?:HSFZ|DoIP)\) from\s+("#
        let full = NSRange(text.startIndex..., in: text)
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let reply = try? NSRegularExpression(pattern: prefix + pattern + ")") else { return [] }
        let identified = Set(reply.matches(in: text, range: full).compactMap { match -> String? in
            guard let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range])
        })
        var matches = Set<String>()
        for match in regex.matches(in: text, range: full) {
            guard let range = Range(match.range, in: text) else { continue }
            let ip = String(text[range])
            if ipv4(ip) != nil && ip != "169.254.255.255" && ip != "169.254.0.0" { matches.insert(ip) }
        }
        let verified = matches.intersection(identified)
        return (verified.isEmpty ? matches : verified).sorted()
    }

    static func manual(_ text: String) throws -> Gateway? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "：", with: ":")
        if trimmed.isEmpty { return nil }
        let parts = trimmed.components(separatedBy: ":")
        guard let host = parts.first, ipv4(host) != nil, parts.count <= 2 else {
            throw DiagnosticError("需要车辆网关 IPv4 地址，例如 169.254.1.2。")
        }
        if parts.count == 1 { return Gateway(host: host, modes: ENETMode.allCases) }
        guard let mode = ENETMode.allCases.first(where: { String($0.port) == parts[1] }) else {
            throw DiagnosticError("仅支持 HSFZ 6801 或 DoIP 13400 端口。")
        }
        return Gateway(host: host, modes: [mode])
    }

    static func candidates(local: WiredAddress, manual: Gateway?, last: String?, discovered: [String]) throws -> [Gateway] {
        if let manual {
            guard local.accepts(manual.host) else { throw DiagnosticError("网关 IP 与有线网卡不匹配。") }
            return [manual]
        }
        guard discovered.count <= 1 else { throw DiagnosticError("有多个网关响应，请手动指定车辆 IP。") }
        if let host = discovered.first, local.accepts(host) {
            return [Gateway(host: host, modes: ENETMode.allCases)]
        }
        var seen = Set<String>()
        let hosts = [last, "169.254.1.2", "169.254.1.1"].compactMap { $0 }
        return hosts.filter { local.accepts($0) && seen.insert($0).inserted }
            .map { Gateway(host: $0, modes: ENETMode.allCases) }
    }
}
