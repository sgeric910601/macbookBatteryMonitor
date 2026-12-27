import Foundation

struct ExtensionFeatureTests {
    /// 每個功能都屬於固定順序清單裡的大項，每個大項至少一個功能；存檔用的代號不能改
    func testGroups() {
        for group in FeatureGroup.allCases {
            XCTAssertTrue(!ExtensionFeature.members(of: group).isEmpty)
        }
        XCTAssertEqual(Set(ExtensionFeature.members(of: .network)), [.portManager, .xdrBrightness, .speedTest])
        // 代號存在設定與備份裡，不能改
        XCTAssertEqual(FeatureGroup.allCases.map(\.rawValue), ["keyboard", "mouse", "windows", "quickMenu", "network", "system"])
    }

    /// 打開的大項：從舊版更新（沒存過）用已加入功能的組；已加入功能的組一定打開；不認得的組名丟掉
    func testEnabledGroups() {
        XCTAssertEqual(ExtensionFeature.enabledGroups(stored: nil, installed: []), [])
        XCTAssertEqual(ExtensionFeature.enabledGroups(stored: nil, installed: [.scrollDirection, .speedTest]), [.mouse, .network])
        XCTAssertEqual(ExtensionFeature.enabledGroups(stored: ["keyboard"], installed: []), [.keyboard])
        XCTAssertEqual(ExtensionFeature.enabledGroups(stored: ["keyboard", "unknown", "鍵盤"], installed: [.startupItems]), [.keyboard, .system])
    }

    /// 會擋輸入的攔截一定要有輔助使用權限：清單裡的功能都標成需要；沒列進去的功能停用中不會定時試建
    func testBlockingTapFeaturesNeedAccessibility() {
        XCTAssertTrue(ExtensionFeature.blockingTap.allSatisfy(\.needsAccessibility))
        XCTAssertTrue(!ExtensionFeature.blockingTap.contains(.quickMenu) && !ExtensionFeature.blockingTap.contains(.clipboardHistory))
    }

    /// 原始值存在設定裡（加入狀態的鍵），改名會讓所有人的選擇失效；基本功能不在清單裡
    func testRawValuesAreStable() {
        XCTAssertEqual(ExtensionFeature.allCases.map(\.rawValue), ["scrollDirection", "windowSwitcher", "inputMethod", "quitGuard", "lastWindowQuit", "dockClick", "keyboardCleaning", "mouseButtons", "audioSwitch", "greenButton", "windowSnap", "focusFollowsMouse", "finderKeys", "quickMenu", "portManager", "clipboardHistory", "xdrBrightness", "speedTest", "startupItems"])
        XCTAssertEqual(ExtensionFeature.xdrBrightness.installedKey, "feature.xdrBrightness.installed")
        XCTAssertTrue(ExtensionFeature.xdrBrightness.needsAccessibility)
        XCTAssertEqual(AppPermission.accessibility.users(isInstalled: { $0 == .xdrBrightness }), [ExtensionFeature.xdrBrightness.title])
        XCTAssertEqual(AppPermission.accessibility.users(isInstalled: { _ in false }), [])
        XCTAssertEqual(ExtensionFeature.windowSwitcher.installedKey, "feature.windowSwitcher.installed")
    }

    /// 登入項目沒啟用時，權限頁不把「自動化」算成它在用
    func testAutomationPermissionFollowsLoginItems() {
        XCTAssertEqual(AppPermission.automation.users(isInstalled: { _ in false }), [])
        XCTAssertEqual(AppPermission.automation.users(isInstalled: { $0 == .startupItems }).count, 1)
    }

    /// 從舊版更新：沒存過加入狀態時，捲動方向和已經打開過的功能保留，沒用過的新功能不會自己出現；存過的照存的
    func testUpgradeKeepsReleasedFeatures() {
        XCTAssertTrue(!ExtensionFeature.xdrBrightness.isInstalled(stored: nil, switchedOn: false))
        XCTAssertTrue(ExtensionFeature.scrollDirection.isInstalled(stored: nil, switchedOn: false))
        XCTAssertTrue(ExtensionFeature.startupItems.isInstalled(stored: nil, switchedOn: false))
        XCTAssertTrue(!ExtensionFeature.speedTest.isInstalled(stored: nil, switchedOn: false))
        XCTAssertTrue(ExtensionFeature.speedTest.isInstalled(stored: nil, switchedOn: true))
        XCTAssertTrue(!ExtensionFeature.windowSwitcher.isInstalled(stored: nil, switchedOn: false))
        XCTAssertTrue(!ExtensionFeature.inputMethod.isInstalled(stored: nil, switchedOn: false))
        for feature in ExtensionFeature.allCases where feature != .windowSwitcher {
            XCTAssertTrue(feature.isInstalled(stored: true, switchedOn: false))
            XCTAssertTrue(!feature.isInstalled(stored: false, switchedOn: true))
        }
    }

