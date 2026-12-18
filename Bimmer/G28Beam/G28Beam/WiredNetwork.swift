import Foundation
import Darwin
import Network

func ipString(_ address: in_addr) -> String {
    var value = address
    var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
    inet_ntop(AF_INET, &value, &text, socklen_t(text.count))
    return String(cString: text)
}

func ipv4(_ text: String) -> in_addr? {
    var value = in_addr()
    guard inet_pton(AF_INET, text, &value) == 1 else { return nil }
    return value
}

struct WiredAddress {
    let name: String
    let index: UInt32
    let address: in_addr
    let mask: in_addr

    var ip: String { ipString(address) }
    var broadcast: String { ipString(in_addr(s_addr: address.s_addr | ~mask.s_addr)) }

    func accepts(_ host: String) -> Bool {
        guard let value = ipv4(host), value.s_addr != address.s_addr,
              value.s_addr != (address.s_addr & mask.s_addr), host != broadcast else { return false }
        return value.s_addr & mask.s_addr == address.s_addr & mask.s_addr
    }

    // Only a directed broadcast fully contained in the link-local range is allowed.
    // Reject non-contiguous masks and /31 or /32 networks without a broadcast domain.
    var canDiscover: Bool {
        let hostBits = ~UInt32(bigEndian: mask.s_addr)
        guard index > 0, ip.hasPrefix("169.254."), (3...65535).contains(hostBits),
              hostBits & (hostBits + 1) == 0 else { return false }
        let host = UInt32(bigEndian: address.s_addr) & hostBits
        return host != 0 && host != hostBits
    }

    static func select(_ candidates: [WiredAddress], manual: String) throws -> WiredAddress? {
        if !manual.isEmpty, candidates.contains(where: { $0.ip == manual }) {
            throw DiagnosticError("填入的是手机网卡地址，请改填车辆的网关 IP。")
        }
        let usable = candidates.filter { manual.isEmpty ? $0.canDiscover : $0.accepts(manual) }
        guard usable.count <= 1 else {
            throw DiagnosticError("发现多个有线接口，请只保留连接车辆的网卡。")
        }
        return usable.first
    }

    static func current(wiredNames: Set<String>, log: SessionLog?) -> [WiredAddress] {
        snapshot(wiredNames: wiredNames, log: log).addresses
    }

    // Interface names without an IPv4 address are a progress hint only. They
    // must never become a socket target until the original wired checks pass.
    static func snapshot(wiredNames: Set<String>, log: SessionLog?) -> (addresses: [WiredAddress], hints: Set<String>) {
        var hints = wiredNames
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let head = list else { return ([], hints) }
        defer { freeifaddrs(head) }
        var items = [WiredAddress]()
        for entry in sequence(first: head, next: { $0.pointee.ifa_next }) {
            let item = entry.pointee
            let name = String(cString: item.ifa_name)
            #if os(iOS) && !targetEnvironment(simulator)
            if wiredNames.isEmpty, name != "en0", name.hasPrefix("en"),
               item.ifa_flags & UInt32(IFF_UP) != 0 { hints.insert(name) }
            #endif
            guard let ptr = item.ifa_addr, ptr.pointee.sa_family == AF_INET,
                  let mask = item.ifa_netmask, name.hasPrefix("en") || wiredNames.contains(name) else { continue }
            let address = ptr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let netmask = mask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            let local = WiredAddress(name: name, index: if_nametoindex(name), address: address, mask: netmask)
            let linkLocal = local.ip.hasPrefix("169.254.")
            var ethernet = wiredNames.contains(name)
            #if os(iOS) && !targetEnvironment(simulator)
            // A direct cable can have a local route even when NWPath is unsatisfied.
            if wiredNames.isEmpty, name != "en0", name.hasPrefix("en"), linkLocal {
                ethernet = true
            }
            #endif
            log?.record("NIC", "\(name) flags=\(String(item.ifa_flags, radix: 16)) ethernet=\(ethernet) " +
                        (ethernet ? "index=\(local.index) IPv4=\(local.ip) mask=\(ipString(netmask))" : "ignored"))
            guard ethernet, item.ifa_flags & UInt32(IFF_UP) != 0, local.index > 0,
                  netmask.s_addr != 0, address.s_addr != 0 else { continue }
            if linkLocal || local.ip.hasPrefix("192.168.") || local.ip.hasPrefix("10.") ||
                (UInt32(bigEndian: address.s_addr) >> 20 == 0xAC1) {
                items.append(local)
            }
        }
        return (items, hints)
    }
}

