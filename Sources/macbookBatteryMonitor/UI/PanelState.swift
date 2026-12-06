import Observation
import SwiftUI

enum PowerFlowLevel { case overview, components, chip }

enum PanelPage {
    case main
    /// 智慧充電（點主面板資訊卡最上方那一列）；設定視窗的「充電」也有一份
    case chargingPlan
}

/// 原始值是固定的英文代號，畫面上的名稱在 title（之後翻譯介面不影響身分）
enum BottomTab: String, CaseIterable {
    case details, history, processes, peripherals, today

    /// 桌上型 Mac 沒有電量，歷史分頁改叫「耗電歷史」
    func title(desktop: Bool) -> String {
        switch self {
        case .details: return "詳細資訊"
        case .history: return desktop ? "耗電歷史" : "電量歷史"
        case .processes: return "耗電排行"
        case .peripherals: return "周邊設備"
        case .today: return "回顧"
        }
    }

    /// 桌上型 Mac 沒有電量，沒有「回顧」
    static func tabs(desktop: Bool) -> [BottomTab] {
        desktop ? allCases.filter { $0 != .today } : allCases
    }
}

enum HistoryRange: String, CaseIterable, Identifiable {
    case hour = "1 小時"
    case day = "24 小時"
    case week = "7 天"

    var id: String { rawValue }

    var seconds: TimeInterval {
        switch self {
        case .hour: return 3600
        case .day: return 24 * 3600
        case .week: return 7 * 24 * 3600
        }
    }
}

/// 「回顧」分頁看哪一段
enum RecapRange: String, CaseIterable, Identifiable {
    case today, yesterday, week

    var id: String { rawValue }

    /// 「近 7 天」是 6 個整天加上今天到目前，不是最近 168 小時
    var title: String {
        switch self {
        case .today: return "今天"
        case .yesterday: return "昨天"
        case .week: return "近 7 天"
        }
    }
}

/// 面板的介面狀態。
/// 只裝 Command Line Tools 時沒有 SwiftUI 的 macro 外掛，不能用 @State，所以集中放在這裡。
@MainActor
@Observable
final class PanelState {
    /// 面板關閉時設為 false，畫面會換成空白，不再監聽任何資料
    var isVisible = false
    var powerFlowLevel: PowerFlowLevel = .overview
    var page: PanelPage = .main
    var tab: BottomTab = .details
    var historyRange: HistoryRange = .day
    var recapRange: RecapRange = .today
    /// 智慧充電頁等可捲動頁面量到的內容高度，下次打開直接用，面板不必先撐到最高再縮回來
    var pageHeights: [PanelPage: CGFloat] = [:]
    /// macOS 關閉了這個 App 的通知（設定視窗打開時檢查）
    var notificationsBlocked = false
    /// 打開設定視窗（由 AppDelegate 提供）；nil 時維持上次的分類
    var openSettings: (SettingsV2Page?) -> Void = { _ in }
    var openUpdateSettings: () -> Void = {}
    /// 有沒有「輔助使用」權限（分開設定捲動方向要用）
    var scrollTrusted = false
    /// 捲動方向的事件攔截正在運作
    var scrollRunning = false
    /// 視窗切換的事件攔截正在運作
    var inputTapRunning = false
    /// Shift 半形的按鍵攔截在運作
    var shiftRunning = false
    /// ⌘Q／⌘W 防誤觸的按鍵攔截在運作
    var quitGuardRunning = false
    /// 滑鼠側鍵的攔截在運作
    var mouseButtonsRunning = false
    /// 關閉最後視窗時結束 App 在運作
    var lastWindowQuitRunning = false
    /// 點 Dock 圖示縮到 Dock 在運作
    var dockClickRunning = false
    /// 綠色按鈕放大在運作
    var greenButtonRunning = false
    /// 視窗吸附在運作
    var windowSnapRunning = false
    /// Finder 加強在運作
    var finderKeysRunning = false
    /// 無法確認「輔助使用」權限，會擋住輸入的按鍵與滑鼠功能已暫停（EventTapAccess 停用中）
    var inputPaused = false
    /// 智慧充電頁的輸入：指定完成時間、每週排程的星期與時間
    var chargingCustomDeadline = Date().addingTimeInterval(4 * 3600)
    var chargingWeekdays: Set<Int> = [2, 3, 4, 5, 6]
    var chargingWeeklyTime = Calendar.current.date(from: DateComponents(hour: 8, minute: 0)) ?? Date()
    /// 設定 → 更新：按了「安裝 Beta…」，等使用者再確認一次
    var confirmingBetaInstall = false
    var loginStatus: LoginItem.Status = .disabled
    var loginError: String?

    func binding<T>(_ keyPath: ReferenceWritableKeyPath<PanelState, T>) -> Binding<T> {
        Binding(get: { self[keyPath: keyPath] }, set: { self[keyPath: keyPath] = $0 })
    }
}
