import Foundation

struct DiagnosticError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension Collection where Element == UInt8 {
    var hex: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}

final class SessionLog {
    static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ENET-Logs", isDirectory: true)
    }

    let url: URL
    private let file: FileHandle
    private let lock = NSLock()
    private let start = ProcessInfo.processInfo.systemUptime
    private let clock = ISO8601DateFormatter()
    private var failure: Error?

    init(directory: URL = SessionLog.directory, battery: Bool = false, lampScan: Bool = false) throws {
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        clock.timeZone = .current
        let stamp = clock.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        url = directory.appendingPathComponent("G28-\(stamp)-\(battery ? "Battery-" : lampScan ? "LampScan-" : "")\(UUID().uuidString.prefix(6)).log")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data().write(to: url, options: .withoutOverwriting)
        file = try FileHandle(forWritingTo: url)
        record("SESSION", "G28Beam v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "test") · \(ProcessInfo.processInfo.operatingSystemVersionString)")
        try check()
    }

    deinit { try? file.close() }

    func record(_ category: String, _ text: String) {
        lock.lock()
        defer { lock.unlock() }
        let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
        let instant = clock.string(from: Date())
        let line = "\(instant) +\(String(format: "%.1f", elapsed))ms [\(category)] \(text)\n"
        do {
            try file.write(contentsOf: Data(line.utf8))
            try file.synchronize()
        } catch {
            failure = error
        }
    }

    func check() throws {
        lock.lock()
        defer { lock.unlock() }
        if let failure { throw DiagnosticError("日志保存失败，操作已中止。\(failure.localizedDescription)") }
    }
}

// Closed request list. No arbitrary routines or other ECUs.
enum Request {
    case identify, status, resetLeft, powerState, terminals, diagnosticWake
    var bytes: [UInt8] {
        switch self {
        case .identify: return [0x22, 0xF1, 0x50]
        case .powerState: return [0x22, 0x25, 0x31]
        case .terminals: return [0x22, 0xDC, 0x56]
        // BDC 0F2680 KL15 diagnostic supply only. Fixed CRC for this payload.
        case .diagnosticWake: return [0x31, 0x01, 0x10, 0x01, 0x0A, 0x0A, 0x43]
        case .status: return [0x22, 0xE3, 0xB6]
        case .resetLeft: return [0x31, 0x01, 0xA5, 0x33, 0x07]
        }
    }

    func validate(_ bytes: [UInt8]) throws {
        if bytes.first == 0x7F {
            guard bytes.count == 3, bytes[1] == self.bytes[0] else {
                throw DiagnosticError("收到不匹配的否定响应。")
            }
            let reasons: [UInt8:String] = [
                0x11: "服务不支持", 0x12: "子功能不支持", 0x13: "请求格式不符",
                0x21: "控制器忙", 0x22: "执行条件未满足", 0x24: "请求顺序不符",
                0x31: "请求超出范围", 0x33: "访问被拒绝", 0x37: "等待时间未到",
                0x7E: "当前会话不支持该子功能", 0x7F: "当前会话不支持该服务"
            ]
            throw DiagnosticError("BDC 拒绝请求（NRC \(bytes.suffix(1).hex)）· \(reasons[bytes[2]] ?? "详见日志")")
        }
        switch self {
        case .powerState:
            guard bytes.count == 4, bytes.starts(with: [0x62, 0x25, 0x31]) else {
                throw DiagnosticError("车辆电源状态响应格式异常，已停止。")
            }
        case .terminals:
            guard bytes.count >= 4, bytes.starts(with: [0x62, 0xDC, 0x56]) else {
                throw DiagnosticError("端子状态响应格式异常，已停止。")
            }
        case .diagnosticWake:
            guard bytes.starts(with: [0x71, 0x01, 0x10, 0x01]) else {
                throw DiagnosticError("唤醒应答不匹配。请检查仪表和车辆电源。")
            }
        case .identify:
            guard bytes.starts(with: [0x62, 0xF1, 0x50, 0x0F, 0x26, 0x80]) else {
                throw DiagnosticError("BDC 标识未匹配 0F2680，已停止。收到 \(bytes.prefix(6).hex)")
            }
        case .status:
            guard bytes.starts(with: [0x62, 0xE3, 0xB6]), bytes.count == 68 else {
                throw DiagnosticError("灯光状态格式不匹配（收到 \(bytes.count) 字节，预期 68）。")
            }
            // G05 has one big-endian two-byte flag at offsets 39–40.
            for index in 3..<60 {
                let limit: UInt8 = index == 39 ? 0 : 1
                guard bytes[index] <= limit else {
                    throw DiagnosticError("灯光状态字段异常（偏移 \(index)），已停止。")
                }
            }
        case .resetLeft:
            guard bytes.starts(with: [0x71, 0x01, 0xA5, 0x33]) else {
                throw DiagnosticError("复位响应不匹配，结果未知，请重新读取。")
            }
            if bytes.count > 4 {
                if bytes[4] == 1 {
                    throw DiagnosticError("BDC 返回复位限制状态（01），请保留日志，停止重复复位。")
                }
                guard bytes[4] == 0 else {
                    throw DiagnosticError("未知复位结果 \(bytes.dropFirst(4).hex)，请保留日志并重新读取。")
                }
            }
        }
    }
}

