import SwiftUI
import UniformTypeIdentifiers

struct GatewayEditor: View {
    @Binding var host: String
    @State private var draft = ""
    @State private var importing = false
    @State private var candidates = [String]()
    @State private var error = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("自动查找", text: $draft)
                        .keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    Button("恢复自动查找") { draft = ""; error = "" }
                } header: {
                    Text("网关 IPv4 地址")
                } footer: {
                    Text("留空可优先直连上次网关，同时自动查找。手填车辆网关 IP 会跳过自动查找，可用 IP:6801 或 IP:13400 指定协议。请勿填入手机的 IP。")
                }
                Section {
                    Button("从诊断日志提取 IP") { importing = true }
                    ForEach(candidates, id: \.self) { address in
                        Button { draft = address; error = "" } label: {
                            HStack {
                                Text(address).monospacedDigit()
                                Spacer()
                                if draft == address { Image(systemName: "checkmark") }
                            }
                        }
                    }
                } footer: {
                    Text("可选择 DiagBimmer 导出的 TXT 日志。仅在本机查找 169.254 开头的地址，请核对 ZGW 地址后保存。")
                }
                if !error.isEmpty { Text(error).foregroundStyle(.orange) }
            }
            .navigationTitle("车辆网关").navigationBarTitleDisplayMode(.inline)
            .onAppear { draft = host }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        do {
                            _ = try Gateway.manual(draft)
                            host = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                            dismiss()
                        } catch { self.error = error.localizedDescription }
                    }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.plainText, .data]) { result in
                do {
                    let url = try result.get()
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    let file = try FileHandle(forReadingFrom: url)
                    defer { try? file.close() }
                    let text = String(decoding: try file.read(upToCount: 4_194_304) ?? Data(), as: UTF8.self)
                    candidates = Gateway.extractAddresses(text)
                    error = candidates.isEmpty ? "日志中没有可用的车辆地址，请查看连接工具显示的网关 IP。" : ""
                } catch { self.error = error.localizedDescription }
            }
        }
    }
}

