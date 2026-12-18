import Darwin
import Foundation

func verifyConnectionChecks() throws {
    func address(_ ip: String, _ mask: String = "255.255.0.0", _ index: UInt32 = 3) -> WiredAddress {
        WiredAddress(name: "en\(index)", index: index, address: ipv4(ip)!, mask: ipv4(mask)!)
    }
    let local = address("169.254.75.56")
    let second = address("169.254.20.30", "255.255.0.0", 4)
    let privateLAN = address("192.168.8.25", "255.255.255.0", 5)
    require(local.canDiscover && !privateLAN.canDiscover, "discovery only on link-local")
    for mask in ["255.0.0.0", "255.255.255.254", "255.255.255.255", "255.255.254.1", "0.0.0.0"] {
        require(!address(local.ip, mask).canDiscover, "unsafe discovery mask \(mask)")
    }
    require(!address("169.254.0.0").canDiscover && !address("169.254.255.255").canDiscover, "invalid local address")
    let automatic = try WiredAddress.select([local, privateLAN], manual: "")
    let manual = try WiredAddress.select([local, privateLAN], manual: "192.168.8.1")
    let wait = try WiredAddress.select([privateLAN], manual: "")
    require(automatic?.ip == local.ip && manual?.ip == privateLAN.ip && wait == nil, "interface selection")
    mustFail { _ = try WiredAddress.select([local, second], manual: "") }
    mustFail { _ = try WiredAddress.select([local], manual: local.ip) }
    require(CableWaitStage.waiting(hasInterface: false, hasAddress: false, manual: false) == .adapter, "no interface")
    require(CableWaitStage.waiting(hasInterface: true, hasAddress: false, manual: false) == .ipv4, "IPv4 pending")
    require(CableWaitStage.waiting(hasInterface: true, hasAddress: true, manual: false) == .linkLocal, "wait for 169.254")
    require(CableWaitStage.waiting(hasInterface: true, hasAddress: true, manual: true) == .subnet, "manual mismatch")
    let body = Array("DIAGADR10".utf8) + Array(repeating: 0, count: 41)
    let ident = ENETMode.hsfz.frame(0x11, body)
    require(CableSocket.announcement(ident) == .hsfz, "valid HSFZ announcement")
    require(CableSocket.announcement(Array(ident.dropLast())) == nil, "truncated HSFZ announcement")
    require(CableSocket.announcement(ENETMode.hsfz.frame(1, body)) == nil, "non-identification HSFZ packet")
    var window = GatewayDiscoveryWindow(roundStart: 10)
    require(GatewayDiscoveryWindow.maxRounds == 3 && window.deadline == 11, "discovery round budget")
    let gateway = "169.254.208.113"
    var late = GatewayDiscoveryWindow(roundStart: 10)
    late.observe(gateway, at: 10.875)
    require(late.deadline == 11.125, "late first reply still leaves a second gateway time to respond")
    window.observe(gateway, at: 10.125)
    window.observe(gateway, at: 10.25)
    require(window.deadline == 10.375 && window.hosts.count == 1, "duplicate discovery must not extend wait")
    window.observe("169.254.208.114", at: 10.3)
    mustFail { _ = try Gateway.candidates(local: local, manual: nil, last: gateway, discovered: window.hosts.sorted()) }
    let fallback = try Gateway.candidates(local: local, manual: nil, last: gateway, discovered: [])
    require(fallback.first?.host == gateway, "verified gateway priority")
    let foreign = try Gateway.candidates(local: local, manual: nil, last: "192.168.1.1", discovered: [])
    require(foreign.allSatisfy { local.accepts($0.host) }, "off-subnet fallback")
    print("PASS wired selection, progress, gateway timing and ambiguity")
    try verifyGatewaySearch(local: local, log: log)
}

// No real sockets or sleeps. A nil reply ends the current UDP collection window.
private final class GatewayScenario {
    enum Step: Equatable {
        case begin(String, UInt16), broadcast, finish, receive
    }
    enum Failure: Error { case cancelled, refused }
    var steps = [Step]()
    var replies: [String?]
    var refuse: Step?
    var cancelled = false
    var cancelAfter: Step?
    weak var tcp: Socket?

    init(_ replies: [String?] = []) { self.replies = replies }

    func search(_ local: WiredAddress, _ log: SessionLog) -> GatewaySearch<Socket> {
        GatewaySearch(local: local, log: log, check: {
            if self.cancelled { throw Failure.cancelled }
        }, makeSocket: { udp in
            let socket = Socket(self, udp)
            if !udp { self.tcp = socket }
            return socket
        })
    }

    final class Socket: GatewaySocket {
        let scenario: GatewayScenario
        let udp: Bool
        init(_ scenario: GatewayScenario, _ udp: Bool) {
            self.scenario = scenario
            self.udp = udp
        }
        private func record(_ step: Step) throws {
            require(!scenario.cancelled, "socket used after cancellation")
            scenario.steps.append(step)
            if scenario.cancelAfter == step { scenario.cancelled = true }
            if scenario.refuse == step { throw Failure.refused }
        }
        func beginConnect(_ host: String, port: UInt16) throws {
            require(!udp, "connect on UDP")
            try record(.begin(host, port))
        }
        func finishConnect(until deadline: TimeInterval) throws {
            require(!udp, "finish on UDP")
            try record(.finish)
        }
        func sendDiscovery(_ local: WiredAddress) throws {
            require(udp && local.canDiscover, "unexpected broadcast")
            try record(.broadcast)
        }
        func nextAnnouncement(_ local: WiredAddress, until deadline: TimeInterval) throws -> String? {
            require(udp, "receive discovery on TCP")
            try record(.receive)
            return scenario.replies.isEmpty ? nil : scenario.replies.removeFirst()
        }
    }
}

