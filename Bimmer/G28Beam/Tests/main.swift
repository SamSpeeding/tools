// Run the offline checks from this directory's parent using Tests/verify.py.
import Foundation
import Darwin

func require(_ value: Bool, _ message: String) {
    if !value { fatalError(message) }
}

func mustFail(_ operation: () throws -> Void) {
    do {
        try operation()
        fatalError("unexpected success")
    } catch { }
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let log = try SessionLog(directory: folder)
let loop = WiredAddress(name: "lo0", index: if_nametoindex("lo0"), address: ipv4("127.0.0.1")!, mask: ipv4("255.0.0.0")!)
let carNetwork = WiredAddress(name: "en4", index: 5, address: ipv4("169.254.70.30")!, mask: ipv4("255.255.0.0")!)
require(carNetwork.broadcast == "169.254.255.255", "broadcast")
require(!carNetwork.accepts("169.254.70.30") && !carNetwork.accepts("169.254.255.255"), "self / broadcast")
require(!carNetwork.accepts("10.0.0.1") && carNetwork.accepts("169.254.10.4"), "unicast")
let actual = try Gateway.candidates(local: carNetwork, manual: nil, last: "169.254.20.10", discovered: [])
require(actual.first?.host == "169.254.20.10" && actual.first?.modes == [.hsfz, .doip], "cache")
let override = try Gateway.manual(" 169.254.3.2:13400 ")
require(override?.modes == [.doip], "override")
mustFail { _ = try Gateway.manual("aaa:6801") }
mustFail { _ = try Gateway.candidates(local: carNetwork, manual: nil, last: nil, discovered: ["169.254.2.3","169.254.3.2"]) }
require(Gateway.extractAddresses("IP 169.254.13.15:6801; 169.254.13.15 169.254.0.999 169.254.255.255") == ["169.254.13.15"], "IP extract")
let enetLog = "Adapter 169.254.1.20\nENET gateway ident (HSFZ) from 169.254.115.8:6811: ZGW\nENET gateway ident (DoIP) from 169.254.115.8:13400"
require(Gateway.extractAddresses(enetLog) == ["169.254.115.8"], "prefer reported gateway to phone address")
let ident = ENETMode.hsfz.frame(0x11, Array("DIAGADR10".utf8) + Array(repeating: 0, count: 41))
let announcement = ENETMode.doip.frame(4, Array(repeating: 0, count: 33))
require(CableSocket.announcement(ident) == .hsfz && CableSocket.announcement(announcement) == .doip, "discovery packets")
require(CableSocket.announcement(Array(ident.prefix(15))) == nil, "incomplete HSFZ")
require(CableSocket.announcement(Array(announcement.dropLast())) == nil, "truncated DoIP")
require(CableSocket.announcement(ENETMode.hsfz.frame(0x11, [])) == nil, "ignore own probe")
var status: [UInt8] = [0x62, 0xE3, 0xB6] + Array(repeating: 0, count: 65)
status[40] = 1
try Request.status.validate(status)
status[39] = 1
mustFail { try Request.status.validate(status) }
mustFail { try Request.status.validate(Array(status.dropLast())) }
mustFail { try Request.identify.validate([0x62, 0xF1, 0x50, 0x0F, 0x20, 0x50]) }
mustFail { try Request.resetLeft.validate([0x71,1,0xA5,0x33,1]) }
mustFail { try Request.resetLeft.validate([0x71,1,0xA5,0x33,2]) }
mustFail { try Request.resetLeft.validate([0x71,1,0xA5,0x32]) }
mustFail { _ = try ENETMode.hsfz.parseHeader([0,255,255,255,0,1]) }
mustFail { _ = try ENETMode.doip.parseHeader([3,0xFD,0x80,1,0,0,0,3]) }
print("PASS address filtering, layout, identity, malformed replies, result limits")
try verifyConnectionChecks()

// Sanitized v1.2 trace. Keep the raw DME responses, without network or vehicle identifiers.
let batteryTrace = """
2026-01-02T10:00:00.000+08:00 +13.4ms [START] wired ENET, task=battery, mode=auto autoPAD=false
2026-01-02T10:00:00.774+08:00 +902.2ms [UDS RX] supply ← DME 12 | 41 42 2F 1C | 18ms
2026-01-02T10:00:00.793+08:00 +921.7ms [UDS RX] ibsVoltage ← DME 12 | 7F 22 31 | 17ms
2026-01-02T10:00:00.825+08:00 +953.3ms [UDS RX] healthRecord ← DME 12 | 62 40 B5 7F FF 7F DF 3D 80 6B 40 4A 1F 77 D6 7D 0B 64 7F FF 64 64 53 00 00 | 31ms
2026-01-02T10:00:00.843+08:00 +971.6ms [UDS RX] health ← DME 12 | 62 59 AA 53 | 17ms
2026-01-02T10:00:00.863+08:00 +992.0ms [UDS RX] healthQuality ← DME 12 | 62 59 AB 00 | 20ms
2026-01-02T10:00:00.893+08:00 +1021.9ms [UDS RX] charge ← DME 12 | 62 40 AD 48 04 4B 04 46 03 43 04 4A 05 4B 05 00 00 00 00 00 0E 00 78 00 CC 00 2D 00 00 | 29ms
2026-01-02T10:00:00.913+08:00 +1041.7ms [UDS RX] capacity ← DME 12 | 62 40 A9 50 02 50 02 69 CE 02 C4 00 | 19ms
2026-01-02T10:00:00.933+08:00 +1062.0ms [UDS RX] history ← DME 12 | 62 40 AA 00 00 00 00 00 00 00 00 00 | 20ms
2026-01-02T10:00:00.953+08:00 +1081.7ms [UDS RX] ibsCurrent ← DME 12 | 7F 22 31 | 19ms
2026-01-02T10:00:00.973+08:00 +1101.6ms [UDS RX] ibsTemperature ← DME 12 | 7F 22 31 | 19ms
2026-01-02T10:00:01.003+08:00 +1131.7ms [UDS RX] sensors ← DME 12 | 62 40 2B FF FF FF FF FF FF 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 | 29ms
2026-01-02T10:00:01.003+08:00 +1132.2ms [BATTERY RESULT] 已读取电池数据 · BatteryReport(soh: nil)
"""
guard let replay = BatteryReport.replay(batteryTrace) else { fatalError("failed to replay v1.2 battery log") }
require(replay.moduleVolts == 12.06 && replay.soc == 72 && replay.ampHours == 80, "incorrect replay values")
require(replay.pastCharge == [75, 70, 67, 74, 75], "replay reversed past charge or misread quality values")
require(replay.historyRead && replay.registrationCount == 0 && replay.latestKm == nil, "incorrect replay history")
require(replay.referenceSOH == 83 && replay.soh == nil && replay.sohQuality == nil, "SOH quality zero must remain a reference")
require(replay.temperature == nil && replay.current == nil && replay.sensorVolts == nil, "replay trusted sentinel values")
require(replay.date == ISO8601DateFormatter().date(from: "2026-01-02T02:00:00Z"), "replay lost original reading time")
require(replay.rejected == [.ibsTemperature: 0x31, .ibsCurrent: 0x31, .ibsVoltage: 0x31], "missing sensor refusals")
let incomplete = batteryTrace.split(separator: "\n").dropLast().joined(separator: "\n")
require(BatteryReport.replay(incomplete) == nil, "replayed incomplete session")
require(BatteryReport.replay(incomplete + "\n" + batteryTrace) == nil, "mixed different sessions")
require(BatteryReport.replay(batteryTrace.replacingOccurrences(of: "41 42 2F", with: "41 42 ZZ")) == nil,
        "accepted malformed hex")
require(BatteryReport.replay(batteryTrace.replacingOccurrences(of: "62 59 AA 53", with: "62 59 AB 53")) == nil,
        "accepted mismatched health DID")
require(BatteryReport.replay(batteryTrace.replacingOccurrences(of: "task=battery", with: "task=lamp")) == nil,
        "replayed non-battery session")
let conflict = batteryTrace.replacingOccurrences(of: "62 59 AA 53", with: "62 59 AA 4D")
guard let conflicting = BatteryReport.replay(conflict) else { fatalError("SOH conflict lost the whole report") }
require(conflicting.conflictingSOH && conflicting.referenceSOH == nil && conflicting.soh == nil && conflicting.soc == 72,
        "conflicting SOH accepted or other readings lost")
var preserved = replay
try preserved.decode([0x62, 0x59, 0xA7, 0x30, 0xD4], for: .terminalVoltage)
try preserved.decode([0x62, 0x59, 0xA8, 0x7E], for: .storageTemperature)
try preserved.decode([0x62, 0x59, 0xB2, 0x7F, 0xF8], for: .storageCurrent)
require(preserved.sensorVolts == 12.5 && preserved.current == 0 && preserved.temperature == 0, "lost valid zero readings")
for query in [BatteryQuery.terminalVoltage, .storageTemperature, .storageCurrent, .ibs2015] {
    let header = [UInt8(0x62)] + query.bytes.dropFirst()
    mustFail { try preserved.decode(Array(header), for: query) }
}
try preserved.decode([0x62, 0x59, 0xA7, 0xFF, 0xFF], for: .terminalVoltage)
try preserved.decode([0x62, 0x59, 0xA8, 0xFF], for: .storageTemperature)
try preserved.decode([0x62, 0x59, 0xB2, 0xFF, 0xFF], for: .storageCurrent)
require(preserved.sensorVolts == 12.5 && preserved.current == 0 && preserved.temperature == 0, "invalid fallback overwrote a reading")
print("PASS sanitized G28 battery replay and incomplete session rejection")

// Synthetic neighbours make an off-by-one or an endian error observable.
var sample57 = [UInt8](repeating: 0, count: 114)
sample57[0...1] = [0xFF, 0xFF]
sample57[12...19] = [0x12, 0x34, 0, 0, 0xC3, 0x50, 0x34, 0x12]
var cycle57 = [UInt8](repeating: 0, count: 57)
cycle57[6...9] = [11, 19, 27, 31]
let a57 = LampCounters(.counts, payload: sample57)!
let b57 = LampCounters(.cycles, payload: cycle57)!
require(a57.left == 0 && a57.right == 50000 && a57.slots == 57, "57 read offsets or endian")
require(a57.audit.contains("FL_L[7] payloadOffset=14 udsOffset=17 hex=00 00 value=0") &&
        a57.audit.contains("FL_R[8] payloadOffset=16 udsOffset=19 hex=C3 50 value=50000"), "missing frame evidence")
require(b57.left == 19 && b57.right == 27 && b57.slots == 57, "57 KL15 offsets")
for n in [0, 14, 53, 57, 105, 106, 107, 112, 113, 115, 117, 228] {
    require(LampCounters(.counts, payload: Array((sample57 + sample57).prefix(n))) == nil, "bad count length \(n)")
}
for n in [0, 8, 50, 52, 54, 55, 56, 58, 60, 114] {
    require(LampCounters(.cycles, payload: [UInt8](repeating: 0, count: n)) == nil, "bad KL15 length \(n)")
}
var invalid57 = sample57
invalid57[14...15] = [0xFF, 0xFD]
require(LampCounters(.counts, payload: invalid57)?.left == nil, "reserved word")
var invalidCycle = cycle57
invalidCycle[8] = 128
require(LampCounters(.cycles, payload: invalidCycle)?.right == nil, "reserved KL15")
var oldScan = LampReport(requestedSelection: true)
oldScan.finished = true
oldScan.leftFlag = true
oldScan.rightFlag = false
oldScan.issues = ["4514 收到 114 字节，预计 106，布局待核对，已存原始帧", "4516 收到 57 字节，预计 53，布局待核对，已存原始帧", "条件未满足"]
var legacyFlags = [UInt8](repeating: 0, count: 65)
legacyFlags[7] = 1
let captured = """
[SESSION] G28Beam v1.5 · test
[LAMP BEGIN] BDC
[UDS RX] identity ← BDC 40 | 62 F1 50 0F 26 80 | 3ms
[UDS RX] flags ← BDC 40 | 62 E3 B6 \(legacyFlags.hex) | 4ms
[UDS RX] counts ← BDC 40 | 62 45 14 \(sample57.hex) | 7ms
[UDS RX] cycles ← BDC 40 | 62 45 16 \(cycle57.hex) | 3ms
[LAMP RESULT] test
[SESSION] 会话结束，关闭 TCP
"""
let recovered = LampReport.replay(captured, saved: oldScan)
require(recovered?.countTable == a57 && recovered?.cycleTable == b57 && recovered?.issues == ["条件未满足"], "1.5 upgrade")
for (from, to) in [("62 45 14", "62 45 15"), ("0F 26 80", "0F 20 50"), ("[LAMP RESULT]", ""), ("C3 50", "C3 zz"), ("counts ← BDC 40", "counts ← DME 12")] {
    require(LampReport.replay(captured.replacingOccurrences(of: from, with: to), saved: oldScan) == nil, "untrusted replay \(from)")
}
require(LampReport.replay(captured + "\n" + captured, saved: oldScan) == nil, "mixed sessions")
print("PASS 57 slots, legacy reparse, order, reserved values, truncated and mismatched replies")

let port = UInt16(CommandLine.arguments[2])!
let lampLog = try SessionLog(directory: folder, lampScan: true)
require(lampLog.url.lastPathComponent.contains("-LampScan-"), "lamp scan label")
require(!DiagnosticTask.scan(selectChannels: false, automatic: true).requestsPAD, "strict read cannot request PAD")
require(!DiagnosticTask.scan(selectChannels: true, automatic: false).requestsPAD, "manual scan cannot wake")
let batteryLog = try SessionLog(directory: folder, battery: true)
require(batteryLog.url.lastPathComponent.contains("-Battery-"), "separate battery log")
require(!DiagnosticTask.battery.requestsPAD, "battery task must not request PAD")

func testLamp(_ scenario: String, _ link: ENETLink, _ log: SessionLog) throws {
    let reader = LampReader(link: link, log: log)
    if scenario == "lampWrongID" {
        mustFail { _ = try reader.read(selectChannels: true, check: {}, progress: { _ in }) }
        return
    }
    let report = try reader.read(selectChannels: scenario != "lampReadOnly",
                                 blockedReason: scenario == "lampBlocked" ? "PAD not verified" : nil,
                                 check: {}, progress: { _ in })
    let saved = LampReport.load(log.url)
    require(saved?.summary == report.summary && saved?.left == report.left && saved?.right == report.right,
            "lost lamp report in JSON checkpoint")
    if scenario == "lampFull" {
        require(report.rightCount == 772 && report.rightCycles == 13, "wrong right counters")
        require(report.faults?.count == 2, "missing fault labels")
    }
    if ["lampBlocked", "lampReadOnly", "lampPadInactive"].contains(scenario) {
        require(report.unassigned?.milliamps == 999, "lost unassigned sample")
    }
    if scenario == "lampG28" {
        require(report.finished && !report.complete && report.leftCount == 0 && report.rightCount == 50000, "real G28 count layout")
        require(report.leftCycles == 0 && report.rightCycles == 0 && report.leftFlag == true && report.rightFlag == false, "G28 KL15/flags")
        require(saved?.faultMask == 0x4F && saved?.faultStatus == ["80419A": 0x0F, "8041A5": 0x0F], "DTC status persistence")
        require(saved?.countTable?.slots == 57 && saved?.cycleTable?.slots == 57 && saved?.issues.count == 1, "partial G28 checkpoint")
        return
    }
    if scenario == "lampMixed" {
        require(!report.complete && report.leftCount == nil && report.rightCount == nil && report.leftCycles == nil && report.rightCycles == nil,
                "mixed count and cycle sizes must be rejected")
        return
    }
    let complete = scenario == "lampFull" || scenario == "lampPending"
    require(report.complete == complete, "\(scenario): unexpected completion, issues=\(report.issues)")
    require(report.leftFlag == (scenario != "lampReadOnly"), "\(scenario): wrong flag or lost validated state")
    if !complete && scenario != "lampReadOnly" && scenario != "lampPadInactive" {
        require(!report.issues.isEmpty, "\(scenario): failure not recorded")
    }
    switch scenario {
    case "lampShort", "lampUnsupported", "lampWrongSource", "lampPendingLimit":
        require(report.leftCount == nil && report.leftCycles == nil, "\(scenario): guessed counters")
    case "lampWrongDID":
        require(report.leftCount == 258 && report.leftCycles == nil, "wrong DID or discarded earlier counter")
    default:
        require(report.leftCount == 258 && report.leftCycles == 7, "\(scenario): counter offset or byte order")
    }
    switch scenario {
    case "lampFull", "lampPending", "lampShort", "lampUnsupported":
        require(report.left?.milliamps == 1070 && report.right?.milliamps == 2580,
                "\(scenario): swapped channels, wrong scaling or byte order")
        require(report.left?.forced == true && report.right?.forced == false, "\(scenario): forced flags")
    case "lampInterrupted", "lampSecondDenied":
        require(report.left?.milliamps == 1070 && report.left?.forced == true && report.right == nil,
                "\(scenario): lost first channel or reused it for the failed second channel")
    case "lampReadOnly", "lampBlocked", "lampZero", "lampPadInactive", "lampSelectorDenied", "lampBadSelectorAck",
         "lampWrongDID", "lampWrongSource", "lampPendingLimit":
        require(report.left == nil && report.right == nil, "\(scenario): unverified channel attribution")
    default:
        fatalError("unhandled lamp scenario \(scenario)")
    }
}

func testBattery(_ scenario: String, _ link: ENETLink, _ log: SessionLog) throws {
    let pad = DiagnosticMode(link: link, log: log)
    let entry = try pad.enter(automatic: DiagnosticTask.battery.requestsPAD,
                              beforeWake: { fatalError("battery wake attempt") }, progress: { _ in }, check: {})
    require(entry == .manual && !pad.wakeAttempted, "unexpected PAD")
    var started = false
    let report: BatteryReport
    do {
        report = try BatteryReader(link: link, log: log).read(check: {
            if scenario == "batteryCancel" && started { throw DiagnosticError("cancelled") }
        }, progress: { _ in started = true })
    } catch {
        let expected = ["batteryCancel": "cancelled", "batteryWrongSource": "来源"]
        require(expected[scenario].map { error.localizedDescription.contains($0) } == true,
                "\(scenario): \(error.localizedDescription)")
        return
    }
    require(started, "missing battery progress")
    switch scenario {
    case "batteryNoData", "batteryInvalid":
        require(!report.hasData && !report.lowSupply && report.interruption == nil, "invalid data became valid")
        require(report.soc == nil && report.ampHours == nil && report.previousKm == nil, "invalid values displayed")
        require(report.soh == nil && report.sohQuality == nil && !report.historyRead, "missing fields became valid")
        require(report.referenceSOH == nil, "invalid reference SOH")
        return
    case "batteryMalformedHealth":
        require(report.moduleVolts == 12.6 && report.sensorVolts == 12.5 && report.interruption != nil,
                "lost voltage or accepted truncated SOH record")
        require(report.soh == nil && report.sohQuality == nil && report.soc == nil, "invalid health data")
        return
    case "batteryMalformed", "batteryWrongDID", "batteryInterrupted":
        require(report.moduleVolts == 12.6 && report.interruption != nil && report.soc == nil, "partial results lost")
        require(!report.historyRead && report.sensorVolts == nil, "continued after invalid reply")
        return
    case "batteryLow":
        require(report.moduleVolts == 11.999 && report.lowSupply && report.soc == nil, "low supply did not stop")
        return
    case "batteryLowIBS":
        require(report.moduleVolts == 12 && report.sensorVolts == 11.75 && report.lowSupply, "IBS threshold")
        require(report.current == nil && report.temperature == nil, "continued after low sensor voltage")
        return
    case "batteryLowTerminal":
        require(report.moduleVolts == 12.6 && report.sensorVolts == 11.999 && report.lowSupply, "terminal voltage guard")
        require(report.soc == 74 && report.current == nil && report.temperature == nil, "did not stop after 59A7")
        return
    case "batteryStorage", "batteryPartialStorage", "batteryRawIBS":
        require(report.interruption == nil && report.moduleVolts == 12.6 && !report.lowSupply, "storage read failed")
        require(report.sensorVolts == (scenario == "batteryPartialStorage" ? 12.5 : 12.54), "terminal voltage precedence")
        if scenario == "batteryRawIBS" {
            require(report.current == nil && report.temperature == nil, "sentinels or unverified 40C6 became readings")
            require(report.ibsValidity == 1 && report.alternateSignals == [.terminalVoltage], "lost IBS flag or provenance")
        } else {
            require(report.temperature == -5, "59A8 temperature offset")
            require(report.current == (scenario == "batteryPartialStorage" ? -6 : -4.25), "59B2 current offset / precedence")
            let expected: [BatteryQuery] = scenario == "batteryPartialStorage" ? [.storageTemperature]
                : [.terminalVoltage, .storageTemperature, .storageCurrent]
            require(report.alternateSignals == expected && !report.missingSensors, "incorrect fallback provenance")
        }
        return
    case "batteryRecord", "batterySeparate", "batteryNoHistory", "batterySensor", "batteryNoSOC", "batteryOneChange",
         "batteryNoCapacity", "batteryBadQuality", "batteryMissingQuality", "batteryNoHealth", "batteryPartialSensor",
         "batteryZeroQuality":
        break
    default:
        fatalError("unexpected battery success \(scenario)")
    }
    require(report.moduleVolts == 12.6 && !report.lowSupply && report.interruption == nil, "module voltage")
    require(report.sensorVolts == (scenario == "batterySensor" ? 12.6 : 12.5), "sensor voltage precedence")
    let fallbackTemp = scenario == "batterySensor" || scenario == "batteryPartialSensor"
    require(report.temperature == (fallbackTemp ? -3.5 : 24), "temperature scaling and signed fallback")
    require(report.current == (scenario == "batterySensor" ? -4 : -6), "current scaling / fallback precedence")
    switch scenario {
    case "batterySeparate":
        require(report.soh == 69 && report.sohQuality == 100, "separate health and quality")
    case "batteryZeroQuality":
        require(report.soh == nil && report.sohQuality == nil && report.referenceSOH == 83, "lost zero-quality reference")
    case "batteryBadQuality", "batteryMissingQuality", "batteryNoHealth":
        require(report.soh == nil && report.sohQuality == nil, "unverified health displayed")
        if scenario == "batteryBadQuality" { require(report.referenceSOH == nil, "conflicting zero-quality values") }
    default:
        require(report.soh == 81 && report.sohQuality == 95, "health record offsets")
    }
    require(report.historyRead, "history missing")
    if scenario == "batterySeparate" {
        require(report.soc == 39 && report.ampHours == 92, "separate SOC and capacity")
        require(report.registrationCount == nil && report.latestKm == 45540 && report.previousKm == nil,
                "legacy history and invalid sentinel")
    } else {
        require(report.soc == (scenario == "batteryNoSOC" ? 100 : 74) && report.ampHours == 90,
                "combined record or partial fallback")
        let count = ["batteryNoHistory": 0, "batteryOneChange": 1][scenario] ?? 2
        require(report.registrationCount == count && report.latestKm == (count > 0 ? 72180 : nil) &&
                report.previousKm == (count > 1 ? 38880 : nil), "stale registration history")
    }
}

// Use the actual preconnected TCP descriptor for two read-only sessions.
final class LocalProbe: GatewaySocket {
    let tcp: CableSocket?
    let endpoint: UInt16
    var pending: String?

    init(_ tcp: CableSocket?, port: UInt16) { self.tcp = tcp; endpoint = port }
    func beginConnect(_ host: String, port: UInt16) throws {
        guard let tcp else { fatalError("expected TCP") }
        try tcp.beginConnect("127.0.0.1", port: endpoint)
    }
    func finishConnect(until deadline: TimeInterval) throws { try tcp!.finishConnect(until: deadline) }
    func sendDiscovery(_ local: WiredAddress) throws { pending = "169.254.208.113" }
    func nextAnnouncement(_ local: WiredAddress, until deadline: TimeInterval) throws -> String? {
        defer { pending = nil }
        return pending
    }
}

for mode in ENETMode.allCases {
    for scenario in CommandLine.arguments.dropFirst(3) {
        let log = scenario.hasPrefix("battery") ? batteryLog : (scenario.hasPrefix("lamp") ? lampLog : log)
        let socket: CableSocket
        if scenario == "batteryZeroQuality" {
            let search = GatewaySearch<LocalProbe>(local: carNetwork, log: log, check: {}) { udp in
                LocalProbe(udp ? nil : try CableSocket(local: loop, udp: false, log: log, check: {}), port: port)
            }
            let cached = Gateway(host: "169.254.208.113", modes: [mode])
            _ = try search.resolve(manual: nil, cached: cached) { _, _ in }
            guard let warm = search.takeSocket(host: cached.host, mode: mode)?.tcp else {
                fatalError("real TCP not reused")
            }
            socket = warm
            try search.confirm()
        } else {
            socket = try CableSocket(local: loop, udp: false, log: log, check: {})
            try socket.connect("127.0.0.1", port: port, timeout: 1)
        }
        let link = ENETLink(socket: socket, mode: mode, log: log)
        try link.activate()
        if scenario.hasPrefix("lamp") {
            try testLamp(scenario, link, log)
            print("PASS \(mode.rawValue) \(scenario)")
            continue
        }
        if scenario.hasPrefix("battery") {
            try testBattery(scenario, link, log)
            print("PASS \(mode.rawValue) \(scenario)")
            continue
        }
        if scenario.hasPrefix("pad") {
            let pad = DiagnosticMode(link: link, log: log)
            var wakes = 0
            let run = {
                try pad.enter(automatic: scenario != "padManual", beforeWake: {
                    if scenario == "padCancel" { throw DiagnosticError("cancelled") }
                    wakes += 1
                }, progress: { _ in }, check: {})
            }
            do {
                let result = try run()
                switch scenario {
                case "padActive": require(result == .confirmed, "PAD confirmation")
                case "padAlready", "padAlreadyKL15": require(result == .alreadyActive, "PAD was active")
                case "padManual": require(result == .manual, "unexpected automatic action")
                case "padLost":
                    require(result == .alreadyActive, "setup")
                    mustFail { try pad.ensureActive() }
                case "padRefused", "padNoState", "padUnsupported", "padDriving", "padCranking", "padNotConfirmed", "padChanging":
                    require(result.readOnly, "unconfirmed PAD must remain read only")
                default: fatalError("unexpected PAD result \(scenario)")
                }
            } catch {
                let expected = ["padCancel":"cancelled", "padWrongID":"标识", "padWrongDID":"格式",
                                "padDrop":"关闭连接", "padMalformed":"应答不匹配"]
                require(expected[scenario].map { error.localizedDescription.contains($0) } == true,
                        "\(scenario): \(error.localizedDescription)")
            }
            mustFail { _ = try run() }
            let sent = ["padActive", "padNotConfirmed", "padRefused", "padDrop", "padMalformed"].contains(scenario)
            require(wakes == (sent ? 1 : 0) && pad.wakeAttempted == sent, "unexpected wake \(scenario)")
            print("PASS \(mode.rawValue) \(scenario)")
            continue
        }
        let beam = LeftBeam(link: link, log: log)
        var calls = 0
        do {
            let initial = try beam.inspect()
            if scenario == "healthy" {
                require(!initial.locked, "false positive")
                mustFail { _ = try beam.resetOnce { calls += 1 } }
                require(calls == 0, "unlocked channel must never write")
            } else {
                require(initial.locked, "missing lock")
                try link.idle()
                let outcome = try beam.resetOnce {
                    if scenario == "cancel" { throw DiagnosticError("cancelled") }
                    calls += 1
                }
                switch scenario {
                case "changed": require(outcome == .alreadyClear && calls == 0, "state changed")
                case "locked": require(outcome == .verified && calls == 1, "verification failed")
                case "stuck": require(outcome == .stillLocked && calls == 1, "false success")
                case "limit", "limitClear":
                    require(outcome == .limited(locked: scenario == "limit") && calls == 1, "01 needs independent readback")
                default: fatalError("unexpected result \(scenario)")
                }
            }
        } catch {
            let reason = error.localizedDescription
            let expected = ["refused":"NRC 22", "dropped":"关闭连接", "cancel":"cancelled",
                            "wrongID":"标识", "wrongSource":"来源", "short":"格式",
                            "ackOnly":"超时"]
            require(expected[scenario].map { reason.contains($0) } == true, "\(scenario) failed: \(reason)")
            require(calls == (["refused","dropped","ackOnly"].contains(scenario) ? 1 : 0), "wrong command count")
        }
        mustFail { _ = try beam.resetOnce { fatalError("repeated request") } }
        print("PASS \(mode.rawValue) \(scenario)")
    }
}
try log.check()
let saved = try String(contentsOf: log.url, encoding: .utf8)
for tag in ["TCP TX","TCP RX","PENDING","ALIVE","ACK","复位前复核","复位后回读","31 01 A5 33 07","FL_L","[PAD]","[LIMIT]","PWF=7"] {
    require(saved.contains(tag), "missing log field \(tag)")
}
print("PASS persisted protocol log")
try lampLog.check()
let lampSaved = try String(contentsOf: lampLog.url, encoding: .utf8)
let lampRequests: Set<String> = ["22 F1 50", "22 E3 B6", "22 45 14", "22 45 16", "19 02 0C",
                                 "22 25 31", "2E 45 32 07", "2E 45 32 08", "22 45 32"]
var seenLampRequests = Set<String>()
for line in lampSaved.split(separator: "\n") where line.contains("[UDS TX]") {
    guard line.contains("→ BDC 40 | "), let command = String(line).components(separatedBy: " | ").last,
          lampRequests.contains(command) else { fatalError("unexpected lamp command \(line)") }
    seenLampRequests.insert(command)
}
require(seenLampRequests == lampRequests, "missing lamp requests in saved log")
require(lampSaved.contains("[PENDING]") && lampSaved.contains("[ALIVE]"), "missing lamp transport events")
print("PASS isolated lamp scan log and exact request allowlist")
try batteryLog.check()
let batterySaved = try String(contentsOf: batteryLog.url, encoding: .utf8)
for tag in ["[BATTERY]", "[BATTERY READ]", "[BATTERY SKIP]", "[BATTERY STOP]", "[BATTERY RESULT]",
            "DME 12 | 01 42", "DME 12 | 62 40 AD", "DME 12 | 62 40 B5", "DME 12 | 62 59 AB",
            "DME 12 | 62 58 52", "DME 12 | 62 58 54", "NRC=31", "低于 12 V", "moduleVolts",
            "DME 12 | 62 59 A7", "DME 12 | 62 59 A8", "DME 12 | 62 59 B2", "DME 12 | 62 40 C6 32 C8 FF 9C 17 01",
            "sohQuality", "latestKm"] {
    require(batterySaved.contains(tag), "missing battery log field \(tag)")
}
for line in batterySaved.split(separator: "\n") where line.contains("[UDS TX]") {
    require(line.contains("BDC 40 | 22 F1 50") || line.contains("DME 12 | 01 42") || line.contains("DME 12 | 22 "),
            "unexpected command in battery log \(line)")
}
require(!saved.contains("[BATTERY]") && !batterySaved.contains("FL_L"), "mixed logs")
print("PASS isolated read-only battery log")
