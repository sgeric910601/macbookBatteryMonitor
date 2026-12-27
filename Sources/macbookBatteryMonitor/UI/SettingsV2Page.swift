import SwiftUI


/// 設定視窗的頁面
enum SettingsV2Page: String, CaseIterable, Identifiable {
    case general, menuBar, monitor, power
    case charging, companion, peripherals
    case keyboard, mouse, windows, quickMenu, network, features
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return String(localized: "一般")
        case .menuBar: return String(localized: "電源顯示")
        case .monitor: return String(localized: "系統監控")
        case .power: return String(localized: "省電與睡眠")
        case .charging: return String(localized: "充電")
        case .companion: return String(localized: "充電夥伴")
        case .peripherals: return String(localized: "周邊設備")
        case .keyboard: return String(localized: "鍵盤")
        case .mouse: return String(localized: "滑鼠與觸控板")
        case .windows: return String(localized: "視窗與 Dock")
        case .quickMenu: return String(localized: "貓咪快捷選單")
        case .network: return String(localized: "網路與螢幕")
        case .features: return String(localized: "功能管理")
        case .system: return String(localized: "權限與登入項目")
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .menuBar: return "menubar.rectangle"
        case .monitor: return "cpu"
        case .power: return "moon.zzz"
        case .charging: return "battery.100.bolt"
        case .companion: return "pawprint"
        case .peripherals: return "headphones"
        case .keyboard: return "keyboard"
        case .mouse: return "computermouse"
        case .windows: return "dock.rectangle"
        case .quickMenu: return "cat"
        case .network: return "sun.max.fill"
        case .features: return "square.grid.2x2"
        case .system: return "lock.shield"
        }
    }

    var tint: Color {
        switch self {
        case .general: return .gray
        case .menuBar: return .blue
        case .monitor: return .orange
        // 黃色上的白字看不清楚：用深一點的琥珀色
        case .power, .network: return Color(red: 0.86, green: 0.6, blue: 0.1)
        case .charging: return .green
        case .companion: return .pink
        case .peripherals: return .purple
        case .keyboard, .mouse: return .cyan
        case .windows: return .mint
        case .quickMenu: return .pink
        case .features: return .indigo
        case .system: return .teal
        }
    }

    func subtitle(hasBattery: Bool) -> String {
        self == .menuBar && !hasBattery ? String(localized: "選單列的圖示，以及面板裡的電力流向") : subtitle
    }

    var subtitle: String {
        switch self {
        case .general: return String(localized: "App 圖示、通知、開機啟動、更新與設定備份")
        case .menuBar: return String(localized: "選單列的電池圖示，以及電池面板要顯示的項目")
        case .monitor: return String(localized: "選單列的系統監控與警示")
        case .power: return String(localized: "更新頻率、省電與睡眠")
        case .charging: return String(localized: "充電上限與智慧充電")
        case .companion: return String(localized: "充電夥伴的外觀與桌面寵物")
        case .peripherals: return String(localized: "藍牙設備的低電量通知與目前連著的裝置")
        case .keyboard: return String(localized: "中文輸入法、防誤觸與鍵盤清潔")
        case .mouse: return String(localized: "捲動方向與滑鼠側鍵")
        case .windows: return String(localized: "視窗切換、吸附、綠色按鈕、Finder 加強、Dock 點擊")
        case .quickMenu: return String(localized: "選單列的貓咪圖示，以及面板上要放哪些項目")
        case .network: return String(localized: "Port 管理、網路測速與內建 XDR 螢幕的額外增亮")
        case .features: return String(localized: "打開大項後，在各頁啟用需要的功能")
        case .system: return String(localized: "用到的系統權限與登入時自動啟動的項目")
        }
    }

    /// 這頁的擴充功能（每個一張卡，標題列直接開關）
    var features: [ExtensionFeature] {
        switch self {
        case .keyboard: return [.inputMethod, .quitGuard, .keyboardCleaning]
        case .mouse: return [.scrollDirection, .mouseButtons]
        case .windows: return [.windowSwitcher, .lastWindowQuit, .dockClick, .greenButton, .windowSnap, .focusFollowsMouse, .finderKeys]
        case .quickMenu: return [.quickMenu, .audioSwitch, .clipboardHistory]
        case .network: return [.portManager, .speedTest, .xdrBrightness]
        default: return []
        }
    }

    /// 這頁屬於哪個大項（功能管理）；不是擴充功能頁時為 nil
    var featureGroup: FeatureGroup? { features.first?.group }

    /// 側邊欄：基本、電池（沒有電池時只剩周邊設備）、擴充功能、最下面的權限與登入項目。
    /// 擴充功能的頁面要先在功能管理打開大項才出現，功能管理一直都在
    static func sidebar(hasBattery: Bool, enabledGroups: Set<FeatureGroup>) -> [(title: String, pages: [SettingsV2Page])] {
        let extensions: [SettingsV2Page] = [.keyboard, .mouse, .windows, .quickMenu, .network]
        return [
            (String(localized: "基本"), [.general, .menuBar, .monitor, .power]),
            (String(localized: "電池"), hasBattery ? [.charging, .companion, .peripherals] : [.peripherals]),
            (String(localized: "擴充功能"), extensions.filter { $0.featureGroup.map(enabledGroups.contains) ?? true } + [.features]),
            (String(localized: "系統"), [.system]),
        ]
    }
}
