import Foundation

/// 打包時寫進 Info.plist 的 MBMEdition。
/// v1.7.1 起只有一個 App（Apple 晶片與 Intel 通用），系統監控改成可在設定開關，第一次啟動時詢問。
/// v1.7.7 以前每個 Release 另附舊檔名的 battery／status zip，讓 v1.5.0～v1.6.2 的一鍵更新找得到檔案（舊版會檢查 MBMEdition），
/// 用這兩個 zip 升級的人依原本的版本別決定系統監控預設開或關；v2.0.0 起不再附
enum AppEdition: String {
    case battery
    case status
    case universal

    /// 直接執行未打包的執行檔（開發時）視為通用版
    static let current: AppEdition = {
        (Bundle.main.object(forInfoDictionaryKey: "MBMEdition") as? String).flatMap(AppEdition.init(rawValue:)) ?? .universal
    }()

    /// App 名稱，跟著介面語言（與 Scripts/install-localizations.sh 寫進 InfoPlist.strings 的名稱相同）
    static let appName = String(localized: "電池與系統監控")
}
