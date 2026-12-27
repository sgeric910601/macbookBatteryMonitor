import Foundation

/// 擴充功能：設定側邊欄「擴充功能」組裡可以加入或移除的功能。
/// 電池、充電、系統監控、充電夥伴、周邊設備是基本功能，不在這裡、不能移除。
/// 沒加入的功能不會啟動，設定頁裡它的卡片收合；移除只改加入狀態，重新加入時原本的設定都還在。
/// 原始值是存在設定裡的鍵，只能新增、不能改名
enum ExtensionFeature: String, CaseIterable, Identifiable {
    case scrollDirection
    case windowSwitcher
    case inputMethod
    case quitGuard
    case lastWindowQuit
    case dockClick
    case keyboardCleaning
    case mouseButtons
    case audioSwitch
    case greenButton
    case windowSnap
    case focusFollowsMouse
    case finderKeys
    case quickMenu
    case portManager
    case clipboardHistory
    case xdrBrightness
    case speedTest
    case startupItems

    var id: String { rawValue }

    var installedKey: String { "feature.\(rawValue).installed" }

    var title: String {
        switch self {
        case .scrollDirection: return String(localized: "捲動方向")
        case .windowSwitcher: return String(localized: "視窗切換")
        case .inputMethod: return String(localized: "中文輸入法")
        case .quitGuard: return String(localized: "⌘Q／⌘W 防誤觸")
        case .lastWindowQuit: return String(localized: "關閉最後視窗時結束 App")
        case .dockClick: return String(localized: "點 Dock 圖示縮到 Dock")
        case .keyboardCleaning: return String(localized: "鍵盤清潔模式")
        case .mouseButtons: return String(localized: "滑鼠側鍵")
        case .audioSwitch: return String(localized: "音訊切換")
        case .greenButton: return String(localized: "綠色按鈕放大")
        case .windowSnap: return String(localized: "視窗吸附")
        case .focusFollowsMouse: return String(localized: "焦點跟著滑鼠")
        case .finderKeys: return String(localized: "Finder 加強")
        case .quickMenu: return String(localized: "貓咪快捷選單")
        case .portManager: return String(localized: "Port 管理與結束程式")
        case .clipboardHistory: return String(localized: "剪貼簿歷史")
        case .xdrBrightness: return String(localized: "XDR 額外增亮")
        case .speedTest: return String(localized: "網路測速")
        case .startupItems: return String(localized: "登入項目管理")
        }
    }

    var symbol: String {
        switch self {
        case .scrollDirection: return "arrow.up.arrow.down"
        case .windowSwitcher: return "macwindow.on.rectangle"
        case .inputMethod: return "keyboard"
        case .quitGuard: return "hand.raised"
        case .lastWindowQuit: return "xmark.app"
        case .dockClick: return "dock.arrow.down.rectangle"
        case .keyboardCleaning: return "sparkles"
        case .mouseButtons: return "computermouse"
        case .audioSwitch: return "speaker.wave.2"
        case .greenButton: return "arrow.up.left.and.arrow.down.right"
        case .windowSnap: return "rectangle.split.2x1"
        case .focusFollowsMouse: return "cursorarrow.motionlines"
        case .finderKeys: return "folder"
        case .quickMenu: return "cat"
        case .portManager: return "point.3.connected.trianglepath.dotted"
        case .clipboardHistory: return "doc.on.clipboard"
        case .xdrBrightness: return "sun.max.fill"
        case .speedTest: return "speedometer"
        case .startupItems: return "power"
        }
    }

    /// 大項：功能管理頁的分組，和側邊欄的頁面一致
    var group: FeatureGroup {
        switch self {
        case .inputMethod, .quitGuard, .keyboardCleaning: return .keyboard
        case .scrollDirection, .mouseButtons: return .mouse
        case .windowSwitcher, .lastWindowQuit, .dockClick, .greenButton, .windowSnap, .focusFollowsMouse, .finderKeys: return .windows
        case .quickMenu, .audioSwitch, .clipboardHistory: return .quickMenu
        case .portManager, .speedTest, .xdrBrightness: return .network
        case .startupItems: return .system
        }
    }

