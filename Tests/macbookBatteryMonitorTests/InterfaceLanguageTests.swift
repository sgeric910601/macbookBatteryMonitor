import Foundation

struct InterfaceLanguageTests {
    private let domain = "InterfaceLanguageTests-\(UUID().uuidString)"

    private func makeDefaults() -> UserDefaults {
        let defaults = UserDefaults(suiteName: domain)!
        defaults.removePersistentDomain(forName: domain)
        return defaults
    }

    func testDefaultIsSystem() {
        XCTAssertEqual(InterfaceLanguage.current(in: makeDefaults(), domain: domain), .system)
    }

    func testSaveAndReadBack() {
        let defaults = makeDefaults()
        for choice in [InterfaceLanguage.english, .traditionalChinese] {
            choice.save(to: defaults)
            XCTAssertEqual(InterfaceLanguage.current(in: defaults, domain: domain), choice)
        }
    }

    func testSystemRemovesOverride() {
        let defaults = makeDefaults()
        InterfaceLanguage.english.save(to: defaults)
        InterfaceLanguage.system.save(to: defaults)
        XCTAssertNil(defaults.persistentDomain(forName: domain)?["AppleLanguages"])
        XCTAssertEqual(InterfaceLanguage.current(in: defaults, domain: domain), .system)
    }

    /// macOS 的「App 語言」設定會寫完整代碼
    func testFullLanguageCodesWrittenBySystem() {
        let defaults = makeDefaults()
        defaults.set(["zh-Hant-TW", "en-TW"], forKey: "AppleLanguages")
        XCTAssertEqual(InterfaceLanguage.current(in: defaults, domain: domain), .traditionalChinese)
        defaults.set(["en-US", "zh-Hant"], forKey: "AppleLanguages")
        XCTAssertEqual(InterfaceLanguage.current(in: defaults, domain: domain), .english)
    }

    func testUnknownLanguageFallsBackToSystem() {
        let defaults = makeDefaults()
        defaults.set(["fr"], forKey: "AppleLanguages")
        XCTAssertEqual(InterfaceLanguage.current(in: defaults, domain: domain), .system)
    }
}
