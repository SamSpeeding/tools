import Foundation

enum DiagnosticTask: Equatable {
    case light(automatic: Bool)
    case scan(selectChannels: Bool, automatic: Bool)
    case battery

    var requestsPAD: Bool {
        self == .light(automatic: true) || self == .scan(selectChannels: true, automatic: true)
    }
}

enum BeamState: Equatable {
    case batteryReport(BatteryReport)
    case lampReport(LampReport)
    case ready, working(String, detail: String? = nil), locked, clear, sending, verified, stillLocked, failed(String)
    case lockedReadOnly, limitResult(Bool)

    var busy: Bool {
        switch self {
        case .working, .sending, .locked: return true
        default: return false
        }
    }

    var title: String {
        switch self {
        case .lampReport(let report): return report.title
        case .batteryReport(let report): return report.title
        case .ready: return "等待读取"
        case .working(let message, _): return message
        case .locked: return "BDC 报告已锁止"
        case .lockedReadOnly: return "已锁止 · 本次只读"
        case .limitResult(let locked): return locked ? "回读仍锁止 · 01" : "回读未锁止 · 01"
        case .clear: return "未检测到锁止"
        case .sending: return "正在复核与复位"
        case .verified: return "已确认解除锁止"
        case .stillLocked: return "回读仍显示锁止"
        case .failed: return "本次操作已停止"
        }
    }

    var detail: String {
        switch self {
        case .lampReport(let report): return report.issues.first ?? "原始报文与采集摘要已保存在本机。"
        case .batteryReport(let report): return report.advice
        case .ready: return "请先停稳、挂 P 挡、熄火，确保供电稳定，再接好有线 ENET。"
        case .working(_, let detail):
            return detail ?? "保持前台运行和网线连接，允许访问本地网络。"
        case .locked: return "BDC 报告左远光短路标记。若上次返回 01，请勿重复复位。"
        case .lockedReadOnly: return "未确认诊断模式，已保存灯光状态，未执行复位。可手动进入诊断模式后重新读取。"
        case .limitResult: return "控制器返回 01，已单独回读左远光标记。请保留日志，勿重复复位。"
        case .clear: return "左远光输出状态正常，无需复位。"
        case .sending: return "请保持前台运行，等待控制器返回状态。"
        case .verified: return "左远光锁止标记已从 1 变为 0。可在车辆休眠并唤醒后再次读取。"
        case .stillLocked: return "控制器已应答，左远光的锁止标记仍为 1。请保留日志。"
        case .failed(let reason): return reason
        }
    }
}

private extension CableWaitStage {
    func display(remaining: Int) -> BeamState {
        let title: String
        let hint: String
        switch self {
        case .adapter:
            title = "等待有线网卡"
            hint = "请接好 ENET 和转接头，车辆休眠时先解锁开门。保持前台，识别后会自动继续。"
        case .ipv4:
            title = "等待有线 IPv4"
            hint = "iPhone 还没有可用的以太网地址。请保持连接，分配地址后会自动继续。"
        case .linkLocal:
            title = "等待直连地址"
            hint = "已发现有线 IPv4。自动查找需要 169.254 网段，其他网段请手填已知的车辆网关。"
        case .subnet:
            title = "等待同网段地址"
            hint = "已发现有线 IPv4。请确认填入的车辆网关与手机的以太网地址在同一网段。"
        }
        return .working("\(title) · \(remaining) 秒", detail: hint)
    }
}

// Socket ownership stays on one worker. The UI can only set lock-protected flags.
final class Session: @unchecked Sendable {
    let log: SessionLog
    private let lock = NSLock()
    private var cancelled = false
    private var confirmed = false
    private var committed = false
    private var wakeAttempted = false
    private let update: @Sendable (BeamState, String?) -> Void
    private let powerNote: @Sendable (String) -> Void

    init(log: SessionLog, powerNote: @escaping @Sendable (String) -> Void,
         update: @escaping @Sendable (BeamState, String?) -> Void) {
        self.log = log
        self.powerNote = powerNote
        self.update = update
    }

    func confirm() {
        lock.lock()
        defer { lock.unlock() }
        if !cancelled && !committed {
            confirmed = true
            log.record("USER", "已确认单路复位")
        }
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
        log.record("STOP", "cancelled, writeStarted=\(committed)")
    }

    private func check() throws {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { throw DiagnosticError("连接已结束。") }
    }

