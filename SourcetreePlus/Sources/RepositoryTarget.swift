import AppKit

struct RepositoryTarget: Equatable {
    let directory: URL
    let frame: CGRect

    // Sourcetree 的仓库窗口暴露 file URL 和 repo:/… 标识。窗口标题可能重名。
    static func repository(document: URL?, identifier: String?) -> URL? {
        let url: URL
        if let document {
            guard document.isFileURL, ["", "localhost"].contains(document.host ?? "") else { return nil }
            url = document
        } else if let identifier, identifier.hasPrefix("repo:/") {
            url = URL(fileURLWithPath: String(identifier.dropFirst("repo:".count)), isDirectory: true)
        } else {
            return nil
        }
        let directory = url.standardizedFileURL
        let files = FileManager.default
        guard files.fileExists(atPath: directory.appendingPathComponent(".git").path) else { return nil }
        return directory
    }

    // AX 以主屏左上角为原点，AppKit 以主屏左下角为原点。副屏可以有负坐标。
    static func availableFrame(window: CGRect, title: CGRect?, titleText: String?, firstButton: CGRect,
                            primaryTop: CGFloat) -> CGRect? {
        // macOS 的标题容器可以填满整段空白。只为靠左显示的文字和边距预留宽度。
        let titleEnd: CGFloat
        if let title, let titleText, !titleText.isEmpty {
            let width = (titleText as NSString).size(withAttributes: [.font: NSFont.boldSystemFont(ofSize: 16)]).width
            titleEnd = min(title.maxX, title.minX + ceil(width) + 16)
        } else {
            titleEnd = window.minX + 240
        }
        let left = ceil(max(window.minX + 90, titleEnd) + 12)
        let right = firstButton.minX - 16
        guard right - left >= 40, firstButton.minX < window.maxX, firstButton.width > 0,
              firstButton.height > 0, firstButton.minY >= window.minY,
              firstButton.minY <= window.minY + 65 else { return nil }
        return CGRect(x: left, y: primaryTop - firstButton.maxY,
                      width: right - left, height: firstButton.height)
    }
}