    static func members(of group: FeatureGroup) -> [ExtensionFeature] { allCases.filter { $0.group == group } }

    /// 打開的大項：沒存過時（從舊版更新）用已加入功能的組；已加入的功能所屬的大項一定是開的，
    /// 例如匯入的備份加入了某個功能，它的大項跟著打開
    /// stored 是 FeatureGroup 的代號，不認得的丟掉
    static func enabledGroups(stored: [String]?, installed: Set<ExtensionFeature>) -> Set<FeatureGroup> {
        Set((stored ?? []).compactMap(FeatureGroup.init(rawValue:))).union(installed.map(\.group))
    }

    /// 加入後在背景做什麼，標在名稱旁邊，讓人知道它會監聽哪種輸入
    var badge: String {
        switch self {
        case .scrollDirection: return String(localized: "監聽滑鼠捲動")
        case .windowSwitcher: return String(localized: "監聽鍵盤")
        case .inputMethod: return String(localized: "監聽鍵盤")
        case .quitGuard: return String(localized: "監聽鍵盤")
        case .lastWindowQuit: return String(localized: "監聽視窗")
        case .dockClick: return String(localized: "監聽滑鼠點擊")
        case .keyboardCleaning: return String(localized: "清潔時攔截鍵盤")
        case .mouseButtons: return String(localized: "監聽滑鼠側鍵")
        case .audioSwitch: return String(localized: "不需要權限")
        case .greenButton: return String(localized: "監聽滑鼠點擊")
        case .windowSnap: return String(localized: "監聽滑鼠拖曳")
        case .focusFollowsMouse: return String(localized: "監聽滑鼠移動")
        case .finderKeys: return String(localized: "監聽鍵盤")
        case .quickMenu: return String(localized: "不需要權限")
        case .portManager: return String(localized: "不需要權限")
        case .clipboardHistory: return String(localized: "每 0.75 秒看剪貼簿")
        case .xdrBrightness: return String(localized: "監聽亮度鍵")
        case .speedTest: return String(localized: "按下才連網")
        case .startupItems: return String(localized: "需要「自動化」權限")
        }
    }

    var detail: String {
        switch self {
        case .scrollDirection: return String(localized: "滑鼠與觸控板分開設定捲動方向")
        case .windowSwitcher: return String(localized: "用視窗切換取代 Cmd+Tab")
        case .inputMethod: return String(localized: "Caps Lock 切換中英不延遲、按住 Shift 打半形英文與符號")
        case .quitGuard: return String(localized: "要按住 ⌘Q 或 ⌘W 一下子才結束 App 或關閉，避免誤按")
        case .lastWindowQuit: return String(localized: "App 最後一個視窗關掉時自動結束它，可以設定例外")
        case .dockClick: return String(localized: "點目前 App 的 Dock 圖示，把它的視窗縮到 Dock 或隱藏，再點一次叫回來")
        case .keyboardCleaning: return String(localized: "暫時停用鍵盤，方便擦鍵盤；時間到或點「結束清潔」就恢復")
        case .mouseButtons: return String(localized: "多按鍵滑鼠的第 4、5 鍵換成上一頁、下一頁或 Mission Control")
        case .audioSwitch: return String(localized: "面板上切換音訊輸出裝置、一鍵把麥克風靜音")
        case .greenButton: return String(localized: "點視窗的綠色按鈕改成填滿螢幕（不進全螢幕），再按一次還原")
        case .windowSnap: return String(localized: "把視窗拖到螢幕邊緣或角落，放開後排成半邊、填滿或四分之一")
        case .focusFollowsMouse: return String(localized: "指標移到分割畫面的另一半或另一個螢幕就能直接操作，不用先點一下")
        case .finderKeys: return String(localized: "在 Finder 用 ⌘X、⌘V 剪下搬移檔案，按 F2 重新命名")
        case .quickMenu: return String(localized: "選單列多一個貓咪圖示，點開直接操作防止休眠、麥克風、鍵盤清潔、音訊輸出、剪貼簿歷史與功能開關")
        case .portManager: return String(localized: "網路面板列出監聽中的連接埠，可以結束對應的程式；CPU、記憶體清單可以右鍵結束 App")
        case .clipboardHistory: return String(localized: "記住最近 30 筆複製的文字（只在記憶體、不記密碼工具標成機密的內容），從貓咪快捷選單選回來（要一起啟用貓咪快捷選單）")
        case .xdrBrightness: return String(localized: "讓內建 XDR 螢幕額外增亮，亮度鍵到頂後可自動啟用；會增加耗電")
        case .speedTest: return String(localized: "網路面板多一個測速卡片，按下才測：約 20～30 秒、會用掉數百 MB 流量，連到 Apple 的測速伺服器；要開著系統監控的網路模組才看得到")
        case .startupItems: return String(localized: "列出登入時自動啟動的項目，可以新增、停用或移除；打開頁面時才讀取，要允許「自動化」控制 System Events")
        }
    }