enum CableWaitStage: String {
    case adapter, ipv4, linkLocal, subnet

    static func waiting(hasInterface: Bool, hasAddress: Bool, manual: Bool) -> Self {
        if hasAddress { return manual ? .subnet : .linkLocal }
        return hasInterface ? .ipv4 : .adapter
    }
}

final class CableMonitor {
    private let monitor = NWPathMonitor(requiredInterfaceType: .wiredEthernet)
    private let lock = NSLock()
    private let pathChanged = DispatchSemaphore(value: 0)
    private var wakePending = false
    private var names: Set<String> = []
    private let log: SessionLog

    init(log: SessionLog) {
        self.log = log
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let value = Set(path.availableInterfaces.filter { $0.type == .wiredEthernet }.map(\.name))
            self.lock.lock()
            self.names = value
            // Coalesce updates without losing an event between getifaddrs and wait.
            // The same interface can gain IPv4 without a change to its name.
            let shouldWake = !self.wakePending
            self.wakePending = true
            self.lock.unlock()
            if shouldWake { self.pathChanged.signal() }
            self.log.record("PATH", "wired=\(value.sorted()) status=\(path.status) ipv4=\(path.supportsIPv4) reason=\(path.unsatisfiedReason) gateways=\(path.gateways)")
        }
        monitor.start(queue: DispatchQueue(label: "app.g28beam.path"))
    }

    deinit { monitor.cancel() }

    var wiredNames: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return names
    }

    static let waitSeconds = 60
    private static let fallbackInterval: TimeInterval = 0.1

    func waitForCable(manual: String, check: () throws -> Void,
                      progress: (CableWaitStage, Int) -> Void) throws -> WiredAddress {
        let started = uptime
        let until = started + Double(Self.waitSeconds)
        var lastSummary = "initial"
        var lastStage: CableWaitStage?
        var lastSecond = -1
        var pathWakeups = 0
        var polls = 0
        while uptime < until {
            try check()
            polls += 1
            let names = wiredNames
            let (candidates, hints) = WiredAddress.snapshot(wiredNames: names, log: nil)
            let addresses = candidates.map { "\($0.name)#\($0.index) \($0.ip)/\(ipString($0.mask))" }.sorted()
            let summary = "available=\(addresses) interfaces=\(hints.sorted())"
            if summary != lastSummary {
                log.record("CABLE", summary)
                _ = WiredAddress.current(wiredNames: names, log: log)
                lastSummary = summary
            }
            if let local = try WiredAddress.select(candidates, manual: manual) {
                try check()
                log.record("CABLE READY", "\(local.name)#\(local.index) \(local.ip) wait=\(Int((uptime - started) * 1000))ms polls=\(polls) pathWakeups=\(pathWakeups)")
                return local
            }
            let stage = CableWaitStage.waiting(hasInterface: !hints.isEmpty, hasAddress: !candidates.isEmpty,
                                              manual: !manual.isEmpty)
            let remaining = max(0, Int(ceil(until - uptime)))
            if stage != lastStage || remaining != lastSecond {
                if stage != lastStage || remaining.isMultiple(of: 5) {
                    log.record("CABLE WAIT", "stage=\(stage.rawValue) remaining=\(remaining)s polls=\(polls) pathWakeups=\(pathWakeups)")
                }
                progress(stage, remaining)
                lastStage = stage
                lastSecond = remaining
            }
            // Direct ENET can stay unsatisfied even after a link-local address
            // appears. Sleep off the main thread, then recheck on either trigger.
            let delay = min(Self.fallbackInterval, max(0, until - uptime))
            if pathChanged.wait(timeout: .now() + delay) == .success {
                lock.lock()
                wakePending = false
                lock.unlock()
                pathWakeups += 1
            }
        }
        try check()
        _ = WiredAddress.current(wiredNames: wiredNames, log: log)
        switch lastStage {
        case .adapter, nil:
            throw DiagnosticError("仍未识别有线网卡。请检查转接头和网线，并在设置中确认有「以太网」。")
        case .ipv4:
            throw DiagnosticError("未等到可用的有线 IPv4。请检查「设置 → 以太网」中的地址和车辆供电。")
        case .linkLocal:
            throw DiagnosticError("当前有线地址不适合自动发现。请检查 169.254 网段和子网掩码，或手填已知的同网段车辆网关。")
        case .subnet:
            throw DiagnosticError("车辆网关与手机以太网地址不在同一网段，请检查网关 IP 和子网掩码。")
        }
    }
}