protocol BDCLink: AnyObject {
    func exchange(_ request: Request) throws -> [UInt8]
}

struct BeamSnapshot {
    let identity: [UInt8]
    let locked: Bool
}

final class LeftBeam {
    let link: BDCLink
    let log: SessionLog
    private(set) var initial: BeamSnapshot?
    private(set) var writeAttempted = false
    private var consumed = false

    init(link: BDCLink, log: SessionLog) {
        self.link = link
        self.log = log
    }

    private func read(_ phase: String) throws -> BeamSnapshot {
        log.record("CHECK", phase)
        let identity = try link.exchange(.identify)
        try Request.identify.validate(identity)
        let bytes = try link.exchange(.status)
        try Request.status.validate(bytes)
        let locked = bytes[10] == 1
        log.record("BDC", "\(phase) 40/0F2680 G05 · FL_L channel=07 offset=10 raw=\(bytes[10]) locked=\(locked)")
        return BeamSnapshot(identity: identity, locked: locked)
    }

    func inspect() throws -> BeamSnapshot {
        let value = try read("首次读取")
        initial = value
        return value
    }

    enum Outcome: Equatable { case alreadyClear, verified, stillLocked, limited(locked: Bool) }

    func resetOnce(authorize: () throws -> Void) throws -> Outcome {
        guard !consumed, let initial, initial.locked else {
            throw DiagnosticError("本次连接没有可执行的复位。")
        }
        consumed = true
        let current = try read("复位前复核")
        guard current.identity == initial.identity else { throw DiagnosticError("BDC 身份已变化，操作已中止。") }
        guard current.locked else {
            log.record("SKIP", "FL_L 已解除，未发送复位")
            return .alreadyClear
        }
        log.record("PREPARE", "仅 FL_L，单次请求，禁止重发")
        try log.check()
        try authorize()
        writeAttempted = true
        let reply = try link.exchange(.resetLeft)
        // A positive routine reply ending in 01 was observed on this G28.
        // Verify the actual flag independently, never retry or infer hardware damage.
        let limited = reply == [0x71, 0x01, 0xA5, 0x33, 0x01]
        if limited {
            log.record("LIMIT", "例程结果 01，仅回读标记，不重发复位")
        } else {
            try Request.resetLeft.validate(reply)
        }
        log.record("VERIFY", "已收到例程应答，等待回读")
        Thread.sleep(forTimeInterval: 0.4)
        let after = try read("复位后回读")
        guard after.identity == initial.identity else {
            throw DiagnosticError("回读时 BDC 身份不一致，无法确认结果。")
        }
        try log.check()
        if limited { return .limited(locked: after.locked) }
        return after.locked ? .stillLocked : .verified
    }
}

// MARK: - Read-only 12 V diagnostics
// Fixed DME reads only. Never accept a free-form service, ECU address or payload.
// 5853 and 402B signal conversions adapted from OBDb/BMW-3-Series (CC BY-SA 4.0).
// These optional signals have not been validated on this particular G28.
enum BatteryQuery: CaseIterable {
    // Read voltages first. A low reading ends this one-shot session immediately.
    case supply, ibsVoltage, healthRecord, health, healthQuality
    case charge, capacity, record, history, legacyHistory, ibsCurrent, ibsTemperature, sensors
    // DME8 data set. Only request the alternate signals that are still missing.
    case terminalVoltage, storageTemperature, storageCurrent, ibs2015