private func verifyGatewaySearch(local: WiredAddress, log: SessionLog) throws {
    let suite = "G28Beam.Test.Gateway.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let host = "169.254.208.113", other = "169.254.208.114"
    defaults.set(host, forKey: "verifiedGateway")
    require(Gateway.cached(on: local, defaults: defaults)?.modes == [.hsfz, .doip], "1.3 address-only cache")
    Gateway.remember("192.168.1.1", mode: .doip, defaults: defaults)
    require(Gateway.cached(on: local, defaults: defaults) == nil, "foreign cached host")
    Gateway.remember(host, mode: .doip, defaults: defaults)
    let cached = Gateway.cached(on: local, defaults: defaults)
    require(cached?.host == host && cached?.modes == [.doip, .hsfz], "persist verified protocol first")
    let begin = GatewayScenario.Step.begin(host, ENETMode.doip.port)

    do {
        let test = GatewayScenario([host, host])
        let search = test.search(local, log)
        let targets = try search.resolve(manual: nil, cached: cached) { round, racing in
            require(round == 1 && racing, "expected cache and discovery in parallel")
        }
        require(test.steps == [begin, .broadcast, .finish, .receive], "UDP must start before TCP completes")
        require(targets.map(\.host) == [host] && targets[0].modes == cached?.modes, "lost cached mode priority")
        require(search.takeSocket(host: other, mode: .doip) == nil &&
                search.takeSocket(host: host, mode: .hsfz) == nil, "reused a mismatched socket")
        let socket = search.takeSocket(host: host, mode: .doip)
        require(socket != nil && socket === test.tcp, "cached TCP socket was not reused")
        require(search.takeSocket(host: host, mode: .doip) == nil, "cached TCP socket reused twice")
        try search.confirm()
        require(test.steps == [begin, .broadcast, .finish, .receive, .receive, .receive], "drain duplicate UDP replies")
        try search.confirm()
        require(test.steps.count == 6, "confirmation must be idempotent")
    }
    do {
        let search = GatewayScenario([other]).search(local, log)
        mustFail { _ = try search.resolve(manual: nil, cached: cached) { _, _ in } }
        let delayed = GatewayScenario([host, host, other]).search(local, log)
        _ = try delayed.resolve(manual: nil, cached: cached) { _, _ in }
        mustFail { try delayed.confirm() }
    }
    for failure in [begin, .finish] {
        let test = GatewayScenario([other])
        test.refuse = failure
        let search = test.search(local, log)
        let targets = try search.resolve(manual: nil, cached: cached) { _, _ in }
        require(targets.map(\.host) == [other], "failed TCP must yield to fresh UDP")
        require(search.takeSocket(host: host, mode: .doip) == nil, "failed TCP reused")
    }
    do {
        let test = GatewayScenario()
        let search = test.search(local, log)
        let targets = try search.resolve(manual: nil, cached: cached) { _, _ in }
        require(targets.map(\.host) == [host] && search.takeSocket(host: host, mode: .doip) != nil,
                "silent UDP discarded a live cached connection")
        require(test.steps == [begin, .broadcast, .finish, .receive], "retried discovery despite live TCP")
        try search.confirm()
    }
    do {
        let test = GatewayScenario()
        test.refuse = .finish
        var rounds = [Int]()
        let targets = try test.search(local, log).resolve(manual: nil, cached: cached) { round, racing in
            rounds.append(round)
            require(racing == (round == 1), "stale TCP carried into later rounds")
        }
        require(rounds == [1, 2, 3] && targets.map(\.host) == [host, "169.254.1.2", "169.254.1.1"],
                "silent UDP and failed TCP must preserve fallback candidates")
    }
    do {
        let test = GatewayScenario([host])
        let manual = Gateway(host: other, modes: [.hsfz])
        let targets = try test.search(local, log).resolve(manual: manual, cached: cached) { _, _ in
            fatalError("manual gateway started discovery")
        }
        require(test.steps.isEmpty && targets.map(\.host) == [other] && targets[0].modes == [.hsfz],
                "manual gateway must bypass both cache and broadcast")
    }
    do {
        let test = GatewayScenario([host])
        test.cancelAfter = .broadcast
        do {
            _ = try test.search(local, log).resolve(manual: nil, cached: cached) { _, _ in }
            fatalError("cancelled search returned a gateway")
        } catch GatewayScenario.Failure.cancelled {}
        require(test.steps == [begin, .broadcast], "cancelled search continued")
        let pending = GatewayScenario([host, other])
        let search = pending.search(local, log)
        _ = try search.resolve(manual: nil, cached: cached) { _, _ in }
        pending.cancelled = true
        do {
            try search.confirm()
            fatalError("cancelled confirmation succeeded")
        } catch GatewayScenario.Failure.cancelled {}
    }
    print("PASS gateway cache, parallel discovery, one-shot reuse, conflicts, fallback and cancellation")
}