var uptime: TimeInterval { ProcessInfo.processInfo.systemUptime }

// Give a second gateway time to answer instead of trusting the first datagram.
// Duplicate replies from the same gateway never extend the collection window.
struct GatewayDiscoveryWindow {
    static let maxRounds = 3
    private(set) var deadline: TimeInterval
    private(set) var hosts = Set<String>()

    init(roundStart: TimeInterval) {
        deadline = roundStart + 1
    }

    mutating func observe(_ host: String, at now: TimeInterval) {
        if hosts.isEmpty { deadline = now + 0.25 }
        hosts.insert(host)
    }
}

private func systemError(_ operation: String, code: Int32 = errno) -> DiagnosticError {
    let hint = (code == EACCES || code == EPERM) ? "。请检查本地网络权限和签名能力" : ""
    return DiagnosticError("\(operation) · \(String(cString: strerror(code))) (\(code))\(hint)")
}

// Each socket belongs to the worker thread and is bound to one physical interface.
final class CableSocket {
    let fd: Int32
    private let log: SessionLog
    private let check: () throws -> Void
    private(set) var peer = ""

    init(local: WiredAddress, udp: Bool, log: SessionLog, check: @escaping () throws -> Void) throws {
        self.log = log
        self.check = check
        let socketFD = Darwin.socket(AF_INET, udp ? SOCK_DGRAM : SOCK_STREAM, 0)
        guard socketFD >= 0 else { throw systemError("创建套接字") }
        do {
            var option: Int32 = 1
            var index = local.index
            guard setsockopt(socketFD, IPPROTO_IP, IP_BOUND_IF, &index, 4) == 0,
                  setsockopt(socketFD, SOL_SOCKET, SO_NOSIGPIPE, &option, 4) == 0,
                  fcntl(socketFD, F_SETFL, O_NONBLOCK) == 0 else { throw systemError("绑定有线网卡") }
            if udp && setsockopt(socketFD, SOL_SOCKET, SO_BROADCAST, &option, 4) != 0 {
                throw systemError("启用网关发现")
            }
            let result = Self.withEndpoint(local.address, 0) { Darwin.bind(socketFD, $0, $1) }
            guard result == 0 else { throw systemError("绑定 \(local.ip)") }
            fd = socketFD
            log.record("BIND", "\(udp ? "UDP" : "TCP") \(local.name)#\(index) \(local.ip)")
        } catch {
            Darwin.close(socketFD)
            throw error
        }
    }

    deinit { Darwin.close(fd) }