    var bytes: [UInt8] {
        switch self {
        case .supply: return [0x01, 0x42]
        case .healthRecord: return [0x22, 0x40, 0xB5]
        case .health: return [0x22, 0x59, 0xAA]
        case .healthQuality: return [0x22, 0x59, 0xAB]
        case .ibsCurrent: return [0x22, 0x58, 0x52]
        case .ibsTemperature: return [0x22, 0x58, 0x54]
        case .record: return [0x22, 0x40, 0x23]
        case .charge: return [0x22, 0x40, 0xAD]
        case .capacity: return [0x22, 0x40, 0xA9]
        case .history: return [0x22, 0x40, 0xAA]
        case .legacyHistory: return [0x22, 0x40, 0x22]
        case .ibsVoltage: return [0x22, 0x58, 0x53]
        case .sensors: return [0x22, 0x40, 0x2B]
        case .terminalVoltage: return [0x22, 0x59, 0xA7]
        case .storageTemperature: return [0x22, 0x59, 0xA8]
        case .storageCurrent: return [0x22, 0x59, 0xB2]
        case .ibs2015: return [0x22, 0x40, 0xC6]
        }
    }

    var label: String {
        switch self {
        case .supply: return "控制模块电压"
        case .healthRecord, .health: return "电池健康度"
        case .healthQuality: return "健康度数据质量"
        case .ibsCurrent: return "电池电流"
        case .ibsTemperature: return "电池温度"
        case .record: return "电量与容量"
        case .charge: return "剩余电量"
        case .capacity: return "标称容量"
        case .history, .legacyHistory: return "电池更换记录"
        case .ibsVoltage: return "IBS 电压"
        case .sensors: return "电池传感器数据"
        case .terminalVoltage: return "电池端电压（备用）"
        case .storageTemperature: return "电池温度（备用）"
        case .storageCurrent: return "电池电流（备用）"
        case .ibs2015: return "IBS 传感器记录"
        }
    }
}

protocol BatteryLink: AnyObject {
    func readBattery(_ query: BatteryQuery) throws -> [UInt8]
}

struct BatteryReport: Equatable {
    let date: Date
    init(date: Date = Date()) { self.date = date }
    var moduleVolts: Double?
    var sensorVolts: Double?
    var soc: Int?
    private(set) var pastCharge: [Int] = []
    private(set) var soh: Int?
    private(set) var sohQuality: Int?
    // Do not expose the standalone SOH until the separate quality response arrives.
    fileprivate var unverifiedSOH: Int?
    private(set) var referenceSOH: Int?
    private(set) var conflictingSOH = false
    private(set) var rejected: [BatteryQuery: UInt8] = [:]
    private(set) var alternateSignals: [BatteryQuery] = []
    private(set) var ibsValidity: UInt8?

    // A zero quality field has no verified confidence interpretation. Preserve the
    // raw reading separately, never silently promote it to a reliable SOH.
    private mutating func acceptSOH(_ value: Int, quality: Int) {
        guard (1...100).contains(value), (0...100).contains(quality), !conflictingSOH else { return }
        if let prior = soh ?? referenceSOH, prior != value {
            conflictingSOH = true
            soh = nil
            sohQuality = nil
            referenceSOH = nil
        } else if quality > 0 {
            soh = value
            sohQuality = quality
            referenceSOH = nil
        } else if soh == nil {
            referenceSOH = value
        }
    }

    var missingSensors: Bool { sensorVolts == nil || temperature == nil || current == nil }
    var sensorNote: String? {
        guard missingSensors else { return nil }
        if lowSupply { return "供电偏低，已提前停止读取。未测项目不按零值计算。" }
        if interruption != nil { return "本次读取中断，未测项目不按零值计算。" }
        if ibsValidity != nil { return "备用传感器记录的有效标志尚未确认，原始回包已存入日志。" }
        if rejected.contains(where: { $0.value == 0x31 && [.ibsVoltage, .ibsCurrent, .ibsTemperature, .sensors, .terminalVoltage, .storageTemperature, .storageCurrent, .ibs2015].contains($0.key) }) { return "车辆拒绝了部分读取请求（NRC 31），其余回包也没有提供全部有效值。" }
        return "未读到的项目没有可用数据，不按零值计算。"
    }