    private var requested: Bool {
        lock.lock()
        defer { lock.unlock() }
        return confirmed && !cancelled
    }

    private func commit(before deadline: TimeInterval) throws {
        lock.lock()
        defer { lock.unlock() }
        guard confirmed && !cancelled && !committed && uptime < deadline else {
            throw DiagnosticError("确认已过期，请重新读取。")
        }
        committed = true
    }

    func run(manualAddress: String, task: DiagnosticTask) {
        let automatic = task.requestsPAD
        var activeBeam: LeftBeam?
        var lastEndpoint: String?
        defer { log.record("SESSION", "会话结束，关闭 TCP") }
        do {
            let manual = try Gateway.manual(manualAddress)
            log.record("START", "wired ENET, task=\(task), mode=\(manual?.host ?? "auto") autoPAD=\(automatic)")
            let monitor = CableMonitor(log: log)
            let local = try monitor.waitForCable(manual: manual?.host ?? "", check: check) { stage, remaining in
                self.update(stage.display(remaining: remaining), nil)
            }
            let cached = manual == nil ? Gateway.cached(on: local) : nil
            let search = GatewaySearch<CableSocket>(local: local, log: log, check: check) { udp in
                try CableSocket(local: local, udp: udp, log: self.log, check: self.check)
            }
            let targets = try search.resolve(manual: manual, cached: cached) { round, racing in
                if racing {
                    self.update(.working("直连上次网关", detail: "同时查找当前网关，地址变化时自动切换。"), cached?.host)
                } else {
                    self.update(.working("查找车辆网关 · \(round)/\(GatewayDiscoveryWindow.maxRounds)",
                                         detail: "有线地址已就绪，正在等待车辆网关回应。"), local.ip)
                }
            }
            try checkCable(local, monitor)
            let (link, pad, outcome, host) = try connect(local: local, monitor: monitor, targets: targets,
                                                         search: search, automatic: automatic)
            let endpoint = "\(link.mode.rawValue) · \(link.socket.peer)"
            lastEndpoint = endpoint
            if task == .battery {
                // The connection has only verified the BDC identity. No PAD request
                // and no lamp state machine exist on this path.
                let report = try BatteryReader(link: link, log: log).read(check: check, beforeSave: {
                    try search.confirm()
                    try self.checkCable(local, monitor)
                }) { self.update(.working($0), endpoint) }
                try rememberVerified(host: host, mode: link.mode)
                update(.batteryReport(report), endpoint)
                return
            }
            if case let .scan(selectChannels, _) = task {
                // The scanner never arms LeftBeam or enters its confirmation loop.
                try search.confirm()
                try checkCable(local, monitor)
                try rememberVerified(host: host, mode: link.mode)
                log.record("PAD", outcome.note)
                powerNote(outcome.note)
                let reason = outcome.readOnly ? "诊断模式未确认，本次只读。请手动进入诊断模式后再采集。" : nil
                let report = try LampReader(link: link, log: log).read(selectChannels: selectChannels, blockedReason: reason, check: {
                    try self.checkCable(local, monitor)
                }, progress: { item in
                    self.update(.working(item, detail: "正在逐项保存。请保持前台，暂时不要拔线。"), endpoint)
                })
                try log.check()
                update(.lampReport(report), endpoint)
                return
            }
            let beam = LeftBeam(link: link, log: log)
            activeBeam = beam
            log.record("PAD", outcome.note)
            powerNote(outcome.note)
            update(.working("读取左远光状态"), endpoint)
            let first = try beam.inspect()
            try search.confirm()
            try checkCable(local, monitor)
            try rememberVerified(host: host, mode: link.mode)
            guard first.locked else {
                update(.clear, endpoint)
                return
            }
            if outcome.readOnly {
                log.record("RESULT", "未确认 PAD，仅展示读取结果，不进入复位流程")
                update(.lockedReadOnly, endpoint)
                return
            }

            let deadline = uptime + 120
            update(.locked, endpoint)
            log.record("ARM", "等待手动确认，有效期 120 秒")
            while !requested {
                try check()
                guard uptime < deadline else { throw DiagnosticError("等待确认超时，请重新读取。") }
                try link.idle()
            }
            update(.sending, endpoint)
            if automatic { try pad.ensureActive() }
            let result = try beam.resetOnce {
                try self.checkCable(local, monitor)
                try self.commit(before: deadline)
            }
            let state: BeamState
            switch result {
            case .alreadyClear: state = .clear
            case .verified: state = .verified
            case .stillLocked: state = .stillLocked
            case .limited(let locked): state = .limitResult(locked)
            }
            log.record("RESULT", state.title)
            update(state, endpoint)
        } catch {
            let uncertain = activeBeam?.writeAttempted == true
            let message = error.localizedDescription + (uncertain ? " 复位未获确认，请先读状态，切勿连续重试。" : (wakeAttempted ? " 已请求过唤醒，请检查仪表和车辆电源。" : ""))
            log.record("END", message)
            update(.failed(message), lastEndpoint)
        }
    }

