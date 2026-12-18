import Foundation

// BDC_G05, packages 1.84 and 2.129. No raw command entry, actuation, clearing, programming
// or reset service. 4532 selects a diagnostic data source only with user consent.
enum LampQuery: String {
    case identity, flags, counts, cycles, faults, power, selectLeft, selectRight, detail

    var bytes: [UInt8] {
        switch self {
        case .identity: return Request.identify.bytes
        case .flags: return Request.status.bytes
        case .counts: return [0x22, 0x45, 0x14]
        case .cycles: return [0x22, 0x45, 0x16]
        case .faults: return [0x19, 0x02, 0x0C]
        case .power: return Request.powerState.bytes
        case .selectLeft: return [0x2E, 0x45, 0x32, 0x07]
        case .selectRight: return [0x2E, 0x45, 0x32, 0x08]
        case .detail: return [0x22, 0x45, 0x32]
        }
    }

    var label: String {
        switch self {
        case .identity: return "核对车身控制器"
        case .flags: return "短路标记"
        case .counts: return "短路计数"
        case .cycles: return "通电再激活次数"
        case .faults: return "车身故障记录"
        case .power: return "核对诊断供电"
        case .selectLeft: return "选择左远光诊断通道"
        case .selectRight: return "选择右远光诊断通道"
        case .detail: return "灯路详细数据"
        }
    }
}

protocol LampLink: AnyObject {
    func lamp(_ query: LampQuery, deadline: TimeInterval) throws -> [UInt8]
}

private extension Array where Element == UInt8 {
    func word(_ index: Int) -> Int { (Int(self[index]) << 8) | Int(self[index+1]) }
}

// Payload only (after 62 45 xx). Read indices are never diagnostic output selectors.
struct LampCounters: Equatable, Codable {
    let did: String
    let width: Int
    let leftIndex: Int
    let values: [Int?]
    let raw: String

    var slots: Int { values.count }
    var left: Int? { values[leftIndex] }
    var right: Int? { values[leftIndex + 1] }

    init?(_ query: LampQuery, payload: [UInt8]) {
        guard query == .counts || query == .cycles else { return nil }
        let bytes = query == .counts ? 2 : 1
        switch payload.count {
        case 57 * bytes: leftIndex = 7  // 2.129, UDS offsets 17/19 or 10/11
        case 53 * bytes:
            // A truncated G28 count frame can still cover both headlight fields.
            guard bytes != 2 || !payload.starts(with: [0xFF, 0xFF]) else { return nil }
            leftIndex = 6  // old packed layout, estimated only
        default: return nil
        }
        did = query == .counts ? "4514" : "4516"
        width = bytes
        raw = payload.hex
        values = stride(from: 0, to: payload.count, by: bytes).map { offset -> Int? in
            let value = bytes == 2 ? payload.word(offset) : Int(payload[offset])
            return value >= (bytes == 2 ? 0xFFFD : 128) ? nil : value
        }
    }

    var audit: String {
        let fields = raw.split(separator: " ")
        func output(_ label: String, _ slot: Int) -> String {
            let offset = slot * width
            let bytes = fields[offset..<(offset + width)].joined(separator: " ")
            return "\(label)[\(slot)] payloadOffset=\(offset) udsOffset=\(offset + 3) hex=\(bytes) value=\(values[slot].map(String.init) ?? "invalid")"
        }
        let all = values.enumerated().map { "\($0.offset)=\($0.element.map(String.init) ?? "?")" }
        return "\(did) slots=\(slots) width=\(width) BE layout=\(slots == 57 ? "G05-2.129" : "legacy-estimate") "
            + output("FL_L", leftIndex) + " " + output("FL_R", leftIndex + 1)
            + " all=" + all.joined(separator: ",")
    }
}

struct LampDetail: Equatable, Codable {
    let errorCode, digital, forcedRaw, protection: UInt8
    let milliamps: Int?
    let duty: Int
    let restarts, activations: UInt8
    let raw: String

    init?(_ bytes: [UInt8]) {
        guard bytes.count == 20 else { return nil }
        errorCode = bytes[0]; digital = bytes[1]; forcedRaw = bytes[3]
        restarts = bytes[6]; activations = bytes[7]; protection = bytes[10]
        let current = bytes.word(11)
        milliamps = current >= 0xFFFD ? nil : current
        duty = bytes.word(13)
        raw = bytes.hex
    }