    private static func withEndpoint<T>(_ ip: in_addr, _ port: UInt16, _ action: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var endpoint = sockaddr_in()
        endpoint.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        endpoint.sin_family = sa_family_t(AF_INET)
        endpoint.sin_addr = ip
        endpoint.sin_port = port.bigEndian
        return withUnsafePointer(to: &endpoint) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { action($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    func ready(until end: TimeInterval, writing: Bool = false) throws -> Bool {
        let event = Int16(writing ? POLLOUT : POLLIN)
        var state = pollfd(fd: fd, events: event, revents: 0)
        while uptime < end {
            try check()
            let wait = max(1, min(150, Int32((end - uptime) * 1000)))
            let count = Darwin.poll(&state, 1, wait)
            if count > 0 { return true } // recv or SO_ERROR also identifies EOF and hangups.
            if count < 0 && errno != EINTR { throw systemError("网络等待") }
        }
        return false
    }

    // Start a nonblocking handshake. The owner can issue discovery datagrams
    // before waiting on this descriptor. No diagnostic bytes are written here.
    func beginConnect(_ host: String, port: UInt16) throws {
        guard let ip = ipv4(host) else { throw DiagnosticError("网关 IP 无效。") }
        peer = "\(host):\(port)"
        try check()
        log.record("TCP", "connect \(peer)")
        let result = Self.withEndpoint(ip, port) { Darwin.connect(fd, $0, $1) }
        guard result == 0 || errno == EINPROGRESS else { throw systemError("连接 \(peer)") }
    }

    func finishConnect(until deadline: TimeInterval) throws {
        guard try ready(until: deadline, writing: true) else { throw DiagnosticError("连接 \(peer) 超时") }
        try check()
        var code: Int32 = 0
        var size = socklen_t(MemoryLayout.size(ofValue: code))
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &code, &size) == 0 else { throw systemError("连接状态") }
        if code != 0 { throw systemError("连接 \(peer)", code: code) }
        log.record("TCP", "connected \(peer)")
    }

    func connect(_ host: String, port: UInt16, timeout: Double) throws {
        try beginConnect(host, port: port)
        try finishConnect(until: uptime + timeout)
    }

    func send(_ data: [UInt8], until end: TimeInterval) throws {
        try data.withUnsafeBytes { raw in
            var done = 0
            while done < data.count {
                guard try ready(until: end, writing: true) else { throw DiagnosticError("发送超时。") }
                try check()
                let sent = Darwin.send(fd, raw.baseAddress!.advanced(by: done), data.count - done, 0)
                if sent < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                guard sent > 0 else { throw systemError("发送失败") }
                log.record("TCP TX", "\(peer) len=\(sent) \(data[done..<(done + sent)].hex)")
                done += sent
            }
        }
    }

    func read(_ length: Int, until end: TimeInterval) throws -> [UInt8] {
        var result = [UInt8](repeating: 0, count: length)
        try result.withUnsafeMutableBytes { raw in
            var done = 0
            while done < length {
                guard try ready(until: end) else { throw DiagnosticError("等待车辆响应超时（\(done)/\(length) 字节）。") }
                let received = recv(fd, raw.baseAddress!.advanced(by: done), length - done, 0)
                if received == 0 { throw DiagnosticError("车辆网关已关闭连接，请重新读取。") }
                if received < 0 && (errno == EAGAIN || errno == EINTR) { continue }
                guard received > 0 else { throw systemError("接收失败") }
                log.record("TCP RX", "\(peer) len=\(received) \(raw[done..<(done + received)].hex)")
                done += received
            }
        }
        return result
    }

    static func announcement(_ packet: [UInt8]) -> ENETMode? {
        if packet.count >= 44, let (type, size) = try? ENETMode.hsfz.parseHeader(Array(packet.prefix(6))),
           type == 0x11, size == packet.count - 6, packet.dropFirst(6).starts(with: "DIAGADR10".utf8) {
            return .hsfz
        }
        if packet.count >= 40, let (type, size) = try? ENETMode.doip.parseHeader(Array(packet.prefix(8))),
           type == 4, size == packet.count - 8 { return .doip }
        return nil
    }

    func sendDiscovery(_ local: WiredAddress) throws {
        guard local.canDiscover else { throw DiagnosticError("当前网段不允许自动发现车辆网关。") }
        let probes: [(UInt16, [UInt8])] = [(6811, [0,0,0,0,0,0x11]), (13400, [3,0xFC,0,1,0,0,0,0])]
        for (port, bytes) in probes {
            try check()
            let sent = Self.withEndpoint(in_addr(s_addr: local.address.s_addr | ~local.mask.s_addr), port) {
                Darwin.sendto(fd, bytes, bytes.count, 0, $0, $1)
            }
            let result = sent < 0 ? systemError("广播发现").message : "sent=\(sent)"
            log.record("UDP TX", "\(local.broadcast):\(port) \(bytes.hex) \(result)")
        }
    }

    func nextAnnouncement(_ local: WiredAddress, until deadline: TimeInterval) throws -> String? {
        // IPv4 replies can be queued while the worker is reading the BDC.
        // Drain queued replies even if the wall-clock window already elapsed.
        while true {
            try check()
            if uptime < deadline, try ready(until: deadline) == false { return nil }
            var remote = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            var data = [UInt8](repeating: 0, count: 2048)
            let length = withUnsafeMutablePointer(to: &remote) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &data, 2048, 0, $0, &size)
                }
            }
            if length < 0, errno == EINTR { continue }
            if length < 0, errno == EAGAIN || errno == EWOULDBLOCK { return nil }
            guard length >= 0 else { throw systemError("接收网关广播") }
            let host = ipString(remote.sin_addr)
            let packet = Array(data.prefix(length))
            let port = UInt16(bigEndian: remote.sin_port)
            // Gateway announcements may include a VIN and MAC. Keep those fields out of logs.
            let kind = Self.announcement(packet)
            log.record("UDP RX", "\(host):\(port) len=\(length) header=\(packet.prefix(8).hex) mode=\(kind?.rawValue ?? "-")")
            guard kind != nil && local.accepts(host) else {
                if uptime > deadline + 1 { throw DiagnosticError("网关公告异常，已停止自动连接。") }
                continue
            }
            return host
        }
    }
}

