import AppKit
import ImageIO

struct ActionRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var command = ""
    var opensTerminal = true
    var symbol = "terminal"
    var iconPNG: Data?

    static let symbols = ["terminal", "arrow.triangle.2.circlepath", "arrow.down.circle", "arrow.up.circle",
                          "hammer", "play", "checkmark.circle", "ladybug", "shippingbox", "folder", "doc.on.doc",
                          "photo.on.rectangle", "chevron.left.forwardslash.chevron.right",
                          "curlybraces", "link", "bolt", "wand.and.stars", "gearshape"]

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var icon: NSImage? {
        if let iconPNG, let image = NSImage(data: iconPNG) { return image }
        return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    }

    // 只保存解码后的缩略图，不保留文件路径或对外部文件的引用。
    static func importIcon(from url: URL) throws -> Data {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 128]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return data
    }
}

@MainActor
final class ActionStore: ObservableObject {
    @Published private(set) var rules: [ActionRule] = []
    @Published var errorMessage: String?
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory.appendingPathComponent("SourcetreePlus/actions.json")) {
        self.url = url
        do {
            rules = try JSONDecoder().decode([ActionRule].self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            rules = []
        } catch {
            errorMessage = "无法读取按钮配置，原文件已保留。\(error.localizedDescription)"
        }
    }

    @discardableResult
    func save(_ rule: ActionRule) -> Bool {
        guard rule.isValid else { return false }
        var updated = rules
        if let index = updated.firstIndex(where: { $0.id == rule.id }) {
            updated[index] = rule
        } else {
            updated.append(rule)
        }
        return persist(updated)
    }

    func remove(_ rule: ActionRule) {
        persist(rules.filter { $0.id != rule.id })
    }

    func move(_ rule: ActionRule, by offset: Int) {
        guard let i = rules.firstIndex(where: { $0.id == rule.id }), rules.indices.contains(i + offset) else { return }
        var updated = rules
        updated.swapAt(i, i + offset)
        persist(updated)
    }

    @discardableResult
    private func persist(_ updated: [ActionRule]) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(updated).write(to: url, options: .atomic)
            rules = updated
            return true
        } catch {
            errorMessage = "按钮未保存。\(error.localizedDescription)"
            return false
        }
    }
}