    mutating func recordRefusal(_ query: BatteryQuery, code: UInt8) {
        rejected[query] = code
    }
    var ampHours: Int?
    var temperature: Double?
    var current: Double?
    var registrationCount: Int?
    var latestKm: Int?
    var previousKm: Int?
    var historyRead = false
    var interruption: String?
    var hasData: Bool {
        moduleVolts != nil || sensorVolts != nil || soc != nil || ampHours != nil ||
            temperature != nil || current != nil || latestKm != nil || registrationCount != nil || soh != nil || referenceSOH != nil
    }
    var lowSupply: Bool {
        [moduleVolts, sensorVolts].compactMap { $0 }.contains { $0 < 12 }
    }
    var title: String {
        if !hasData { return "未读到有效数据" }
        if moduleVolts == nil && sensorVolts == nil { return "未读到电压" }
        if lowSupply { return "供电偏低，建议复测" }
        if interruption != nil { return "已保留部分读数" }
        if missingSensors || soh == nil || soc == nil || ampHours == nil || !historyRead {
            return "已读取部分电池数据"
        }
        return "已读取电池数据"
    }
    var advice: String {
        if !hasData {
            return "请检查车辆供电、ENET 和诊断模式。部分车型不提供这些读数，详见本次日志。"
        }
        if lowSupply {
            return "有读数低于 12 V。请结束诊断并关闭车辆电源，充足电后再复测。单次低电压不能判定电瓶损坏。"
        }
        if let soc, soc < 50 {
            return "车辆报告的剩余电量偏低，建议先补电，再复测电瓶。"
        }
        return "车辆唤醒时用电设备会影响读数。判断是否需要更换，请充足电后测健康度和冷启动能力。"
    }

    func needs(_ query: BatteryQuery) -> Bool {
        switch query {
        case .health: return soh == nil
        case .healthQuality: return unverifiedSOH != nil
        case .record: return soc == nil || ampHours == nil
        case .legacyHistory: return !historyRead
        case .sensors, .ibs2015: return missingSensors
        case .terminalVoltage: return sensorVolts == nil
        case .storageTemperature: return temperature == nil
        case .storageCurrent: return current == nil
        default: return true
        }
    }