    var forced: Bool? { forcedRaw < 2 ? forcedRaw == 1 : nil }
    var fault: String {
        let states: [UInt8:String] = [0:"正常", 1:"开路", 2:"疑似对地短路", 3:"对地短路",
            4:"对正极短路", 5:"无效", 6:"初始化", 7:"开路确认中", 8:"短路确认中",
            9:"短路确认中", 0x10:"尝试恢复", 0x11:"尝试恢复"]
        return states[errorCode] ?? "未知 " + [errorCode].hex
    }
    var protectionText: String {
        let names = ["未定义","标记永久停用","测量中","正常","短路","重启中","等待下次通电","开路确认中","开路恢复中","开路"]
        return Int(protection) < names.count ? names[Int(protection)] : "未知 " + [protection].hex
    }
    var valid: Bool {
        forced != nil && milliamps != nil && (errorCode <= 9 || errorCode == 0x10 || errorCode == 0x11)
        && errorCode != 5 && digital <= 4 && (1...9).contains(protection)
    }
    var summary: String {
        "error=\(errorCode)(\(fault)) digital=\(digital) forced=\(forcedRaw) protection=\(protection)(\(protectionText)) mA=\(milliamps.map(String.init) ?? "n/a") dutyRaw=\(duty) restarts=\(restarts) kl15=\(activations)"
    }
}

struct LampReport: Codable, Equatable {
    var date = Date()
    var requestedSelection: Bool
    var leftFlag, rightFlag: Bool?
    var leftCount, rightCount, leftCycles, rightCycles: Int?
    var left, right, unassigned: LampDetail?
    var faults: [String]?
    var issues = [String]()
    var finished = false
    var countTable, cycleTable: LampCounters?
    var replayed: Bool?
    var faultMask: UInt8?
    var faultStatus: [String: UInt8]?

    mutating func apply(_ table: LampCounters) {
        if table.did == "4514" {
            countTable = table
            leftCount = table.left
            rightCount = table.right
        } else {
            cycleTable = table
            leftCycles = table.left
            rightCycles = table.right
        }
    }

    // Reinterpret only one matching, complete scan. Never modify the original files.
    static func replay(_ text: String, saved: Self) -> Self? {
        guard saved.countTable == nil, saved.cycleTable == nil,
              saved.leftCount == nil, saved.rightCount == nil,
              saved.leftCycles == nil, saved.rightCycles == nil,
              saved.finished, text.contains("[SESSION] G28Beam v1.5 ") else { return nil }
        let lines = text.split(separator: "\n")
        guard lines.filter({ $0.contains("[SESSION] G28Beam v") }).count == 1,
              lines.filter({ $0.contains("[LAMP BEGIN]") }).count == 1,
              lines.contains(where: { $0.contains("[LAMP RESULT]") }) else { return nil }
        var cursor = lines.startIndex
        func response(_ q: LampQuery) -> [UInt8]? {
            let marker = "[UDS RX] \(q.rawValue) ← BDC 40 | "
            let hits = lines.indices.filter { lines[$0].contains("[UDS RX] \(q.rawValue) ") }
            guard hits.count == 1, let i = hits.first, i >= cursor,
                  let range = lines[i].range(of: marker),
                  let end = lines[i][range.upperBound...].firstIndex(of: "|") else { return nil }
            cursor = i + 1
            let fields = lines[i][range.upperBound..<end].split(separator: " ")
            let decoded = fields.compactMap { $0.count == 2 ? UInt8($0, radix: 16) : nil }
            guard fields.count == decoded.count,
                  decoded.starts(with: [0x62] + q.bytes.dropFirst()) else { return nil }
            return Array(decoded.dropFirst(3))
        }
        guard response(.identity) == [0x0F, 0x26, 0x80],
              let flags = response(.flags), (try? Request.status.validate([0x62,0xE3,0xB6] + flags)) != nil,
              saved.leftFlag == (flags[7] == 1), saved.rightFlag == (flags[8] == 1),
              let a = response(.counts), let b = response(.cycles),
              let counts = LampCounters(.counts, payload: a), counts.slots == 57,
              let cycles = LampCounters(.cycles, payload: b), cycles.slots == 57 else { return nil }
        var report = saved
        report.apply(counts)
        report.apply(cycles)
        report.replayed = true
        report.issues.removeAll { $0.hasPrefix("4514 收到 114 字节，预计 106，") || $0.hasPrefix("4516 收到 57 字节，预计 53，") }
        for t in [counts, cycles] where t.left == nil || t.right == nil {
            report.issues.append("\(t.did) 远光计数字段含未定义值")
        }
        return report
    }

    static func latest(in directory: URL = SessionLog.directory) -> LampReport? {
        let logs = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in logs.sorted(by: { $0.lastPathComponent > $1.lastPathComponent })
            where url.pathExtension == "log" && url.lastPathComponent.contains("-LampScan-") {
            if let report = load(url), report.leftCount != nil, report.rightCount != nil {
                return report
            }
        }
        return nil
    }

