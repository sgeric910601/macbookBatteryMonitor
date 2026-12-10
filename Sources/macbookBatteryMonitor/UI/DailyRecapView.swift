import SwiftUI

/// 「回顧」分頁：今天、昨天或近 7 天用掉、補回多少電量，接電幾次，用電池多久，整機用了多少電
/// 桌上型 Mac 沒有電量，只看整機用電
struct DailyRecapView: View {
    let samples: [HistorySample]
    let now: Date
    let ui: PanelState
    var desktop = false

    var body: some View {
        if desktop { desktopBody } else { batteryBody }
    }

    private var batteryBody: some View {
        // 每次畫面更新只算一次：7 天模式的合計直接用這 7 天的結果，不再重算
        let days = ui.recapRange == .week ? DailyBatteryRecap.days(samples: samples, endingOn: now) : []
        let recap = recap(days)
        return Card(expand: true) {
            VStack(alignment: .leading, spacing: 8) {
                header(String(localized: "電量回顧"), "sun.max", headline(recap))
                HStack(spacing: 8) {
                    metric("用掉", "\(recap.usedPercent)%", "battery.25percent", .orange)
                    metric("補回", "\(recap.chargedPercent)%", "bolt.fill", .green)
                    metric("接電", String(localized: "\(recap.plugInCount) 次"), "powerplug.fill", .cyan)
                }
                if ui.recapRange == .week {
                    // 分頁高度固定：使用電池的時間（合計與最長一次）改成一行小字，長條才放得下
                    Text("使用電池 \(duration(recap.unpluggedMinutes))・最長一次 \(duration(recap.longestUnpluggedMinutes))")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                    weekBars(days.map { ($0.day, $0.recap.energyWh) }, total: recap.energyWh)
                } else {
                    HStack(spacing: 8) {
                        wide("使用電池", duration(recap.unpluggedMinutes))
                        wide("最長一次", duration(recap.longestUnpluggedMinutes))
                        wide("整機用電", recap.energyWh.map(Self.wattHours) ?? "—")
                    }
                }
                Spacer(minLength: 0)
                Text("依電量歷史計算（App 沒在執行的時段不列入）")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var desktopBody: some View {
        let days = ui.recapRange == .week ? DailyEnergyRecap.days(samples: samples, endingOn: now) : []
        let recap: DailyEnergyRecap
        switch ui.recapRange {
        case .today: recap = DailyEnergyRecap.make(samples: samples, day: now)
        case .yesterday: recap = DailyEnergyRecap.make(samples: samples, day: Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now)
        case .week: recap = DailyEnergyRecap.total(days.map(\.recap))
        }
        return Card(expand: true) {
            VStack(alignment: .leading, spacing: 8) {
                header(String(localized: "用電回顧"), "sun.max", desktopHeadline(recap.energyWh))
                HStack(spacing: 8) {
                    metric("整機用電", recap.energyWh.map(Self.wattHours) ?? "—", "bolt.fill", .green)
                    metric("平均耗電", Format.watts(recap.averageWatts), "gauge.with.dots.needle.50percent", .orange)
                    metric("運作時間", recap.energyWh == nil ? "—" : longDuration(recap.activeMinutes), "clock.fill", .cyan)
                }
                if ui.recapRange == .week {
                    weekBars(days.map { ($0.day, $0.recap.energyWh) }, total: recap.energyWh)
                } else {
                    HStack(spacing: 8) {
                        wide("最高耗電", Format.watts(recap.peakWatts))
                        wide("最低耗電", Format.watts(recap.lowestWatts))
                        wide("換算度數", recap.energyWh.map(Self.degrees) ?? "—")
                    }
                }
                Spacer(minLength: 0)
                Text("依耗電歷史計算（睡眠與 App 沒在執行的時段每段最多算 3 分鐘）")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// 卡片標題、一句摘要與範圍切換；標題與摘要由呼叫處翻好再傳進來
    private func header(_ title: String, _ symbol: String, _ headline: String) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                CardTitle(title, systemImage: symbol)
                Text(headline).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer()
            Picker("回顧範圍", selection: ui.binding(\.recapRange)) {
                ForEach(RecapRange.allCases) { Text($0.localizedTitle).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .fixedSize()
        }
    }

    private func recap(_ days: [(day: Date, recap: DailyBatteryRecap)]) -> DailyBatteryRecap {
        switch ui.recapRange {
        case .today: return DailyBatteryRecap.make(samples: samples, day: now)
        case .yesterday:
            let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now
            return DailyBatteryRecap.make(samples: samples, day: yesterday)
        case .week: return DailyBatteryRecap.total(days.map(\.recap))
        }
    }

    /// 每個範圍各寫一整句（英文的語序和中文不同，不能把「今天」接在句子前面）
    private func headline(_ r: DailyBatteryRecap) -> String {
        let used = r.usedPercent, charged = r.chargedPercent
        guard let net = r.netChange else {
            switch ui.recapRange {
            case .today: return String(localized: "今天沒有紀錄")
            case .yesterday: return String(localized: "昨天沒有紀錄")
            case .week: return String(localized: "近 7 天沒有紀錄")
            }
        }
        let change = net > 0 ? "+\(net)" : "\(net)"
        switch ui.recapRange {
        case .today: return String(localized: "今天用掉 \(used)%，補回 \(charged)%，淨變化 \(change)%")
        case .yesterday: return String(localized: "昨天用掉 \(used)%，補回 \(charged)%，淨變化 \(change)%")
        // 近 7 天不寫淨變化：一週的淨變化沒什麼意義，也讓標題維持一行
        case .week: return String(localized: "近 7 天用掉 \(used)%，補回 \(charged)%")
        }
    }

    /// 桌上型的摘要：同樣每個範圍各寫一整句
    private func desktopHeadline(_ wh: Double?) -> String {
        guard let wh else {
            switch ui.recapRange {
            case .today: return String(localized: "今天沒有耗電紀錄")
            case .yesterday: return String(localized: "昨天沒有耗電紀錄")
            case .week: return String(localized: "近 7 天沒有耗電紀錄")
            }
        }
        let energy = Self.wattHours(wh), kwh = Self.degrees(wh)
        switch ui.recapRange {
        case .today: return String(localized: "今天整機用電 \(energy)（\(kwh)）")
        case .yesterday: return String(localized: "昨天整機用電 \(energy)（\(kwh)）")
        case .week: return String(localized: "近 7 天整機用電 \(energy)（\(kwh)）")
        }
    }

    /// 近 7 天每天的整機用電，最後一根是今天
    private func weekBars(_ list: [(day: Date, wh: Double?)], total: Double?) -> some View {
        let peak = max(1, list.compactMap(\.wh).max() ?? 1)
        return VStack(alignment: .leading, spacing: 4) {
            Text(total.map { String(localized: "每日整機用電 · 合計 \(Self.wattHours($0))（\(Self.degrees($0))）") }
                ?? String(localized: "每日整機用電 · 沒有功率紀錄"))
                .font(.caption2).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(list, id: \.day) { item in
                    VStack(spacing: 2) {
                        Text(item.wh.map { String(format: "%.0f", $0) } ?? "—")
                            .font(.system(size: 9)).monospacedDigit().foregroundStyle(.secondary)
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(Color.accentColor.opacity(item.wh == nil ? 0.15 : 0.7))
                            .frame(height: max(2, 22 * (item.wh ?? 0) / peak))
                        Text(Self.dayLabel(item.day))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(Self.dayLabel(item.day)) "
                        + (item.wh.map(Self.wattHours) ?? String(localized: "沒有紀錄"))))
                }
            }
            .frame(height: 50, alignment: .bottom)
        }
    }

    private static func wattHours(_ wh: Double) -> String {
        wh < 10 ? String(format: "%.1f Wh", wh) : String(format: "%.0f Wh", wh)
    }

    /// 1 度 = 1 kWh
    private static func degrees(_ wh: Double) -> String {
        String(format: String(localized: "%.2f 度"), wh / 1000)
    }

    /// 月/日，例如 12/2
    private static func dayLabel(_ day: Date) -> String {
        let parts = Calendar.current.dateComponents([.month, .day], from: day)
        return "\(parts.month ?? 0)/\(parts.day ?? 0)"
    }

    /// 標題都是字面值，用 LocalizedStringKey 讓 SwiftUI 直接翻譯
    private func metric(_ title: LocalizedStringKey, _ value: String, _ symbol: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            // 圖示高度不一（閃電比較高），固定高度三格才對齊
            Image(systemName: symbol).foregroundStyle(color).frame(height: 16)
            Text(value).font(.headline).monospacedDigit()
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// 一排三格，寬度只夠文字：不放圖示，數值太長時稍微縮小而不是截斷
    private func wide(_ title: LocalizedStringKey, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.callout.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// 近 7 天的運作時間會超過 100 小時，方塊放不下：滿一天改寫成「天＋小時」
    private func longDuration(_ minutes: Int) -> String {
        guard minutes >= 24 * 60 else { return duration(minutes) }
        let days = minutes / (24 * 60), hours = minutes % (24 * 60) / 60
        return hours == 0 ? String(localized: "\(days) 天") : String(localized: "\(days) 天 \(hours) 小時")
    }

    private func duration(_ minutes: Int) -> String {
        guard minutes >= 60 else { return String(localized: "\(minutes) 分鐘") }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? String(localized: "\(hours) 小時") : String(localized: "\(hours) 小時 \(rest) 分")
    }
}
