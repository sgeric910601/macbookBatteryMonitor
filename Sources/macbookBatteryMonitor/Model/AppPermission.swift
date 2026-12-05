import Foundation

/// 設定 →「權限」列出的系統權限：哪些功能用到、系統設定在哪裡（狀態由 PermissionsView 讀取）
enum AppPermission: CaseIterable, Identifiable {
    case accessibility
    case screenRecording
    case notifications
    case bluetooth
    case automation

    var id: Self { self }

    var title: String {
        switch self {
        case .accessibility: return String(localized: "輔助使用")
        case .screenRecording: return String(localized: "螢幕錄製")
        case .notifications: return String(localized: "通知")
        case .bluetooth: return String(localized: "藍牙")
        case .automation: return String(localized: "自動化（System Events）")
        }
    }

    var symbol: String {
        switch self {
        case .accessibility: return "accessibility"
        case .screenRecording: return "rectangle.dashed.badge.record"
        case .notifications: return "bell"
        case .bluetooth: return "dot.radiowaves.left.and.right"
        case .automation: return "gearshape.2"
        }
    }

    /// 用到這個權限的功能；空的代表目前沒有加入需要它的功能
    func users(isInstalled: (ExtensionFeature) -> Bool) -> [String] {
        switch self {
        case .accessibility: return ExtensionFeature.allCases.filter { $0.needsAccessibility && isInstalled($0) }.map(\.title)
        case .screenRecording: return isInstalled(.windowSwitcher) ? [String(localized: "視窗切換的縮圖（選用）")] : []
        case .notifications: return [String(localized: "電量提醒"), String(localized: "監控警示"), String(localized: "新版本通知")]
        case .bluetooth: return [String(localized: "周邊設備電量")]
        case .automation: return isInstalled(.startupItems) ? [String(localized: "登入項目的「登入時打開」")] : []
        }
    }

    var settingsURL: URL {
        let pane: String
        switch self {
        case .accessibility: pane = "com.apple.preference.security?Privacy_Accessibility"
        case .screenRecording: pane = "com.apple.preference.security?Privacy_ScreenCapture"
        case .notifications: pane = "com.apple.Notifications-Settings.extension"
        case .bluetooth: pane = "com.apple.preference.security?Privacy_Bluetooth"
        case .automation: pane = "com.apple.preference.security?Privacy_Automation"
        }
        return URL(string: "x-apple.systempreferences:" + pane)!
    }
}
