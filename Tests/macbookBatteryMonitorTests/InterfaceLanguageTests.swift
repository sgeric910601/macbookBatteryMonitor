import Foundation

struct InterfaceLanguageTests {
    /// 名稱固定：測試失敗時程式會直接停，清理跑不到；下次跑還是同一個設定檔，不會越積越多
    private let domain = "InterfaceLanguageTests"

    /// 開頭先清掉上次可能留下的設定；用到它的測試結束時再用 defer 呼叫 cleanUp()
    private func makeDefaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        return defaults
    }

    private func cleanUp() {
        UserDefaults(suiteName: domain)?.removePersistentDomain(forName: domain)
    }

    func testDefaultIsSystem() {
        defer { cleanUp() }
        XCTAssertEqual(InterfaceLanguage.current(in: makeDefaults(), domain: domain), .system)
    }

    func testSaveAndReadBack() {
        defer { cleanUp() }
        let defaults = makeDefaults()
        for choice in [InterfaceLanguage.english, .traditionalChinese] {
            choice.save(to: defaults)
            XCTAssertEqual(InterfaceLanguage.current(in: defaults, domain: domain), choice)
        }
    }

    func testSystemRemovesOverride() {
        defer { cleanUp() }
        let defaults = makeDefaults()
        InterfaceLanguage.english.save(to: defaults)
        InterfaceLanguage.system.save(to: defaults)
        XCTAssertNil(defaults.persistentDomain(forName: domain)?["AppleLanguages"])
        XCTAssertEqual(InterfaceLanguage.current(in: defaults, domain: domain), .system)
    }

    /// macOS 的「App 語言」設定會寫完整代碼
    func testFullLanguageCodesWrittenBySystem() {
        defer { cleanUp() }
        let defaults = makeDefaults()
        defaults.set(["zh-Hant-TW", "en-TW"], forKey: "AppleLanguages")
        XCTAssertEqual(InterfaceLanguage.current(in: defaults, domain: domain), .traditionalChinese)
        defaults.set(["en-US", "zh-Hant"], forKey: "AppleLanguages")
        XCTAssertEqual(InterfaceLanguage.current(in: defaults, domain: domain), .english)
    }

    func testUnknownLanguageFallsBackToSystem() {
        defer { cleanUp() }
        let defaults = makeDefaults()
        defaults.set(["fr"], forKey: "AppleLanguages")
        XCTAssertEqual(InterfaceLanguage.current(in: defaults, domain: domain), .system)
    }

    /// 語言代碼對應到選項：簡體與粵語也算繁體中文，不支援的語言對不到
    func testMatchingLanguageCodes() {
        XCTAssertEqual(InterfaceLanguage.matching(nil), .system)
        XCTAssertEqual(InterfaceLanguage.matching([]), .system)
        XCTAssertEqual(InterfaceLanguage.matching(["zh-Hans"]), .traditionalChinese)
        XCTAssertEqual(InterfaceLanguage.matching(["yue-Hant"]), .traditionalChinese)
        XCTAssertEqual(InterfaceLanguage.matching(["en-GB"]), .english)
        XCTAssertNil(InterfaceLanguage.matching(["ja"]))
    }

    /// 只有介面語言真的會變時才問要不要重新開啟
    func testNeedsReopen() {
        XCTAssertEqual(InterfaceLanguage.needsReopen(from: nil, to: .system), false)
        XCTAssertEqual(InterfaceLanguage.needsReopen(from: [], to: .system), false)
        XCTAssertTrue(InterfaceLanguage.needsReopen(from: nil, to: .english))
        // 系統設定寫的完整代碼，選同一個語言不用重新開啟
        XCTAssertEqual(InterfaceLanguage.needsReopen(from: ["zh-Hant-TW"], to: .traditionalChinese), false)
        XCTAssertEqual(InterfaceLanguage.needsReopen(from: ["en-GB"], to: .english), false)
        XCTAssertTrue(InterfaceLanguage.needsReopen(from: ["en"], to: .system))
        XCTAssertTrue(InterfaceLanguage.needsReopen(from: ["zh-Hant"], to: .english))
        // 不支援的語言：選哪一個都要問，包括跟隨系統（會清掉那個覆寫）
        for choice in InterfaceLanguage.allCases {
            XCTAssertTrue(InterfaceLanguage.needsReopen(from: ["ja"], to: choice))
        }
    }
}