    var complete: Bool {
        finished && issues.isEmpty && leftFlag != nil && rightFlag != nil && leftCount != nil
        && rightCount != nil && leftCycles != nil && rightCycles != nil && faults != nil
        && left?.valid == true && right?.valid == true
    }
    var title: String {
        if complete { return "左右远光采集完成" }
        if !finished { return "采集中断 · 已保留记录" }
        if !requestedSelection && issues.isEmpty { return "只读采集完成" }
        return "已保存部分数据"
    }
    var summary: String {
        func value<T>(_ v: T?) -> String { v.map { String(describing: $0) } ?? "n/a" }
        return "complete=\(complete) finished=\(finished) FL_L/FL_R flag=\(value(leftFlag))/\(value(rightFlag)) count=\(value(leftCount))/\(value(rightCount)) KL15=\(value(leftCycles))/\(value(rightCycles)) left=\(left != nil) right=\(right != nil) unassigned=\(unassigned != nil) DTC=\(faults?.joined(separator: ",") ?? "n/a") issues=\(issues.joined(separator: " | "))"
    }
    func checkpoint(_ log: SessionLog) throws {
        try log.check()
        let file = log.url.deletingPathExtension().appendingPathExtension("json")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        do { try encoder.encode(self).write(to: file, options: .atomic) }
        catch { throw DiagnosticError("无法保存灯光摘要，原始数据请查看日志。\(error.localizedDescription)") }
    }
    static func load(_ url: URL) -> Self? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension("json")) else { return nil }
        guard let saved = try? decoder.decode(Self.self, from: data) else { return nil }
        if saved.countTable == nil, url.pathExtension == "log", let text = try? String(contentsOf: url, encoding: .utf8),
           let updated = replay(text, saved: saved) { return updated }
        return saved
    }
}

struct LampReader {
    let link: LampLink
    let log: SessionLog

