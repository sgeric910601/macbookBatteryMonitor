import Foundation

/// 介面英文翻譯表（Resources/Localization/en.lproj）：Apple 的解析器讀得進去、抽樣的鍵翻得出來、英文單複數正確。
/// 原始碼與翻譯表的完整比對在 Scripts/check-localization.py，App 實際怎麼選語言在 Scripts/test-localization.sh
struct LocalizationTests {
    private let directory = FileManager.default.currentDirectoryPath + "/Resources/Localization/en.lproj"

    /// 把 en.lproj 當成沒有語言之分的 bundle 讀，結果不受執行測試這台 Mac 的系統語言影響
    private var english: Bundle {
        guard let bundle = Bundle(path: directory) else { preconditionFailure("找不到 \(directory)") }
        return bundle
    }

    /// 兩個檔都要讀得進來：系統讀不進翻譯表時會整份當作不存在，英文介面就全部變回中文
    func testTablesParse() {
        let strings = NSDictionary(contentsOfFile: directory + "/Localizable.strings") as? [String: String]
        XCTAssertTrue((strings?.count ?? 0) > 50)
        let plurals = NSDictionary(contentsOfFile: directory + "/Localizable.stringsdict") as? [String: Any]
        XCTAssertTrue((plurals?.count ?? 0) > 0)
    }

    func testLookup() {
        XCTAssertEqual(english.localizedString(forKey: "計算中…", value: nil, table: nil), "Calculating…")
        let format = english.localizedString(forKey: "更新於 %@", value: nil, table: nil)
        XCTAssertEqual(String(format: format, "12:00"), "Updated at 12:00")
        // 沒有翻譯的鍵回傳原文，不會變成空白
        XCTAssertEqual(english.localizedString(forKey: "沒有這個鍵", value: nil, table: nil), "沒有這個鍵")
    }

    /// 單複數規則依格式化時的語系：指定英文，結果才不受執行測試這台 Mac 的語言影響
    func testPlural() {
        let format = english.localizedString(forKey: "%lld 次", value: nil, table: nil)
        let locale = Locale(identifier: "en")
        XCTAssertEqual(String(format: format, locale: locale, 1), "1 time")
        XCTAssertEqual(String(format: format, locale: locale, 3), "3 times")
    }
}
