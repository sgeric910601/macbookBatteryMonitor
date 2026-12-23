import Foundation

/// 電力流向細項（系統細項、晶片細項）可以自己決定要不要顯示的項目
enum FlowItem: String, CaseIterable, Identifiable {
    case backlight, chip, other
    case cpu, gpu, ane

    var id: String { rawValue }

    var title: String {
        switch self {
        case .backlight: return String(localized: "螢幕背光")
        case .chip: return String(localized: "晶片運算")
        case .other: return String(localized: "其他（估算）")
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .ane: return "ANE"
        }
    }

    /// 屬於「晶片運算」展開後的那一層
    var isChipDetail: Bool { self == .cpu || self == .gpu || self == .ane }

    static let systemLevel: [FlowItem] = [.backlight, .chip, .other]
    static let chipLevel: [FlowItem] = [.cpu, .gpu, .ane]
}

/// 「詳細資訊」分頁可以自己決定要不要顯示的欄位，順序即畫面上的順序（每列兩欄）
enum DetailField: String, CaseIterable, Identifiable {
    case voltage, current, batteryPower, systemPower
    case systemEstimate, temperature, health, computedHealth
    case cycles, condition, remaining, fullCharge
    case design, lowPower, adapter, chargeLimit
    case adapterVoltage, adapterCurrent

    var id: String { rawValue }

    /// 數字已在電力流向、頂部或充電器規格顯示：全新安裝預設隱藏，仍可在設定 → 電源顯示打開
    static let hiddenOnFreshInstall: Set<DetailField> = [.batteryPower, .systemPower, .systemEstimate,
                                                         .adapter, .adapterVoltage, .adapterCurrent]

    /// 可以顯示的欄位：主面板有充電上限滑桿時，上限只顯示在滑桿上，不列在詳細資訊
    static func available(limitSlider: Bool) -> [DetailField] {
        guard limitSlider else { return allCases }
        // 拿掉充電上限後把低耗電模式移到最後，變壓器、變壓器電壓、變壓器電流才會排在一起
        return allCases.filter { $0 != .chargeLimit && $0 != .lowPower } + [.lowPower]
    }

    var title: String {
        switch self {
        case .voltage: return String(localized: "電池電壓")
        case .current: return String(localized: "電池電流")
        case .batteryPower: return String(localized: "電池功率")
        case .systemPower: return String(localized: "系統耗電")
        case .systemEstimate: return String(localized: "系統預估")
        case .temperature: return String(localized: "電池溫度")
        case .health: return String(localized: "健康度")
        case .computedHealth: return String(localized: "容量推算")
        case .cycles: return String(localized: "循環次數")
        case .condition: return String(localized: "電池狀況")
        case .remaining: return String(localized: "剩餘容量")
        case .fullCharge: return String(localized: "滿充容量")
        case .design: return String(localized: "設計容量")
        case .lowPower: return String(localized: "低耗電模式")
        case .adapter: return String(localized: "變壓器")
        case .chargeLimit: return String(localized: "充電上限")
        case .adapterVoltage: return String(localized: "變壓器電壓")
        case .adapterCurrent: return String(localized: "變壓器電流")
        }
    }

    /// 設定頁勾選清單用的名稱：面板空間小，部分欄位的英文縮短了；勾選清單放得下，用完整名稱
    var settingsTitle: String {
        switch self {
        case .design: return String(localized: "detailField.design.full", defaultValue: "設計容量")
        case .lowPower: return String(localized: "detailField.lowPower.full", defaultValue: "低耗電模式")
        default: return title
        }
    }
}
