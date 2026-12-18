import SwiftUI
import UIKit

enum BeamPage: Hashable { case scan, light, battery }

@MainActor
final class BeamModel: ObservableObject {
    @Published var state: BeamState = .ready
    @Published var endpoint: String?
    @Published var logURL: URL?
    @Published var powerNote: String?
    private var session: Session?
    private var runID = UUID()

    @Published private(set) var page = BeamPage.scan
    var batteryMode: Bool { page == .battery }
    var scanMode: Bool { page == .scan }

    func select(_ newPage: BeamPage) {
        guard !state.busy, page != newPage else { return }
        endpoint = nil
        logURL = nil
        powerNote = nil
        state = .ready
        page = newPage
    }

    func connect(to address: String, automatic: Bool, selectChannels: Bool = false) {
        guard !state.busy else { return }
        do {
            let task: DiagnosticTask
            switch page {
            case .scan: task = .scan(selectChannels: selectChannels, automatic: automatic)
            case .light: task = .light(automatic: automatic)
            case .battery: task = .battery
            }
            let log = try SessionLog(battery: batteryMode, lampScan: scanMode)
            log.record("APP", "\(UIDevice.current.model) iOS \(UIDevice.current.systemVersion) · build \(Bundle.main.infoDictionary?["CFBundleVersion"] ?? "-")")
            logURL = log.url
            let id = UUID()
            runID = id
            endpoint = nil
            powerNote = nil
            state = .working("准备连接")
            let job = Session(log: log, powerNote: { [weak self] note in
                DispatchQueue.main.async {
                    guard let self, self.runID == id else { return }
                    self.powerNote = note
                }
            }) { [weak self] state, endpoint in
                DispatchQueue.main.async {
                    guard let self, self.runID == id else { return }
                    self.state = state
                    self.endpoint = endpoint
                    if !state.busy {
                        self.session = nil
                        UIApplication.shared.isIdleTimerDisabled = false
                    }
                }
            }
            session = job
            UIApplication.shared.isIdleTimerDisabled = true
            DispatchQueue.global(qos: .userInitiated).async {
                job.run(manualAddress: address, task: task)
            }
        } catch {
            state = .failed("无法创建沙盒日志，请检查可用空间。\(error.localizedDescription)")
        }
    }

    func confirm() {
        guard page == .light, state == .locked else { return }
        state = .sending
        session?.confirm()
    }

    func disconnect() {
        guard let session else { return }
        session.cancel()
        runID = UUID()
        self.session = nil
        endpoint = nil
        UIApplication.shared.isIdleTimerDisabled = false
        state = state == .sending ? .failed("会话中断，复位结果未知，请重新读状态。") : .ready
    }

    func activity(_ phase: ScenePhase) {
        session?.log.record("APP", "scene=\(phase)")
        if phase == .background { disconnect() }
    }
}

@main
struct G28BeamApp: App {
    @StateObject private var model = BeamModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Dashboard(model: model)
                .preferredColorScheme(.dark)
                .onChange(of: phase) { model.activity($0) }
        }
    }
}

let accent = Color(red: 0.32, green: 0.81, blue: 1)
let panel = Color(red: 0.088, green: 0.111, blue: 0.144)