struct ConnectionGuide: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("连接前") {
                    Text("停车挂 P 挡、熄火并保证供电稳定。解锁车辆，退出其他诊断 App，接好 ENET 和以太网转接头。")
                    Text("接线后即可点连接并保持在前台，App 会等待有线地址。首次使用请允许访问本地网络。")
                }
                Section("电池诊断") {
                    Text("电池页只读取数据，不会请求进入诊断模式。若能连网关却读不到发动机控制模块，请先确认供电稳定。必要时停车熄火、不踩刹车，快速按三次启动键，看到诊断模式后再读取。电瓶亏电时请先补电。")
                    Text("模块供电为控制模块端电压，电池端电压由车辆另行报告。车型或软件不支持时会显示未读到。标称容量为车辆返回的配置值，不能用来推断剩余寿命。")
                    Text("SOH 是车辆估算值。质量字段为 0 时仅显示参考值，读数冲突时不显示数值。电池页可离线查看上次成功保存的读数。")
                    Text("部分传感器换算参考 [OBDb BMW 3 Series](https://github.com/OBDb/BMW-3-Series)（[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)）。")
                }
                Section("灯光采集") {
                    Text("无须连接车辆即可查看上次计数。打开 1.5 版的完整采集日志时，会从原始应答重新解析 57 项计数，不改动旧文件。")
                    Text("在 P 挡停稳、熄火并确认供电稳定。选「选择左右灯路并采集」后，App 会先读取两侧短路标记、计数和故障记录，再核对诊断模式并逐路选择详细数据源。不会清码或复位。")
                    Text("只读模式不会唤醒或选择通道。4532 数据不返回左右标识，此时即使有电流也不能归到左灯。采集中断时，之前的数据会留在本次日志。")
                    Text("若提示未确认诊断模式，可手动进入后重新采集。若显示控制器不支持或数据格式不符，带回日志即可。不必反复尝试。")
                }
                Section("自动进入诊断模式 · 灯光功能") {
                    Text("默认开启。点击连接后，App 会先核对 BDC，检查车辆电源和端子状态。符合条件时只请求一次唤醒，并独立确认是否进入 PAD。已在诊断模式时跳过唤醒。")
                    Text("没有以太网地址或网关连接时无法唤醒。如果未能自动进入，请保持车辆停稳，不踩刹车，快速按三次启动键，待仪表显示诊断模式后重读。")
                    Text("本功能不启动发动机。请勿在行驶中或电瓶亏电时使用。断开连接不会替你关闭车辆电源，结束后请查看仪表并关闭电源。")
                }
                Section("自动查找失败时") {
                    Text("自动模式会同时尝试上次验证过的地址和网关发现。旧地址失效时会使用新地址。出现多个网关时，请先确认车辆，再手动填写。")
                    Text("部分签名限制广播发现。可用 DiagBimmer 查车辆网关（ZGW）地址，或在它的连接页用 Share diagnostic log 把日志存到「我的 iPhone」。")
                    Text("断开 DiagBimmer，回到本 App 点「车辆网关」。可手填 IP，也可点「从诊断日志提取 IP」。如果日志含网关识别记录，会优先列出对应地址。")
                    Text("建议只填 IP。应用会尝试 6801 和 13400 两个端口，并记住验证过的车辆地址。")
                }
                Section("读取与复位") {
                    Text("唤醒不会复位车灯。自动模式未确认 PAD 时只读灯光。确认已排除实际短路后，才能手动复位左远光。切到后台会断开连接。")
                    Text("复位结果为 01 时仍会回读锁止标记，不再发出复位请求。请保留日志，不要连续操作。")
                    Text("复位仅处理锁止标记。保留当前软件版本时，标记可能再次出现。")
                }
                Section("日志") {
                    Text("日志保存在「文件 → 我的 iPhone → G28 左远光 → ENET-Logs」。每次连接单独记录，离线也能查看和分享。")
                }
            }
            .navigationTitle("有线连接帮助").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}