    mutating func decode(_ reply: [UInt8], for query: BatteryQuery) throws {
        let command = query.bytes
        let header = [command[0] + 0x40] + command.dropFirst()
        guard reply.starts(with: header) else { throw DiagnosticError("响应与\(query.label)请求不匹配。") }
        let payload = Array(reply.dropFirst(header.count))
        func word(_ i: Int) -> UInt16 { UInt16(payload[i]) << 8 | UInt16(payload[i + 1]) }
        func checkedVoltage(_ volts: Double) -> Double? { (6...18).contains(volts) ? volts : nil }
        switch query {
        case .supply, .ibsVoltage, .terminalVoltage:
            guard payload.count == 2 else { throw DiagnosticError("\(query.label)数据长度异常。") }
            let voltage = checkedVoltage(Double(word(0)) / 1000)
            if query == .supply {
                moduleVolts = voltage
            } else if sensorVolts == nil, let voltage {
                sensorVolts = voltage
                if query == .terminalVoltage { alternateSignals.append(query) }
            }
        case .storageTemperature:
            guard payload.count == 1 else { throw DiagnosticError("备用温度响应长度异常。") }
            let degrees = Double(payload[0]) - 126
            if temperature == nil, (-50...100).contains(degrees) {
                temperature = degrees
                alternateSignals.append(query)
            }
        case .storageCurrent:
            guard payload.count == 2 else { throw DiagnosticError("备用电流响应长度异常。") }
            let amps = Double(Int(word(0)) - 32760) / 20
            if current == nil, (-200...300).contains(amps) {
                current = amps
                alternateSignals.append(query)
            }
        case .ibs2015:
            guard payload.count == 6 else { throw DiagnosticError("IBS 记录长度异常。") }
            // The data set names VALOK but does not define its encoding. Keep
            // this evidence in the session log without guessing what valid means.
            ibsValidity = payload[5]
        case .healthRecord:
            // DME8 BZEDIAG_SOH. Last byte is a separate status, not the health index.
            guard payload.count == 22 else { throw DiagnosticError("健康度记录长度异常。") }
            acceptSOH(Int(payload[19]), quality: Int(payload[20]))
        case .health, .healthQuality:
            guard payload.count == 1 else { throw DiagnosticError("健康度字段长度异常。") }
            if query == .health {
                unverifiedSOH = (1...100).contains(payload[0]) ? Int(payload[0]) : nil
            } else {
                if let unverifiedSOH { acceptSOH(unverifiedSOH, quality: Int(payload[0])) }
                unverifiedSOH = nil
            }
        case .ibsCurrent:
            guard payload.count == 2 else { throw DiagnosticError("电池电流响应长度异常。") }
            let amps = Double(word(0)) / 50 - 200
            if word(0) != 0, (-200...300).contains(amps) { current = amps }
        case .ibsTemperature:
            guard payload.count == 1 else { throw DiagnosticError("电池温度响应长度异常。") }
            let degrees = Double(payload[0]) * 0.75 - 48
            if payload[0] != 0, (-50...100).contains(degrees) { temperature = degrees }
        case .record:
            // F/G battery record. Never treat charge as health, or capacity as remaining Ah.
            guard reply.count == 32 else { throw DiagnosticError("电池记录不完整。") }
            if (20...160).contains(payload[0]) {
                if ampHours == nil { ampHours = Int(payload[0]) }
                if soc == nil, (1...100).contains(payload[17]) { soc = Int(payload[17]) }
            }
        case .charge:
            guard reply.count == 29 else { throw DiagnosticError("电量响应长度异常。") }
            if payload[0] <= 100, (1...100).contains(payload[1]) { soc = Int(payload[0]) }
            // The DME defines five previous samples without a wall-clock interval.
            pastCharge = stride(from: 2, through: 10, by: 2).compactMap { index in
                guard payload[index] <= 100, (1...100).contains(payload[index + 1]) else { return nil }
                return Int(payload[index])
            }
        case .capacity:
            guard reply.count == 12 else { throw DiagnosticError("容量响应长度异常。") }
            if (20...160).contains(payload[0]) { ampHours = Int(payload[0]) }
        case .history, .legacyHistory:
            let legacy = query == .legacyHistory
            guard reply.count == (legacy ? 77 : 12) else { throw DiagnosticError("更换记录长度异常。") }
            func mileage(_ offset: Int) -> Int? {
                let raw = word(offset)
                return raw == 0 || raw == 0xffff ? nil : Int(raw) * 10
            }
            guard !payload.allSatisfy({ $0 == 0xff }) else { return }
            historyRead = true
            if !legacy, payload[0] != 0xff { registrationCount = Int(payload[0]) }
            if registrationCount != 0 { latestKm = mileage(legacy ? 36 : 1) }
            if (registrationCount ?? 2) >= 2 { previousKm = mileage(legacy ? 38 : 3) }
        case .sensors:
            guard payload.count >= 6 else { throw DiagnosticError("传感器记录不完整。") }
            let temp = Double(Int16(bitPattern: word(0))) / 10
            let amps = Double(word(4)) / 12.5 - 200
            let volts = Double(word(2)) / 4000 + 6
            // Some software versions fill the whole record with sentinel values.
            guard word(2) != 0, let voltage = checkedVoltage(volts) else { return }
            if sensorVolts == nil { sensorVolts = voltage }
            if temperature == nil, word(0) != 0xffff, (-50...100).contains(temp) { temperature = temp }
            if current == nil, word(4) != 0xffff, word(4) != 0, (-200...300).contains(amps) { current = amps }
        }
    }
}

