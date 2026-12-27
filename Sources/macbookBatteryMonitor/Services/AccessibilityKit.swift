import AppKit
import ApplicationServices

/// 讀「輔助使用」屬性的小工具
enum AX {
    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func array(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    /// 直接問 App：它是不是最前面、焦點在哪個視窗、那是不是一般視窗（不是對話框或面板）。
    /// 沒回應時每一問最多等 0.2 秒，問不到為 nil
    static func focusState(of pid: pid_t) -> (frontmost: Bool?, window: UInt32?, isStandard: Bool?) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        var frontmost: AnyObject?, focused: AnyObject?
        guard AXUIElementCopyAttributeValue(app, kAXFrontmostAttribute as CFString, &frontmost) == .success,
              AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return (frontmost as? Bool, nil, nil) }
        let window = focused as! AXUIElement
        // 視窗元素不會沿用 App 元素的等待上限
        AXUIElementSetMessagingTimeout(window, 0.2)
        return (frontmost as? Bool, windowID(of: window), string(window, kAXSubroleAttribute).map { $0 == kAXStandardWindowSubrole })
    }
}

/// 不會搶走焦點的浮動面板，蓋在 Dock 與其他視窗上方
final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }
}