// Discovery starts while the kernel completes the saved endpoint's TCP handshake.
// Only the session worker owns the sockets. No second diagnostic session is created.
protocol GatewaySocket: AnyObject {
    func beginConnect(_ host: String, port: UInt16) throws
    func finishConnect(until deadline: TimeInterval) throws
    func sendDiscovery(_ local: WiredAddress) throws
    func nextAnnouncement(_ local: WiredAddress, until deadline: TimeInterval) throws -> String?
}

extension CableSocket: GatewaySocket {}

final class GatewaySearch<S: GatewaySocket> {
    private let local: WiredAddress
    private let log: SessionLog
    private let check: () throws -> Void
    private let makeSocket: (Bool) throws -> S
    private var prepared: (host: String, mode: ENETMode, socket: S)?
    private var confirmation: (udp: S, host: String, deadline: TimeInterval)?
    private let ambiguous = DiagnosticError("上次网关与当前响应不一致或有多个网关，请核对车辆并手动指定 IP。")

    init(local: WiredAddress, log: SessionLog, check: @escaping () throws -> Void,
         makeSocket: @escaping (Bool) throws -> S) {
        self.local = local
        self.log = log
        self.check = check
        self.makeSocket = makeSocket
    }

    func takeSocket(host: String, mode: ENETMode) -> S? {
        guard let saved = prepared, saved.host == host, saved.mode == mode else { return nil }
        prepared = nil
        return saved.socket
    }

    // The cached host and first UDP announcement agreed. The remaining 250 ms
    // may overlap reads, but must finish before wake, publication or any write.
    func confirm() throws {
        try check()
        guard let pending = confirmation else { return }
        try collect(pending.udp, matching: pending.host, until: pending.deadline)
        confirmation = nil
        log.record("DISCOVERY", "single gateway confirmed \(pending.host)")
    }

