import SwiftUI
import UniformTypeIdentifiers

struct ActionGlyph: View {
    let rule: ActionRule
    let size: CGFloat

    var body: some View {
        Group {
            if let data = rule.iconPNG, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: rule.symbol).resizable().scaledToFit().foregroundStyle(.blue)
            }
        }.frame(width: size, height: size)
    }
}

struct ActionEditor: View {
    @ObservedObject var actions: ActionStore
    @State var rule: ActionRule
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(actions.rules.contains { $0.id == rule.id } ? "编辑按钮" : "添加按钮")
                .font(.system(size: 17, weight: .semibold))
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("按钮文字").fontWeight(.medium)
                    TextField("输入工具栏显示的名称", text: $rule.title)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                }
                VStack(spacing: 5) {
                    ActionGlyph(rule: rule, size: 16)
                    Text(rule.title.isEmpty ? "预览" : rule.title).foregroundStyle(.secondary)
                        .font(.system(size: 11)).lineLimit(1)
                }
                .frame(width: 92, height: 51)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("图标").fontWeight(.medium)
                    Spacer()
                    Button("从文件导入…", action: chooseIcon)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 9), spacing: 5) {
                    ForEach(ActionRule.symbols, id: \.self) { symbol in
                        let selected = rule.symbol == symbol && rule.iconPNG == nil
                        Button {
                            rule.symbol = symbol
                            rule.iconPNG = nil
                        } label: {
                            Image(systemName: symbol).font(.system(size: 15))
                                .foregroundStyle(selected ? Color.accentColor : Color.primary)
                                .frame(maxWidth: .infinity, minHeight: 31)
                                .background(selected ? Color.accentColor.opacity(0.13) : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 6))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(symbol)
                    }
                }
                .padding(6).background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
                Text("导入的图标会随按钮保存在本机，原文件可以删除。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("命令").fontWeight(.medium)
                    Spacer()
                    Text("zsh · 当前仓库根目录").foregroundStyle(.secondary).font(.caption)
                }
                CommandText(text: $rule.command)
                    .frame(height: 70).padding(8)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("在新终端窗口中执行").fontWeight(.medium)
                    Text(rule.opensTerminal ? "可输入内容，结束后保留终端窗口。" : "后台执行，不打开终端，不接收输入。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("在新终端窗口中执行", isOn: $rule.opensTerminal).labelsHidden().toggleStyle(.switch)
            }
            Divider()
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    rule.title = rule.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    if actions.save(rule) {
                        dismiss()
                    } else {
                        problem = actions.errorMessage
                        actions.errorMessage = nil
                    }
                }
                .keyboardShortcut(.defaultAction).disabled(!rule.isValid)
            }.controlSize(.large)
        }
        .padding(22).frame(width: 460)
        .alert("未能完成操作", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("好") {}
        } message: { Text(problem ?? "") }
    }

    private func chooseIcon() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .icns, .heic, .gif]
        panel.prompt = "导入"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            rule.iconPNG = try ActionRule.importIcon(from: url)
        } catch {
            problem = "无法读取这张图片，请选择有效的图标文件。"
        }
    }
}

// 命令使用纯文本，禁止 macOS 自动替换引号和连续的短横线。
private struct CommandText: NSViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.allowsUndo = true
        editor.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.setAccessibilityLabel("命令")
        editor.delegate = context.coordinator
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView, editor.string != text else { return }
        editor.string = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var text: String
        init(text: Binding<String>) { _text = text }

        func textDidChange(_ notification: Notification) {
            if let editor = notification.object as? NSTextView { text = editor.string }
        }
    }
}
