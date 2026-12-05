import Foundation

// 面板分頁與歷史範圍的顯示名稱。
// BottomTab、HistoryRange 的原始值是中文，也是程式裡辨認分頁的身分，不能拿去翻譯，所以顯示另用這裡的名稱
extension BottomTab {
    /// 桌上型 Mac 沒有電量，歷史分頁改叫「耗電歷史」
    func localizedTitle(desktop: Bool = false) -> String {
        switch self {
        case .details: return String(localized: "詳細資訊")
        case .history: return desktop ? String(localized: "耗電歷史") : String(localized: "電量歷史")
        case .processes: return String(localized: "耗電排行")
        case .peripherals: return String(localized: "周邊設備")
        case .today: return String(localized: "今日")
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