    func read(selectChannels: Bool, blockedReason: String? = nil, check: () throws -> Void,
              progress: (String) -> Void) throws -> LampReport {
        var report = LampReport(requestedSelection: selectChannels)
        let start = uptime
        let deadline = start + 35
        var step = 0
        func issue(_ message: String) {
            report.issues.append(message)
            log.record("LAMP ISSUE", message)
        }
        func ask(_ q: LampQuery) throws -> [UInt8]? {
            try check()
            try log.check()
            guard uptime < deadline else { throw DiagnosticError("本次采集已到时限。") }
            step += 1
            progress(q.label)
            log.record("LAMP STEP", "#\(step) \(q.rawValue) \(q.label) t=\(Int((uptime-start)*1000))ms")
            let sent = uptime
            let reply = try link.lamp(q, deadline: deadline)
            log.record("LAMP REPLY", "#\(step) \(q.rawValue) ECU=40 request=\(q.bytes.hex) replyBytes=\(reply.count) elapsed=\(Int((uptime-sent)*1000))ms UDS=\(reply.hex)")
            try check()
            try log.check()
            let request = q.bytes
            if reply.first == 0x7F {
                guard reply.count == 3, reply[1] == request[0] else { throw DiagnosticError("否定响应来源不符。") }
                let reason: [UInt8:String] = [0x11:"不支持服务",0x12:"不支持子功能",0x13:"格式不符",0x21:"控制器忙",
                    0x22:"条件未满足",0x24:"顺序不符",0x31:"不支持此项",0x33:"访问受限",0x7E:"会话受限",0x7F:"会话受限"]
                issue("\(q.label) · \(reason[reply[2]] ?? "控制器拒绝")（\(reply.suffix(1).hex)）")
                return nil
            }
            let prefix = q == .faults ? [UInt8(0x59), 0x02] : [request[0]+0x40, request[1], request[2]]
            guard reply.starts(with: prefix) else { throw DiagnosticError("\(q.label)响应与请求不符，停止使用该连接。") }
            let data = Array(reply.dropFirst(prefix.count))
            log.record("LAMP FRAME", "#\(step) \(q.rawValue) payloadBytes=\(data.count) offset=\(prefix.count)")
            return data
        }
        log.record("LAMP BEGIN", "BDC 40/0F2680 · channelSelection=\(selectChannels) · 4514/4516 57 项或旧版 53 项推算 · 禁止复位、清码及编程")
        guard let identity = try ask(.identity) else { throw DiagnosticError("未能复核 BDC 身份。") }
        try Request.identify.validate([0x62,0xF1,0x50] + identity)
        func detail(_ side: String) throws -> LampDetail? {
            guard let payload = try ask(.detail) else { return nil }
            guard let result = LampDetail(payload) else {
                issue("\(side) 4532 收到 \(payload.count) 字节，预期 20，保留原始帧")
                return nil
            }
            log.record("LAMP DETAIL", "\(side) \(result.summary) debounce=\(payload[2]) xenon=\(payload[4]) reactivation10ms=\(payload[5]) cold10ms=\(payload[8]) delay=\(payload[9]) reserved=\(payload.suffix(5).hex)")
            guard result.valid else {
                issue("\(side) 含无效或未定义字段，已存原始帧")
                return nil
            }
            return result
        }
        func sampleLamps() throws {
            guard selectChannels, blockedReason == nil, report.leftFlag != nil else {
                if let blockedReason { issue(blockedReason) }
                else if selectChannels { issue("常规状态未确认，跳过左右通道选择") }
                report.unassigned = try detail("未选通 · 不归属左右")
                return
            }
            for selector in [LampQuery.selectLeft, .selectRight] {
                let side = selector == .selectLeft ? "FL_L" : "FL_R"
                guard let state = try ask(.power), state == [0x07] else {
                    issue("未确认诊断模式，停止选通。停稳后手动进入诊断模式再采集。")
                    if selector == .selectLeft { report.unassigned = try detail("未选通 · 不归属左右") }
                    return
                }
                log.record("LAMP SELECT", "\(side) PAD=07 · 单次选择诊断数据源，仅在确认后读取")
                guard let ack = try ask(selector) else { return }
                guard ack.isEmpty else { throw DiagnosticError("诊断通道确认格式异常，已停止选通。") }
                guard let result = try detail(side) else { return }
                if selector == .selectLeft { report.left = result } else { report.right = result }
                try report.checkpoint(log)
            }
        }
        do {
            if let flags = try ask(.flags) {
                do {
                    try Request.status.validate([0x62,0xE3,0xB6] + flags)
                    report.leftFlag = flags[7] == 1; report.rightFlag = flags[8] == 1
                    log.record("LAMP FLAGS", "E3B6 payload[7/8] FL_L=\(flags[7]) FL_R=\(flags[8]) · 短路标记不等于实际关断")
                } catch { issue("E3B6 灯光状态格式不符，跳过选通") }
            }
            try report.checkpoint(log)
            for query in [LampQuery.counts, .cycles] {
                if let data = try ask(query) {
                    let did = query == .counts ? "4514" : "4516"
                    if let table = LampCounters(query, payload: data) {
                        log.record("LAMP COUNTERS", table.audit)
                        if query == .cycles, let counts = report.countTable, counts.slots != table.slots {
                            issue("4514 和 4516 项数不一致，无法可靠归属两侧计数")
                            report.leftCount = nil
                            report.rightCount = nil
                            report.countTable = nil
                        } else {
                            report.apply(table)
                            if table.left == nil || table.right == nil { issue("\(did) 远光计数字段含未定义值") }
                        }
                    } else {
                        issue("\(did) 收到 \(data.count) 字节，布局不符或数据不完整，已存原始帧")
                    }
                }
                try report.checkpoint(log)
            }
            if let data = try ask(.faults) {
                if let mask = data.first, mask & 0x0C != 0, (data.count-1).isMultiple(of: 4) {
                    report.faultMask = mask
                    report.faultStatus = [:]
                    var matches: [String] = []
                    for i in stride(from: 1, to: data.count, by: 4) {
                        let code = data[i..<(i+3)].hex.replacingOccurrences(of: " ", with: "")
                        if ["80419A","8041A5"].contains(code) {
                            let status = data[i+3]
                            guard status & mask & 0x0C != 0 else {
                                issue("\(code) 与查询状态掩码不匹配")
                                continue
                            }
                            let current: String
                            if mask & 1 == 0 { current = "状态未知" }
                            else if status & 1 == 1 { current = "检测失败" }
                            else if status & mask & 0x50 != 0 { current = "检测未完成" }
                            else { current = "失败位为 0" }
                            report.faultStatus?[code] = status
                            log.record("LAMP DTC STATUS", "\(code) status=\([status].hex) supported=\([mask].hex) testFailed=\(current) pending=\(status & mask & 4 != 0) confirmed=\(status & mask & 8 != 0)")
                            matches.append("\(code) · \(current) [\([status].hex)]")
                        }
                    }
                    report.faults = matches
                    log.record("LAMP DTC", "mask=0C available=\([mask].hex) count=\((data.count-1)/4) matches=\(matches) · 仅本次待定或确认记录")
                } else { issue("故障记录格式或掩码不匹配") }
            }
            try report.checkpoint(log)
            try sampleLamps()
            try check()
            report.finished = true
        } catch {
            issue("第 \(step) 步中断 · \(error.localizedDescription)")
        }
        log.record("LAMP RESULT", report.summary + " elapsed=\(Int((uptime-start)*1000))ms countSlots=\(report.countTable?.slots ?? 0) cycleSlots=\(report.cycleTable?.slots ?? 0) counterWrites=0")
        try report.checkpoint(log)
        return report
    }
}