    private func collect(_ socket: S, matching host: String, until deadline: TimeInterval) throws {
        for _ in 0..<64 {
            try check()
            guard let next = try socket.nextAnnouncement(local, until: deadline) else {
                try check()
                return
            }
            guard next == host else {
                log.record("DISCOVERY", "conflict \(host) <> \(next)")
                throw ambiguous
            }
        }
        throw DiagnosticError("网关回复过多，请检查有线网络。")
    }

    func resolve(manual: Gateway?, cached: Gateway?,
                 progress: (Int, Bool) -> Void) throws -> [Gateway] {
        try check()
        if let manual {
            return try Gateway.candidates(local: local, manual: manual, last: nil, discovered: [])
        }
        guard local.canDiscover else { throw DiagnosticError("未取得有效的有线直连地址。") }
        let previous = cached.flatMap { local.accepts($0.host) ? $0 : nil }
        let start = uptime
        var tcp: S?
        if let previous, let mode = previous.modes.first {
            do {
                let socket = try makeSocket(false)
                try check()
                log.record("CACHE", "try \(previous.host):\(mode.port) via \(local.name)")
                try socket.beginConnect(previous.host, port: mode.port)
                tcp = socket
            } catch {
                try check()
                log.record("CACHE", "unavailable · \(error.localizedDescription)")
            }
        }

        let udp: S?
        do { udp = try makeSocket(true) } catch {
            try check()
            log.record("DISCOVERY", "UDP 不可用 · \(error.localizedDescription)")
            udp = nil
        }
        for round in 1...GatewayDiscoveryWindow.maxRounds {
            try check()
            progress(round, tcp != nil)
            var window = GatewayDiscoveryWindow(roundStart: uptime)
            if let udp {
                log.record("DISCOVERY", "round=\(round) interface=\(local.name)#\(local.index) broadcast=\(local.broadcast)")
                try udp.sendDiscovery(local)
            }
            if let socket = tcp, let previous, let mode = previous.modes.first {
                do {
                    try check()
                    // Don't let a stale IP hold up fresh announcements for the normal TCP timeout.
                    try socket.finishConnect(until: start + 0.30)
                    prepared = (previous.host, mode, socket)
                } catch {
                    try check()
                    log.record("CACHE", "miss · \(error.localizedDescription)")
                }
                tcp = nil
            }
            try check()
            let until = prepared == nil ? window.deadline : min(window.deadline, uptime + 0.25)
            let first = try udp?.nextAnnouncement(local, until: until)
            try check()
            if let first { window.observe(first, at: uptime) }
            if let prepared, let previous {
                if let first, let udp {
                    guard first == prepared.host else {
                        log.record("DISCOVERY", "cache conflict \(prepared.host) <> \(first)")
                        throw ambiguous
                    }
                    confirmation = (udp, first, window.deadline)
                }
                log.record("CACHE", "hit \(prepared.host) elapsed=\(Int((uptime - start) * 1000))ms udp=\(first ?? "-")")
                // A live cached endpoint is the only candidate. Preserve the alternate
                // protocol on this address; do not jump to an unrelated default.
                return [previous]
            }
            if let first, let udp {
                try collect(udp, matching: first, until: window.deadline)
                log.record("DISCOVERY", "found=\(first) elapsed=\(Int((uptime - start) * 1000))ms")
                return try Gateway.candidates(local: local, manual: nil, last: nil, discovered: [first])
            }
            if udp == nil { break }
        }
        try check()
        let targets = try Gateway.candidates(local: local, manual: nil, last: previous?.host, discovered: [])
        log.record("FALLBACK", "no announcements · candidates=\(targets.map(\.host))")
        guard !targets.isEmpty else { throw DiagnosticError("没有可用网关，请确认车辆供电和本地网络权限。") }
        return targets
    }
}