// Re-decode a single completed local battery run. No networking and no parsing of
// Swift's unstable description of BatteryReport. Never combine different runs.
extension BatteryReport {
    static func replay(_ text: String) -> BatteryReport? {
        let lines = text.split(whereSeparator: \.isNewline)
        let starts = lines.indices.filter { lines[$0].contains(" [START] ") }
        guard starts.count == 1, let start = starts.first, lines[start].contains("task=battery,"),
              let stamp = lines[start].split(separator: " ").first else { return nil }
        let clock = ISO8601DateFormatter()
        clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = clock.date(from: String(stamp)) else { return nil }
        var report = BatteryReport(date: date)
        var seen = Set<BatteryQuery>()
        for line in lines.dropFirst(start + 1) {
            if line.contains(" [BATTERY RESULT] ") {
                report.unverifiedSOH = nil
                return report.hasData ? report : nil
            }
            if let part = line.range(of: " [BATTERY STOP] "), !report.lowSupply {
                report.interruption = String(line[part.upperBound...].prefix(200))
                continue
            }
            guard let startRX = line.range(of: " [UDS RX] ") else { continue }
            let fields = line[startRX.upperBound...].components(separatedBy: " | ")
            guard fields.count >= 2, fields[0].hasSuffix(" ← DME 12") else { continue }
            guard let query = BatteryQuery.allCases.first(where: { "\($0) ← DME 12" == fields[0] }),
                  seen.insert(query).inserted else { return nil }
            let parts = fields[1].split(separator: " ")
            let bytes = parts.compactMap { $0.count == 2 ? UInt8($0, radix: 16) : nil }
            guard !bytes.isEmpty, bytes.count == parts.count, bytes.count <= 256 else { return nil }
            if bytes.count == 3, bytes.starts(with: [0x7F, query.bytes[0]]) {
                report.recordRefusal(query, code: bytes[2])
            } else {
                do { try report.decode(bytes, for: query) } catch { return nil }
            }
        }
        return nil
    }

    static func lastSaved(in directory: URL = SessionLog.directory) -> BatteryReport? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else { return nil }
        let matches = urls.filter {
            $0.pathExtension == "log" && $0.lastPathComponent.hasPrefix("G28-") && $0.lastPathComponent.contains("-Battery-")
        }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for url in matches.prefix(30) {
            guard let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true,
                  info.isSymbolicLink != true, let size = info.fileSize, size <= 512 * 1024,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            if let report = replay(text) { return report }
        }
        return nil
    }
}

struct BatteryReader {
    let link: BatteryLink
    let log: SessionLog

    func read(check: () throws -> Void, beforeSave: () throws -> Void = {},
              progress: (String) -> Void) throws -> BatteryReport {
        var report = BatteryReport()
        log.record("BATTERY", "12 V · DME 12 · read-only · no PAD, lamp or registration routines")
        for query in BatteryQuery.allCases where report.needs(query) {
            try check()
            progress("读取" + query.label)
            let reply: [UInt8]
            do {
                reply = try link.readBattery(query)
            } catch {
                try check()
                // A broken connection or an unexpected ECU must terminate the sequence.
                log.record("BATTERY STOP", "\(query.label) · \(error.localizedDescription)")
                if !report.hasData {
                    throw DiagnosticError("电池读取中断。\(error.localizedDescription) 请检查供电和诊断模式。")
                }
                report.interruption = error.localizedDescription
                break
            }
            try check()
            if reply.count == 3, reply.starts(with: [0x7F, query.bytes[0]]) {
                report.recordRefusal(query, code: reply[2])
                log.record("BATTERY SKIP", "\(query.label) NRC=\(reply.suffix(1).hex)")
                continue
            }
            do {
                try report.decode(reply, for: query)
            } catch {
                log.record("BATTERY STOP", "\(query.label) · \(error.localizedDescription)")
                report.interruption = error.localizedDescription
                break
            }
            log.record("BATTERY READ", "\(query.label) · \(report)")
            if report.lowSupply {
                log.record("BATTERY STOP", "低于 12 V，提前结束采样")
                break
            }
        }
        try check()
        report.unverifiedSOH = nil
        // An ambiguous gateway must never produce a replayable battery result.
        try beforeSave()
        log.record("BATTERY RESULT", "\(report.title) · \(report)")
        try log.check()
        return report
    }
}
