import AppKit
import SwiftUI

enum Format {
    static func duration(_ minutes: Int?) -> String {
        guard let minutes, minutes >= 0 else { return "—" }
        if minutes < 60 { return String(localized: "\(minutes) 分") }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? String(localized: "\(h) 小時") : String(localized: "\(h) 小時 \(m) 分")
    }

    static func clock(_ minutes: Int?) -> String? {
        guard let minutes, minutes >= 0 else { return nil }
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    static func watts(_ w: Double?) -> String {
        guard let w else { return "—" }
        return String(format: "%.1f W", w)
    }

    static func mAh(_ v: Int?) -> String {
        guard let v else { return "—" }
        return "\(v.formatted()) mAh"
    }

    static func milliamps(_ v: Double?) -> String {
        guard let v else { return "—" }
        return "\(Int(v.rounded()).formatted()) mA"
    }

    static func since(_ date: Date, now: Date = Date()) -> String {
        duration(max(0, Int(now.timeIntervalSince(date) / 60)))
    }
}

extension PowerState {
    var title: String {
        switch self {
        case .discharging: return String(localized: "使用電池中")
        case .charging: return String(localized: "充電中")
        case .pluggedIdle: return String(localized: "已接電源・未充電")
        case .full: return String(localized: "已充飽")
        case .limitReached: return String(localized: "已達充電上限")
        }
    }

    var symbol: String {
        switch self {
        case .discharging: return "battery.75percent"
        case .charging: return "bolt.fill"
        case .pluggedIdle: return "powerplug.fill"
        case .full: return "checkmark.circle.fill"
        case .limitReached: return "checkmark.shield.fill"
        }
    }

    var tint: Color {
        switch self {
        case .discharging: return .secondary
        case .charging: return .green
        case .pluggedIdle: return .orange
        case .full: return .green
        case .limitReached: return .green
        }
    }
}

extension Color {
    /// 卡片底色。面板是半透明的 popover，淺色時後面有深色視窗會把底染灰，再疊一層淡黑文字就落在灰底上，
    /// 所以淺色改用系統的實色卡片底（白色）；深色維持原本的淡白
    static func cardFill(_ scheme: ColorScheme) -> Color {
        scheme == .light ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(0.045)
    }
}

struct Card<Content: View>: View {
    /// 填滿父層給的高度（下方分頁用，切換時高度才不會跳）
    var expand = false
    @ViewBuilder var content: Content
    /// 新版設定視窗（值是這頁的主題色）：較大的圓角、平面底色與細框，不用漸層
    @Environment(\.settingsV2Tint) private var v2Tint
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if let v2Tint {
            content
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: expand ? .infinity : nil, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.7)))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        } else {
            content
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: expand ? .infinity : nil, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cardFill(colorScheme)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
        }
    }
}

struct CardTitle: View {
    let title: String
    let systemImage: String

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    @Environment(\.settingsV2Tint) private var v2Tint

    var body: some View {
        if let v2Tint {
            HStack(spacing: 8) {
                IconTile(symbol: systemImage, tint: v2Tint, size: 30)
                Text(title).font(.headline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        } else {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }
}

/// 面板用的大電池圖示
struct BatteryGlyph: View {
    var percent: Int
    var state: PowerState
    var lowThreshold: Int
    /// 有設定充電上限時，在電池裡畫一條刻度線
    var limit: Int? = nil

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let nub = max(3, geo.size.width * 0.06)
            let bodyWidth = geo.size.width - nub - 2
            HStack(spacing: 2) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: h * 0.28, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.55), lineWidth: 2)
                    RoundedRectangle(cornerRadius: h * 0.16, style: .continuous)
                        .fill(color.gradient)
                        .frame(width: max(3, (bodyWidth - 8) * CGFloat(min(max(percent, 0), 100)) / 100))
                        .padding(4)
                    if let limit, limit < 100 {
                        Rectangle()
                            .fill(Color.primary.opacity(0.7))
                            .frame(width: 1.5, height: h - 4)
                            .offset(x: 4 + (bodyWidth - 8) * CGFloat(limit) / 100 - 0.75)
                    }
                    if let overlay {
                        Image(systemName: overlay)
                            .font(.system(size: h * 0.5, weight: .heavy))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.4), radius: 1)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: bodyWidth)
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.secondary.opacity(0.55))
                    .frame(width: nub, height: h * 0.38)
            }
        }
    }

    private var color: Color {
        guard state == .discharging else { return .green }
        if percent <= lowThreshold { return .red }
        if percent <= lowThreshold + 10 { return .orange }
        return .green
    }

    private var overlay: String? {
        switch state {
        case .charging: return "bolt.fill"
        case .pluggedIdle, .full, .limitReached: return "powerplug.fill"
        case .discharging: return nil
        }
    }
}