struct LogsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var urls = [URL]()

    var body: some View {
        NavigationStack {
            List {
                if urls.isEmpty {
                    Text("连接后会在这里保存每次操作的日志。").foregroundStyle(.secondary)
                }
                ForEach(urls, id: \.self) { url in
                    NavigationLink { LogDetail(url: url) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            if let date = try? url.resourceValues(forKeys: [.creationDateKey]).creationDate {
                                Text(date.formatted(date: .numeric, time: .standard))
                            }
                            if url.lastPathComponent.contains("-LampScan-") {
                                Label("灯光采集", systemImage: "headlight.high.beam").font(.caption).foregroundStyle(accent)
                            } else if url.lastPathComponent.contains("-Battery-") {
                                Label("电池诊断 · 只读", systemImage: "bolt.horizontal.circle").font(.caption).foregroundStyle(.mint)
                            }
                            Text(url.lastPathComponent).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .onAppear {
                urls = ((try? FileManager.default.contentsOfDirectory(at: SessionLog.directory, includingPropertiesForKeys: [.creationDateKey])) ?? [])
                    .filter { $0.pathExtension == "log" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
            }
            .navigationTitle("连接日志").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}

private struct LogDetail: View {
    let url: URL
    @State private var content = ""
    @State private var scan: LampReport?

    var body: some View {
        ScrollView {
            if let scan { LampResults(report: scan).padding(.horizontal) }
            Text(content).font(.system(.caption, design: .monospaced))
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle("日志详情").navigationBarTitleDisplayMode(.inline)
        .toolbar { ShareLink(item: url) { Image(systemName: "square.and.arrow.up") } }
        .task {
            while !Task.isCancelled {
                if url.lastPathComponent.contains("-LampScan-") { scan = LampReport.load(url) }
                content = (try? String(contentsOf: url, encoding: .utf8)) ?? "读取日志失败"
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }
}

// Contains no controls that can change the vehicle's power or battery registration.
struct BatteryPanel: View {
    let state: BeamState

    private var report: BatteryReport? {
        if case .batteryReport(let value) = state { return value }
        return nil
    }

    private var indicator: Color {
        if case .failed = state { return .orange }
        if let report, report.lowSupply || !report.hasData || report.interruption != nil { return .orange }
        return accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text("12 V 电池").font(.title3.weight(.semibold))
                Spacer()
                Label("只读", systemImage: "eye").font(.footnote.weight(.medium))
                    .foregroundStyle(accent).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(accent.opacity(0.11), in: Capsule())
            }
            if let report {
                HStack(alignment: .top, spacing: 16) {
                    metric(report.moduleVolts, "模块供电")
                    Divider()
                    metric(report.sensorVolts, "电池端电压")
                }.fixedSize(horizontal: false, vertical: true)
                if showSummaryFirst { readingSummary }
                Divider()
                row("剩余电量 SOC", report.soc.map { "\($0) %" })
                if let lower = report.pastCharge.min(), let upper = report.pastCharge.max() {
                    Text("此前 \(report.pastCharge.count) 次有效电量记录为 \(lower)%–\(upper)%。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if let reference = report.referenceSOH {
                    row("健康度 SOH（参考）", "\(reference) %")
                    Text("车载 SOH 质量字段为 0，读数的可信度未确认。不能据此判断剩余寿命。")
                        .font(.caption).foregroundStyle(.orange)
                } else {
                    row("车载健康度 SOH", report.soh.map { "\($0) %" })
                    if report.conflictingSOH {
                        Text("两项健康度回包不一致，本次不显示数值。").font(.caption).foregroundStyle(.orange)
                    } else if let quality = report.sohQuality {
                        Text("车载 SOH 数据质量为 \(quality)%。请结合冷启动能力判断是否换电瓶。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                row("标称容量", report.ampHours.map { "\($0) Ah" })
                row("电池温度", report.temperature.map { String(format: "%.1f ℃", $0) })
                row("电池电流", report.current.map { String(format: "%+.2f A", $0) })
                if let note = report.sensorNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                if !report.alternateSignals.isEmpty {
                    Text("备用读取成功 · " + report.alternateSignals.map {
                        $0.label.replacingOccurrences(of: "（备用）", with: "")
                    }.joined(separator: "、")).font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                if report.registrationCount == 0 {
                    Label("车辆报告换电登记次数为 0", systemImage: "clock.arrow.circlepath").font(.subheadline)
                } else {
                    row("最近一次换电登记", report.latestKm.map { "\($0.formatted()) km" })
                    row("上一次换电登记", report.previousKm.map { "\($0.formatted()) km" })
                }
                Text("仅显示车辆保存的里程，未登记的电瓶更换不会显示。")
                    .font(.caption).foregroundStyle(.secondary)
                Divider()
            } else if state == .ready {
                Image(systemName: "battery.0percent")
                    .font(.system(size: 50, weight: .light))
                    .overlay(Image(systemName: "questionmark").font(.title2.bold()).offset(x: -3))
                    .foregroundStyle(accent).frame(maxWidth: .infinity, minHeight: 74)
            }
            if !showSummaryFirst { readingSummary }
            if state == .ready { SavedBatteryReading() }
            Divider()
            Text("只读取车辆数据，不自动唤醒、登记电瓶或复位车灯。当前电压受车上负载影响。车载健康度无法替代冷启动电流（CCA）测试。")
                .font(.footnote).lineSpacing(3).foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 24).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.08)))
    }

    private var showSummaryFirst: Bool {
        guard let report else { return false }
        return report.lowSupply || !report.hasData || report.interruption != nil
    }

    private var readingSummary: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                if case .working = state { ProgressView().tint(accent) }
                else { Circle().fill(indicator).frame(width: 8, height: 8) }
                Text(state.title).font(.headline)
            }
            Text(state == .ready
                 ? "停车挂 P 挡，熄火后接好有线 ENET。读取供电电压，并尝试获取剩余电量、健康度、容量、温度、电流和换电记录。"
                 : state.detail)
                .font(.subheadline).foregroundStyle(.secondary).lineSpacing(3)
            if let reason = report?.interruption {
                Text("读取中断 · " + reason).font(.footnote).foregroundStyle(.orange)
            }
            if let report {
                Text(report.date.formatted(date: .abbreviated, time: .standard) + " · 单次读数")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private func metric(_ volts: Double?, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(volts.map { String(format: "%.3f V", $0) } ?? "未读到")
                .font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit()
                .foregroundStyle(volts.map { $0 < 12 ? .orange : accent } ?? .secondary)
                .minimumScaleFactor(0.72).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: String, _ value: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value ?? "未读到").monospacedDigit().fontWeight(.medium)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(value == nil ? Color.secondary : Color.primary)
        }.font(.subheadline)
    }
}

// Local history stays separate from the current session and never starts a connection.
private struct SavedBatteryReading: View {
    @State private var saved: BatteryReport?
    @State private var presented = false

    var body: some View {
        Group {
            if let saved {
                Button { presented = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "clock.arrow.circlepath")
                        VStack(alignment: .leading, spacing: 4) {
                            Text("查看上次电池读数").font(.subheadline.weight(.medium))
                            Text(saved.date.formatted(date: .abbreviated, time: .standard))
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption)
                    }
                    .padding(14)
                    .background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 15))
                }
                .sheet(isPresented: $presented) {
                    NavigationStack {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                Label(saved.date.formatted(date: .abbreviated, time: .standard) + " · 离线记录",
                                      systemImage: "clock").font(.subheadline).foregroundStyle(.secondary)
                                BatteryPanel(state: .batteryReport(saved))
                            }.padding()
                        }
                        .navigationTitle("上次电池读数")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("完成") { presented = false }
                            }
                        }
                    }
                }
            } else {
                Color.clear.frame(height: 0).task {
                    let result = await Task.detached(priority: .utility) { BatteryReport.lastSaved() }.value
                    if !Task.isCancelled { saved = result }
                }
            }
        }
    }
}

