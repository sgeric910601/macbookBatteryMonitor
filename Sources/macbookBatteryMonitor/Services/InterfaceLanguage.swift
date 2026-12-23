import Foundation

/// App 內的介面語言選擇：預設跟隨系統；也可固定為繁體中文或英文。
/// 做法是寫入這個 App 自己的 `AppleLanguages`（等同「系統設定 → 語言與地區 → 應用程式」），
/// 下次啟動才生效，所以改完要重新開啟。
enum InterfaceLanguage: String, CaseIterable, Identifiable {
    case system
    case traditionalChinese
    case english

    var id: String { rawValue }

    /// 寫進 `AppleLanguages` 的值；跟隨系統時是 nil（移除這個設定）
    var appleLanguages: [String]? {
        switch self {
        case .system: return nil
        case .traditionalChinese: return ["zh-Hant"]
        case .english: return ["en"]
        }
    }

    /// 語言名稱用各自的語言顯示，不翻譯（找不到的人才認得出來）；只有「跟隨系統」要翻
    var title: String {
        switch self {
        case .system: return String(localized: "跟隨系統")
        case .traditionalChinese: return "繁體中文" // l10n-ignore: 語言名稱用各自的語言顯示
        case .english: return "English"
        }
    }

    /// 從 App 自己的設定讀出目前的選擇；沒設或不認得就是跟隨系統
    static func current(in defaults: UserDefaults = .standard,
                        domain: String = Bundle.main.bundleIdentifier ?? "") -> InterfaceLanguage {
        matching(storedLanguages(in: defaults, domain: domain)) ?? .system
    }

    /// App 自己的設定網域裡存的 `AppleLanguages`，沒設是 nil。
    /// 只看 App 自己的設定網域：`array(forKey:)` 會連系統的語言清單一起讀到，跟隨系統時會誤判成固定語言
    static func storedLanguages(in defaults: UserDefaults = .standard,
                                domain: String = Bundle.main.bundleIdentifier ?? "") -> [String]? {
        defaults.persistentDomain(forName: domain)?["AppleLanguages"] as? [String]
    }

    /// 存的語言清單對應到哪個選項：沒設或空清單是跟隨系統；App 不支援的語言（例如日文）對不到任何選項，回傳 nil
    static func matching(_ stored: [String]?) -> InterfaceLanguage? {
        guard let first = stored?.first else { return .system }
        // 系統設定的「App 語言」會寫完整代碼（zh-Hant-TW、en-US），所以只比對語言前綴；粵語（yue-Hant）也顯示繁體中文
        if first.hasPrefix("zh") || first.hasPrefix("yue") { return .traditionalChinese }
        if first.hasPrefix("en") { return .english }
        return nil
    }

    /// 從原本存的設定改成 choice，介面語言會不會變（會變才要問是否重新開啟）。
    /// 原本存的是不支援的語言時，選哪一個都算有變：選「跟隨系統」會清掉那個覆寫
    static func needsReopen(from stored: [String]?, to choice: InterfaceLanguage) -> Bool {
        matching(stored) != choice
    }

    func save(to defaults: UserDefaults = .standard) {
        if let languages = appleLanguages {
            defaults.set(languages, forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: "AppleLanguages")
        }
    }
}