    /// 需要「輔助使用」權限（權限頁依這個列出用到的功能）
    var needsAccessibility: Bool {
        switch self {
        case .audioSwitch, .quickMenu, .portManager, .clipboardHistory, .speedTest, .startupItems: return false
        default: return true
        }
    }

    /// 沒存過加入狀態（從還沒有擴充功能的舊版更新）時：捲動方向、登入項目（舊版本來就看得到），以及開關已經打開過的功能（switchedOn）視為已加入，
    /// 更新不會讓它消失；沒用過的新功能不會自己出現，要到「功能管理」加入
    func isInstalled(stored: Bool?, switchedOn: Bool) -> Bool {
        // 視窗切換的卡片是「加入且打開」才算開；舊版只加入沒打開的人算沒加入，功能管理和卡片才一致
        if self == .windowSwitcher, !switchedOn { return false }
        return stored ?? (self == .scrollDirection || self == .startupItems || switchedOn)
    }

    /// 加入時要一起打開自己的開關：視窗切換是「加入且打開」才算開，只加入的話下次啟動會被推算成沒加入
    var switchesOnWhenInstalled: Bool { self == .windowSwitcher }

    /// 按下加入或移除之後，視窗切換自己的開關該是什麼：加入視窗切換時一定打開，其他情況照舊
    func switcherOn(afterSettingInstalled installed: Bool, current: Bool) -> Bool {
        installed && switchesOnWhenInstalled ? true : current
    }

    /// 會建立會擋輸入的攔截（EventTapAccess.createTap）的功能：權限異常停用中，只有加入了這些才需要定時試建、顯示暫停警告
    static let blockingTap: [ExtensionFeature] = [.windowSwitcher, .scrollDirection, .inputMethod, .quitGuard, .finderKeys,
                                                  .greenButton, .mouseButtons, .keyboardCleaning, .xdrBrightness]

    /// 每個功能實際的加入狀態，寫進匯出的設定：沒存過、靠規則算出來的也寫出來
    static func installedValues(_ isInstalled: (ExtensionFeature) -> Bool) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0.installedKey, isInstalled($0)) })
    }

    /// 全新安裝第一次啟動時寫入：擴充功能一開始都不加入，免得一裝好就看到權限要求或多出按鈕
    static var freshInstallChoices: [String: Bool] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0.installedKey, false) })
    }
}

/// 擴充功能的大項。原始值是存進設定與備份的代號（固定英文），畫面上的名稱放在 title，翻譯後已存的狀態仍讀得到；
/// 宣告順序就是功能管理頁與側邊欄的順序
enum FeatureGroup: String, CaseIterable, Identifiable {
    case keyboard, mouse, windows, quickMenu, network, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .keyboard: return String(localized: "鍵盤")
        case .mouse: return String(localized: "滑鼠與觸控板")
        case .windows: return String(localized: "視窗與 Dock")
        case .quickMenu: return String(localized: "貓咪快捷選單")
        case .network: return String(localized: "網路與螢幕")
        case .system: return String(localized: "系統")
        }
    }
}