struct ScanPanel: View {
    let state: BeamState
    let note: String?
    @State private var lastReading: LampReport?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("远光灯诊断", systemImage: "headlight.high.beam")
                    .font(.headline).foregroundStyle(accent)
                Spacer()
                Text("BDC  ·  0F2680").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            if case .lampReport(let report) = state {
                LampResults(report: report)
            } else if state == .ready {
                if let last = lastReading {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label("上次计数 · 离线", systemImage: "clock.arrow.circlepath")
                            Spacer()
                            Text(last.date.formatted(.dateTime.month().day().hour().minute()))
                        }.font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 24) {
                            ForEach(["左远光", "右远光"], id: \.self) { side in
                                let value = side == "左远光" ? last.leftCount : last.rightCount
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(side).font(.caption).foregroundStyle(.secondary)
                                    Text(value.map(String.init) ?? "—")
                                        .font(.title2.bold().monospacedDigit())
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        Text(last.countTable?.slots == 57
                             ? "57 项解析 · 仅为读取值，右侧数值不代表左侧出厂值。"
                             : "旧版 53 项推算 · 详见原始日志")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(13).background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14))
                } else {
                    Text("左右远光对照").font(.title2.bold())
                }
                Text("停稳挂 P 挡，熄火并接好有线 ENET。请保持供电稳定，采集时不要切到后台。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Divider()
                item("短路标记与故障记录", "E3B6")
                item("短路计数与通电再激活次数", "4514 / 4516")
                item("强制关断、保护状态和电流", "4532")
                Divider()
                Label("仅采集诊断数据，不复位、不清码。", systemImage: "checkmark.shield")
                    .font(.footnote).foregroundStyle(.mint)
                Text("选择左右灯路才能分别读取详细数据。灯未点亮时，电流可能为零。")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                if state.busy {
                    HStack { ProgressView().tint(accent); Text(state.title).font(.headline) }
                } else {
                    Text(state.title).font(.title3.bold()).foregroundStyle(.orange)
                }
                Text(state.detail).font(.subheadline).foregroundStyle(.secondary)
            }
            if let note {
                Label(note, systemImage: "power").font(.footnote).foregroundStyle(accent)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18).background(panel, in: RoundedRectangle(cornerRadius: 20))
        .task(id: state == .ready) {
            guard state == .ready else { return }
            let value = await Task.detached(priority: .utility) { LampReport.latest() }.value
            if !Task.isCancelled { lastReading = value }
        }
    }

    private func item(_ title: String, _ did: String) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.subheadline)
            Spacer(minLength: 0)
            Text(did).font(.caption.monospaced()).foregroundStyle(.secondary)
        }
    }
}