    private func checkCable(_ local: WiredAddress, _ monitor: CableMonitor) throws {
        try check()
        let available = WiredAddress.current(wiredNames: monitor.wiredNames, log: log)
        guard available.contains(where: {
            $0.index == local.index && $0.ip == local.ip && $0.mask.s_addr == local.mask.s_addr
        }) else {
            throw DiagnosticError("有线网卡已改变，操作已中止。")
        }
    }

    private func rememberVerified(host: String, mode: ENETMode) throws {
        log.record("CACHE", "verified \(host):\(mode.port) · \(mode.rawValue)")
        try log.check()
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { throw DiagnosticError("连接已结束。") }
        Gateway.remember(host, mode: mode)
    }

    private func connect(local: WiredAddress, monitor: CableMonitor, targets: [Gateway],
                         search: GatewaySearch<CableSocket>, automatic: Bool,
                         allowRetry: Bool = true) throws -> (ENETLink, DiagnosticMode, DiagnosticMode.Result, String) {
        let started = uptime
        var lastFailure = ""
        var connected = false
        for gateway in targets {
            for mode in gateway.modes {
                try check()
                let endpoint = "\(mode.rawValue) · \(gateway.host):\(mode.port)"
                update(.working("连接车辆网关 · \(mode.rawValue)"), endpoint)
                let reused = search.takeSocket(host: gateway.host, mode: mode)
                let socket = try reused ?? CableSocket(local: local, udp: false, log: log, check: check)
                let link = ENETLink(socket: socket, mode: mode, log: log)
                do {
                    if reused == nil {
                        try socket.connect(gateway.host, port: mode.port, timeout: 3)
                    } else {
                        log.record("CACHE", "reuse \(endpoint)")
                    }
                    connected = true
                    try link.activate()
                } catch {
                    try search.confirm()
                    log.record("CONNECT FAILED", "\(endpoint) · \(error.localizedDescription)")
                    lastFailure = error.localizedDescription
                    continue
                }
                update(.working("核对 BDC 标识"), endpoint)
                let pad = DiagnosticMode(link: link, log: log)
                // Only read operations can fall back. Never switch a live or rejected ECU identity.
                do {
                    let outcome = try pad.enter(automatic: automatic, beforeWake: {
                        try search.confirm()
                        try self.checkCable(local, monitor)
                        self.wakeAttempted = true
                        self.powerNote("已请求唤醒 · 结束后请检查电源")
                    }, progress: { self.update(.working($0), endpoint) }, check: check)
                    log.record("LINK", "verified \(endpoint)")
                    return (link, pad, outcome, gateway.host)
                } catch {
                    log.record("PREP FAILED", "\(endpoint) · \(error.localizedDescription)")
                    if wakeAttempted || link.receivedBDC { throw error }
                    try search.confirm()
                    lastFailure = error.localizedDescription
                }
            }
        }
        try check()
        // The iOS privacy prompt may have rejected the first socket synchronously.
        // Only retry if no TCP connection ever succeeded. No UDS replay.
        if allowRetry, !connected, !targets.isEmpty, uptime - started < 2 {
            log.record("CONNECT", "首次连接立即失败，稍候再尝试一次 TCP 连接")
            update(.working("等待本地网络权限"), local.ip)
            for _ in 0..<25 { try check(); Thread.sleep(forTimeInterval: 0.12) }
            return try connect(local: local, monitor: monitor, targets: targets, search: search, automatic: automatic, allowRetry: false)
        }
        let hint = connected ? "网关已连接，未取得 BDC 有效应答。" : "无法连接车辆。请允许本地网络访问，检查网关 IP，断开其他诊断 App。"
        throw DiagnosticError(hint + " " + lastFailure)
    }
}
