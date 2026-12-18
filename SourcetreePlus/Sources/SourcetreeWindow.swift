import AppKit
import ApplicationServices

private extension AXUIElement {
    func value<T>(_ name: String) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &result) == .success else {
            return nil
        }
        return result as? T
    }

    var boundsOnScreen: CGRect? {
        guard let position: AXValue = value(kAXPositionAttribute),
              let dimensions: AXValue = value(kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin),
              AXValueGetValue(dimensions, .cgSize, &size) else { return nil }
        return CGRect(origin: origin, size: size)
    }

    var documentURL: URL? {
        for key in [kAXDocumentAttribute, kAXURLAttribute] {
            let raw: Any? = value(key)
            if let url = raw as? URL { return url }
            if let string = raw as? String {
                return string.hasPrefix("/") ? URL(fileURLWithPath: string) : URL(string: string)
            }
        }
        return nil
    }
}

final class SourcetreeWindow {
    private var observer: AXObserver?
    private var watchedPID: pid_t?
    var onChange: (() -> Void)?

    func currentTarget() -> RepositoryTarget? {
        guard let front = NSWorkspace.shared.frontmostApplication,
              let bundleID = front.bundleIdentifier?.lowercased(),
              ["com.torusknot.sourcetreenotmas", "com.torusknot.sourcetree"].contains(bundleID) else { return nil }
        return target(in: front)
    }

    func target(in front: NSRunningApplication) -> RepositoryTarget? {
        guard AXIsProcessTrusted(), let primary = NSScreen.screens.first else { return nil }

        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.3)
        observe(app, pid: front.processIdentifier)
        guard let window: AXUIElement = app.value(kAXFocusedWindowAttribute),
              window.value(kAXRoleAttribute) == kAXWindowRole,
              window.value(kAXMinimizedAttribute) != true,
              let bounds = window.boundsOnScreen else { return nil }
        guard let directory = RepositoryTarget.repository(document: window.documentURL,
                                                           identifier: window.value(kAXIdentifierAttribute)) else { return nil }
        guard let children: [AXUIElement] = window.value(kAXChildrenAttribute),
              let toolbar = children.first(where: { $0.value(kAXRoleAttribute) == kAXToolbarRole }),
              let items: [AXUIElement] = toolbar.value(kAXChildrenAttribute),
              let button = items.lazy.filter({ $0.value(kAXRoleAttribute) == kAXButtonRole })
                .compactMap({ $0.boundsOnScreen }).first(where: {
                  $0.width > 0 && $0.height > 0 && bounds.intersects($0)
              }) else { return nil }
        let title = children.first { $0.value(kAXRoleAttribute) == kAXStaticTextRole }
        guard let frame = RepositoryTarget.availableFrame(window: bounds, title: title?.boundsOnScreen,
                                                        titleText: window.value(kAXTitleAttribute),
                                                        firstButton: button, primaryTop: primary.frame.maxY) else {
            return nil
        }
        return RepositoryTarget(directory: directory, frame: frame)
    }

    private func observe(_ app: AXUIElement, pid: pid_t) {
        guard watchedPID != pid else { return }
        stop()
        var created: AXObserver?
        let result = AXObserverCreate(pid, { _, _, _, context in
            guard let context else { return }
            let window = Unmanaged<SourcetreeWindow>.fromOpaque(context).takeUnretainedValue()
            window.onChange?()
        }, &created)
        guard result == .success, let created else { return }
        observer = created
        watchedPID = pid
        let context = Unmanaged.passUnretained(self).toOpaque()
        for event in [kAXFocusedWindowChangedNotification, kAXWindowMovedNotification,
                      kAXWindowResizedNotification, kAXWindowMiniaturizedNotification,
                      kAXWindowDeminiaturizedNotification, kAXTitleChangedNotification,
                      kAXSheetCreatedNotification] {
            AXObserverAddNotification(created, app, event as CFString, context)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
    }

    func stop() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        watchedPID = nil
    }
}