private struct LampResults: View {
    let report: LampReport
    private func yesNo(_ x: Bool?) -> String { x.map { $0 ? "是" : "否" } ?? "—" }
    private func number(_ x: Int?) -> String { x.map(String.init) ?? "—" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(report.title).font(.title3.bold()).foregroundStyle(report.complete ? Color.mint : Color.orange)
            if report.replayed == true {
                Label("从 1.5 版日志离线重算，原文件未改动。", systemImage: "clock.arrow.circlepath")
                    .font(.footnote).foregroundStyle(accent)
            }
            if !report.requestedSelection {
                Text("纯读取没有选择左右灯路，详细数据不归属任一侧。").font(.footnote).foregroundStyle(.secondary)
            }
            if report.issues.isEmpty && report.finished && report.replayed != true {
                Text("本次日志和摘要已保存在手机，可断开网线。").font(.footnote).foregroundStyle(.secondary)
            }
            Grid(horizontalSpacing: 9, verticalSpacing: 10) {
                row("检查项", "左远光", "右远光").foregroundStyle(.secondary)
                Divider()
                row("短路标记", yesNo(report.leftFlag), yesNo(report.rightFlag))
                row("短路计数*", number(report.leftCount), number(report.rightCount))
                row("再激活次数*", number(report.leftCycles), number(report.rightCycles))
                Divider()
                row("强制关断", yesNo(report.left?.forced), yesNo(report.right?.forced))
                row("灯路诊断", report.left?.fault ?? "—", report.right?.fault ?? "—")
                row("输出保护", report.left?.protectionText ?? "—", report.right?.protectionText ?? "—")
                row("电流 mA", number(report.left?.milliamps), number(report.right?.milliamps))
            }.font(.subheadline.monospacedDigit())
            if let counts = report.countTable, let cycles = report.cycleTable, counts.slots == 57, cycles.slots == 57 {
                Text("* 57 项布局 · 左右远光分别取索引 7、8。4514 为双字节大端，4516 为单字节。")
                    .font(.caption).foregroundStyle(accent)
            } else if report.countTable?.slots == 53 || report.cycleTable?.slots == 53 {
                Text("* 旧版 53 项布局，按诊断表推算。").font(.caption).foregroundStyle(.orange)
            }
            Text("再激活次数不代表剩余复位机会。横线表示未取到可靠值，零电流也可能是灯没开。")
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            Text("故障记录 · 待定或已确认").font(.subheadline.bold())
            if let codes = report.faults {
                Text(codes.isEmpty ? "本次未匹配到 80419A 或 8041A5" : codes.joined(separator: "\n"))
                    .font(.footnote.monospacedDigit())
            } else { Text("未取得记录").font(.footnote) }
            if !report.issues.isEmpty {
                Divider()
                Text("已保留原始日志").font(.subheadline.bold())
                ForEach(report.issues.indices, id: \.self) { index in
                    Text(report.issues[index]).font(.footnote).foregroundStyle(.orange)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ label: String, _ left: String, _ right: String) -> some View {
        GridRow {
            Text(label).gridColumnAlignment(.leading)
            Text(left).multilineTextAlignment(.center)
            Text(right).multilineTextAlignment(.center)
        }
    }
}
