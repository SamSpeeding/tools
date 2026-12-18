import AppKit
import SwiftUI
import ApplicationServices

final class StatusWindow: NSWindow {
    private let model = StatusModel()

    init(actions: ActionStore) {
        let size = NSSize(width: 560, height: 420)
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        title = "Sourcetree Plus"
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        // 窗口提供固定布局尺寸，避免 SwiftUI 按极窄宽度测量多行文字并抬高窗口下限。
        let host = NSHostingView(rootView: StatusView(model: model, actions: actions)
            .frame(width: size.width, height: size.height, alignment: .topLeading))
        host.sizingOptions = []
        contentView = host
        center()
    }

    func update(trusted: Bool) {
        if model.trusted != trusted {
            model.trusted = trusted
            model.note = nil
        }
    }
}

@MainActor
final class StatusModel: ObservableObject {
    @Published var trusted = false
    @Published var requesting = false
    @Published var note: String?

    // 没有合法的应用标识时不能调用 tccutil，避免扩大清理范围。
    static func resetArguments(for identifier: String?) -> [String]? {
        guard identifier == "com.tt.tools.SourcetreePlus" else { return nil }
        return ["reset", "Accessibility", "com.tt.tools.SourcetreePlus"]
    }

    func requestPermission() {
        guard !requesting, !AXIsProcessTrusted(),
              let arguments = Self.resetArguments(for: Bundle.main.bundleIdentifier) else { return }
        requesting = true
        let reset = Process()
        reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        reset.arguments = arguments
        reset.terminationHandler = { [weak self] process in
            let success = process.terminationStatus == 0
            DispatchQueue.main.async {
                guard let self else { return }
                self.requesting = false
                guard success else {
                    self.note = Self.manualSteps
                    return
                }
                self.note = "请在系统设置中打开 Sourcetree Plus 的辅助功能开关。"
                let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
                _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
            }
        }
        do {
            try reset.run()
        } catch {
            requesting = false
            note = Self.manualSteps
        }
    }

    private static let manualSteps = "请在辅助功能列表中移除旧条目，再点「+」添加应用程序里的 Sourcetree Plus。"

    func openSourcetree() {
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: "com.torusknot.SourceTreeNotMAS")
                ?? workspace.urlForApplication(withBundleIdentifier: "com.torusknot.SourceTree") else {
            note = "没有找到 Sourcetree，请先打开一个仓库。"
            return
        }
        workspace.open(url)
    }
}

private struct StatusView: View {
    @ObservedObject var model: StatusModel
    @ObservedObject var actions: ActionStore
    @State private var draft: ActionRule?
    @State private var deleting: ActionRule?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Sourcetree Plus").font(.system(size: 17, weight: .semibold))
                    Text("版本 " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.trusted {
                    Label("已授权", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary, .green).font(.callout)
                } else {
                    Label("待授权", systemImage: "lock.fill").foregroundStyle(.orange).font(.callout)
                }
            }.padding(.bottom, 18)
            if !model.trusted {
                permissionBanner.padding(.bottom, 14)
            }
            HStack {
                Text("工具栏按钮").font(.headline)
                Text("\(actions.rules.count)").foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button { draft = ActionRule() } label: {
                    Label("添加按钮", systemImage: "plus")
                }.buttonStyle(.borderedProminent)
            }.padding(.bottom, 10)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(actions.rules) { rule in
                        if actions.rules.first?.id != rule.id { Divider().padding(.leading, 56) }
                        row(rule)
                    }
                }.frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
            .overlay {
                if actions.rules.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "plus.square.dashed").font(.system(size: 28, weight: .light))
                            .foregroundStyle(.secondary)
                        Text("还没有工具栏按钮").font(.headline)
                        Text("点击右上角「添加按钮」，把常用命令放到 Sourcetree 工具栏。")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: 12) {
                Text("所有仓库共享按钮，命令在当前仓库根目录运行。")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if model.trusted {
                    Button("打开 Sourcetree") { model.openSourcetree() }
                }
            }.padding(.top, 14)
        }
        .padding(.horizontal, 22).padding(.bottom, 20).padding(.top, 5)
        .sheet(item: $draft) { rule in
            ActionEditor(actions: actions, rule: rule)
        }
        .alert("删除「\(deleting?.title ?? "")」？", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), presenting: deleting) { rule in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { actions.remove(rule) }
        } message: { _ in Text("将移除该按钮和它的图标副本。") }
        .alert("配置错误", isPresented: Binding(
            get: { actions.errorMessage != nil && draft == nil }, set: { if !$0 { actions.errorMessage = nil } }
        )) { Button("好") {} } message: { Text(actions.errorMessage ?? "") }
    }

    private var permissionBanner: some View {
        HStack(spacing: 10) {
            Text(model.note ?? "允许辅助功能后，Plus 才能在 Sourcetree 的仓库窗口显示按钮。")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("打开系统设置") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                    NSWorkspace.shared.open(url)
                }
            }
            Button(model.requesting ? "正在申请…" : "重新申请权限") { model.requestPermission() }
                .disabled(model.requesting)
                .help("清除 Plus 的旧辅助功能授权并重新请求。")
        }
        .padding(12)
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
    }

    private func row(_ rule: ActionRule) -> some View {
        HStack(spacing: 12) {
            Button { draft = rule } label: {
                HStack(spacing: 12) {
                    ActionGlyph(rule: rule, size: 18)
                        .frame(width: 32, height: 32)
                        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(rule.title).fontWeight(.medium).lineLimit(1)
                        Text(rule.command).font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("编辑按钮")
            Label(rule.opensTerminal ? "新终端" : "后台", systemImage: rule.opensTerminal ? "terminal" : "gearshape")
                .font(.callout).foregroundStyle(.secondary).fixedSize()
            Menu {
                Button("编辑…") { draft = rule }
                Divider()
                Button("上移") { actions.move(rule, by: -1) }.disabled(actions.rules.first?.id == rule.id)
                Button("下移") { actions.move(rule, by: 1) }.disabled(actions.rules.last?.id == rule.id)
                Divider()
                Button("删除…", role: .destructive) { deleting = rule }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 16)) }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("更多操作")
        }
        .padding(.vertical, 12).padding(.horizontal, 14)
    }
}
