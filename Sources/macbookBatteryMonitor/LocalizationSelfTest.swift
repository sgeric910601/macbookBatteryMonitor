import SwiftUI

/// `macbookBatteryMonitor --selftest-l10n`：印出 App 依系統語言選到的介面語言與幾個代表字串，
/// 每行一個「l10n-名稱=值」，由 Scripts/test-localization.sh 用各種 -AppleLanguages 執行並比對。
/// 另外故意查兩個不存在的鍵（一般字串與 SwiftUI 的 Text 各一），
/// 加上 -NSShowNonLocalizedStrings YES 時用來確認「查不到翻譯」的記錄真的收得到
@MainActor
enum LocalizationSelfTest {
    static func run() {
        let info = Bundle.main.localizedInfoDictionary ?? [:]
        let lines: [(String, String)] = [
            ("language", Bundle.main.preferredLocalizations.first ?? ""),
            ("name", info["CFBundleDisplayName"] as? String ?? ""),
            ("bluetooth", info["NSBluetoothAlwaysUsageDescription"] as? String ?? ""),
            ("sample", String(localized: "計算中…")),
            ("format", String(localized: "更新於 \("12:00")")),
            ("plural", String(localized: "\(2) 次")),
            // 英文介面在日文等系統上也要用英文的單複數規則
            ("plural1", String(localized: "\(1) 次")),
            ("percent", String(localized: "已低於 10%")),
            // 沒有插值的字串不是格式字串：中間的「% 」不能被當成格式符號
            ("percentMiddle", String(localized: "過去 5 分鐘 CPU 使用率都在 90% 以上。打開 CPU 面板可以看是哪個 App。")),
            ("semantic", Separator.dot),
            ("duration", Format.duration(125)),
        ]
        for (name, value) in lines {
            print("l10n-\(name)=\(value)")
        }
        _ = String(localized: "l10n-canary-foundation")
        _ = ImageRenderer(content: Text(LocalizedStringKey("l10n-canary-swiftui")).padding()).nsImage
    }
}