    /// 視窗切換只加入沒打開（舊版升級）算沒加入，卡片和功能管理一致；加入又打開的照舊
    func testWindowSwitcherNeedsSwitchOn() {
        XCTAssertTrue(!ExtensionFeature.windowSwitcher.isInstalled(stored: true, switchedOn: false))
        XCTAssertTrue(ExtensionFeature.windowSwitcher.isInstalled(stored: true, switchedOn: true))
        XCTAssertTrue(!ExtensionFeature.windowSwitcher.isInstalled(stored: false, switchedOn: true))
    }

    /// 加入視窗切換時一起打開開關（卡片、貓咪快捷選單面板都一樣），下次啟動推算出來還是加入
    func testInstallingWindowSwitcherTurnsItOn() {
        let switcher = ExtensionFeature.windowSwitcher
        // setInstalled 用的判斷：全新安裝（開關關著）加入後開關打開，下次啟動推算出來還是加入
        let on = switcher.switcherOn(afterSettingInstalled: true, current: false)
        XCTAssertTrue(on)
        XCTAssertTrue(switcher.isInstalled(stored: true, switchedOn: on))
        // 移除時開關不動（設定保留，重新加入時照舊）
        XCTAssertTrue(switcher.switcherOn(afterSettingInstalled: false, current: true))
        XCTAssertTrue(!switcher.switcherOn(afterSettingInstalled: false, current: false))
        // 其他功能加入時不碰視窗切換的開關
        XCTAssertTrue(!ExtensionFeature.allCases.filter { $0 != .windowSwitcher }
            .contains { $0.switcherOn(afterSettingInstalled: true, current: false) })
    }

    /// 頁面靠第一個功能找大項：每個擴充功能頁的功能都要屬於同一個大項
    func testPagesBelongToOneGroup() {
        for page in SettingsV2Page.allCases where !page.features.isEmpty {
            XCTAssertTrue(Set(page.features.map(\.group)).count == 1)
        }
        let groups = SettingsV2Page.allCases.compactMap(\.featureGroup)
        XCTAssertTrue(Set(groups).count == groups.count)
    }

    /// 已經發布過、使用者也打開了的功能（例如舊版就開著視窗切換），更新後不會消失
    func testUpgradeKeepsFeaturesInUse() {
        XCTAssertTrue(ExtensionFeature.windowSwitcher.isInstalled(stored: nil, switchedOn: true))
        XCTAssertTrue(ExtensionFeature.inputMethod.isInstalled(stored: nil, switchedOn: true))
    }

    /// 匯出設定時寫出每個功能實際的加入狀態，沒存過、靠規則算出來的也要寫，換到全新安裝的 Mac 才不會變成沒加入
    func testBackupWritesEveryInstalledState() {
        let values = ExtensionFeature.installedValues { $0 != .inputMethod }
        XCTAssertEqual(values.count, ExtensionFeature.allCases.count)
        XCTAssertEqual(values["feature.scrollDirection.installed"], true)
        XCTAssertEqual(values["feature.windowSwitcher.installed"], true)
        XCTAssertEqual(values["feature.inputMethod.installed"], false)
    }

    /// 全新安裝：擴充功能都不預先加入
    func testFreshInstallAddsNothing() {
        let choices = ExtensionFeature.freshInstallChoices
        XCTAssertEqual(choices.count, ExtensionFeature.allCases.count)
        XCTAssertTrue(choices.values.allSatisfy { !$0 })
    }

    /// 每個功能都有名稱、圖示、分組、標籤與說明，「功能管理」頁才不會出現空白
    func testEveryFeatureIsDescribed() {
        for feature in ExtensionFeature.allCases {
            XCTAssertTrue(!feature.title.isEmpty && !feature.symbol.isEmpty && !feature.detail.isEmpty && !feature.group.title.isEmpty && !feature.badge.isEmpty)
        }
    }
}
