import Foundation

// 面板分頁與歷史範圍的顯示名稱（會翻譯）。
// HistoryRange 的原始值是中文，也是程式裡辨認範圍的身分，不能拿去翻譯；
// BottomTab.title(desktop:) 在還沒翻譯的 PanelState.swift 裡，畫面先用這裡的名稱，之後再合併成一個
extension BottomTab {
    /// 桌上型 Mac 沒有電量，歷史分頁改叫「耗電歷史」
    func localizedTitle(desktop: Bool = false) -> String {
        switch self {
        case .details: return String(localized: "詳細資訊")
        case .history: return desktop ? String(localized: "耗電歷史") : String(localized: "電量歷史")
        case .processes: return String(localized: "耗電排行")
        case .peripherals: return String(localized: "周邊設備")
        case .today: return desktop ? String(localized: "用電回顧") : String(localized: "電量回顧")
        }
    }
}

extension HistoryRange {
    var localizedTitle: String {
        switch self {
        case .hour: return String(localized: "1 小時")
        case .day: return String(localized: "24 小時")
        case .week: return String(localized: "7 天")
        }
    }
}

extension RecapRange {
    /// RecapRange.title 在還沒翻譯的 PanelState.swift 裡，畫面先用這裡的名稱
    var localizedTitle: String {
        switch self {
        case .today: return String(localized: "今天")
        case .yesterday: return String(localized: "昨天")
        case .week: return String(localized: "近 7 天")
        }
    }
}