private struct Dashboard: View {
    @ObservedObject var model: BeamModel
    private let canvas = Color(red: 0.035, green: 0.049, blue: 0.069)
    @AppStorage("manualHost") private var host = ""
    @AppStorage("automaticPAD") private var automatic = true
    @State private var editGateway = false
    @State private var showLogs = false
    @State private var confirm = false
    @State private var chooseScan = false
    @State private var help = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 21) {
                    if model.scanMode {
                        ScanPanel(state: model.state, note: model.powerNote)
                    } else if model.batteryMode {
                        BatteryPanel(state: model.state)
                    } else {
                        lightPanel
                    }

                    VStack(spacing: 0) {
                        HStack(spacing: 14) {
                            Image(systemName: "cable.connector").frame(width: 22).foregroundStyle(accent)
                            Text("有线 ENET")
                            Spacer()
                            Button { help = true } label: {
                                Image(systemName: "questionmark.circle").padding(8)
                            }.accessibilityLabel("连接帮助")
                        }.frame(minHeight: 56)
                        Divider()
                        Button { editGateway = true } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "network").frame(width: 22).foregroundStyle(accent)
                                Text("车辆网关").foregroundStyle(.white)
                                Spacer()
                                Text(model.endpoint ?? (host.isEmpty ? "自动查找" : host))
                                    .font(.system(.subheadline, design: .monospaced))
                                    .multilineTextAlignment(.trailing)
                                    .foregroundStyle(.secondary)
                                if !model.state.busy {
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                                }
                            }.frame(minHeight: 56).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(model.state.busy)
                        if !model.batteryMode {
                            Divider()
                            Toggle(isOn: $automatic) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text("自动进入诊断模式")
                                    Text(automatic ? "连接后尝试唤醒，结束后请检查车辆电源。" : "不唤醒车辆，请手动进入诊断模式。")
                                        .font(.caption).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .tint(accent).disabled(model.state.busy).padding(.vertical, 12)
                        }
                    }
                    .padding(.horizontal, 18).padding(.vertical, 2)
                    .background(panel, in: RoundedRectangle(cornerRadius: 19))
                    if model.logURL != nil {
                        Button { showLogs = true } label: {
                            Label("查看本次连接日志", systemImage: "list.bullet.rectangle")
                                .font(.subheadline).frame(maxWidth: .infinity)
                        }
                    }
                }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 22)
            }
            .id(model.page)
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 16) {
                    HStack {
                        Text("BMW 325Li").font(.title2.bold())
                        Text("G28").font(.system(.callout, design: .monospaced)).foregroundStyle(.secondary)
                        Spacer()
                        Button { showLogs = true } label: {
                            Label("日志", systemImage: "doc.plaintext").font(.subheadline.weight(.medium))
                        }
                    }
                    Picker("诊断项目", selection: Binding(get: { model.page }, set: model.select)) {
                        Text("灯光采集").tag(BeamPage.scan)
                        Text("左远光复位").tag(BeamPage.light)
                        Text("电池诊断").tag(BeamPage.battery)
                    }
                    .pickerStyle(.segmented)
                    .disabled(model.state.busy)
                }
                .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 6)
                .background(canvas.ignoresSafeArea(edges: .top))
            }
            .background(canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom) { controls }
            .sheet(isPresented: $editGateway) { GatewayEditor(host: $host) }
            .sheet(isPresented: $showLogs) { LogsView() }
            .sheet(isPresented: $help) { ConnectionGuide() }
            .onChange(of: host) { _ in
                if !model.state.busy { model.endpoint = nil; model.state = .ready; model.powerNote = nil }
            }
            .onChange(of: automatic) { _ in
                if !model.batteryMode && !model.state.busy { model.endpoint = nil; model.state = .ready; model.powerNote = nil }
            }
            .onChange(of: model.state) { if $0 != .locked { confirm = false } }
            .confirmationDialog("选择采集方式", isPresented: $chooseScan, titleVisibility: .visible) {
                Button("选择左右灯路并采集") { model.connect(to: host, automatic: automatic, selectChannels: true) }
                Button("纯读取，不选通灯路") { model.connect(to: host, automatic: false) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("完整采集会向 BDC 写入左右诊断通道选择，用于区分两侧电流和强制关断状态。" + (automatic ? "必要时尝试唤醒诊断供电。" : "请先手动进入诊断模式。") + "纯读取不唤醒、不写入，详情无法区分左右。均不复位、清码或刷写程序。")
            }
            .alert("确认只复位左远光？", isPresented: $confirm) {
                Button("取消", role: .cancel) { }
                Button("已排除短路，单次复位", role: .destructive) { model.confirm() }
            } message: {
                Text("请确认车辆已停稳、供电稳定，灯具和线路已排除实际短路。复位机会可能有限，应用会先复核，再发一次请求并回读。")
            }
        }
        .tint(accent)
    }

    private var lightPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("左远光标准复位").font(.title3.weight(.semibold))
                Spacer()
                Text("FL_L  /  07").font(.system(.footnote, design: .monospaced)).foregroundStyle(.secondary)
            }
            Text("仅请求 BDC 执行标准复位，不改写短路计数。").font(.footnote).foregroundStyle(.secondary)
            Headlight(color: statusColor).frame(height: 108)
            HStack(spacing: 10) {
                if isLoading {
                    ProgressView().tint(accent)
                } else {
                    Circle().fill(statusColor).frame(width: 9, height: 9)
                }
                Text(model.state.title).font(.title2.bold())
            }
            Text(model.state.detail).font(.subheadline).foregroundStyle(.secondary)
                .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            if let note = model.powerNote {
                Label(note, systemImage: "power").font(.footnote.weight(.medium))
                    .foregroundStyle(accent).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 24).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.08)))
    }

    private var statusColor: Color {
        switch model.state {
        case .locked, .stillLocked, .lockedReadOnly, .limitResult: return .orange
        case .clear, .verified: return .mint
        case .failed: return .red
        default: return accent
        }
    }

    private var isLoading: Bool {
        if case .working = model.state { return true }
        return model.state == .sending
    }

    private var controls: some View {
        VStack(spacing: 12) {
            Button {
                if isLoading { model.disconnect() }
                else if model.scanMode { chooseScan = true }
                else if !model.batteryMode && model.state == .locked { confirm = true }
                else { model.connect(to: host, automatic: automatic) }
            } label: {
                Text(actionTitle).font(.headline).foregroundStyle(Color.black)
                    .frame(maxWidth: .infinity, minHeight: 55)
                    .background(model.state == .locked ? .orange : accent, in: RoundedRectangle(cornerRadius: 16))
            }
            .disabled(model.state == .sending)
            if model.state == .locked {
                Button("断开连接") { model.disconnect() }.font(.subheadline)
            } else {
                Label("日志自动保存在本机", systemImage: "internaldrive").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(.horizontal, 20).padding(.vertical, 12).background(.ultraThinMaterial)
    }

    private var actionTitle: String {
        if model.scanMode {
            if isLoading { return "停止采集并保留日志" }
            return model.state == .ready ? "一键采集灯光数据" : "重新采集灯光数据"
        }
        if model.batteryMode {
            if isLoading { return "取消连接" }
            return model.state == .ready ? "读取电池数据" : "重新读取电池数据"
        }
        switch model.state {
        case .locked: return "复位左远光"
        case .working: return "取消连接"
        case .sending: return "正在处理…"
        case .ready: return automatic ? "连接、唤醒并读取" : "连接并读取"
        default: return automatic ? "重新连接、检查诊断模式" : "重新连接并读取"
        }
    }
}

private struct Headlight: View {
    let color: Color
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 300, size.height / 125)
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            context.fill(Path(ellipseIn: CGRect(x: -149, y: -64, width: 298, height: 128)),
                         with: .radialGradient(Gradient(colors: [color.opacity(0.13), .clear]),
                                              center: .zero, startRadius: 0, endRadius: 110))
            var lamp = Path()
            lamp.move(to: CGPoint(x: 28, y: -43))
            lamp.addCurve(to: CGPoint(x: 114, y: 0), control1: CGPoint(x: 78, y: -43), control2: CGPoint(x: 114, y: -27))
            lamp.addCurve(to: CGPoint(x: 28, y: 43), control1: CGPoint(x: 114, y: 27), control2: CGPoint(x: 78, y: 43))
            lamp.addCurve(to: CGPoint(x: 28, y: -43), control1: CGPoint(x: -1, y: 43), control2: CGPoint(x: -1, y: -43))
            context.fill(lamp, with: .linearGradient(Gradient(colors: [color.opacity(0.23), color.opacity(0.03)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 105, y: 0)))
            context.stroke(lamp, with: .color(color), lineWidth: 4)
            for line in -2...2 {
                let y = CGFloat(line) * 17
                let x = -126.0 + CGFloat(abs(line)) * 11
                var beam = Path()
                beam.move(to: CGPoint(x: x, y: y))
                beam.addLine(to: CGPoint(x: -10, y: y))
                context.stroke(beam, with: .linearGradient(Gradient(colors: [color.opacity(0), color]),
                                                           startPoint: CGPoint(x: x, y: 0), endPoint: .zero),
                               style: StrokeStyle(lineWidth: 4, lineCap: .round))
            }
        }.accessibilityHidden(true)
    }
}
