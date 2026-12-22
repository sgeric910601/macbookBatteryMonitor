import SwiftUI

/// 電力總覽與系統細項共用的尺寸：兩頁同高，切換時面板不跳
enum FlowSize {
    static let height: CGFloat = 120
    static let gap: CGFloat = 6
    /// 右側卡片的高度：不論幾張（桌上型沒有螢幕背光只有兩張）都剛好填滿圖高，不在上下留空
    static func card(count: Int) -> CGFloat {
        let n = CGFloat(max(1, count))
        return (height - (n - 1) * gap) / n
    }
    static let source: CGFloat = 88
}

/// 細項標題列的 ⓘ：取樣狀態與估算說明（筆電與桌上型的面板共用）
struct FlowNoteButton: View {
    let breakdown: PowerBreakdown
    @State private var showsNote = false

    var body: some View {
        // 面板不是前景視窗時滑鼠提示不會出現，改成點一下彈出說明
        Button { showsNote.toggle() } label: {
            Image(systemName: "info.circle").contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(breakdown.message)
        .popover(isPresented: $showsNote, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text(breakdown.message)
                Text("總功耗與背光來自感測器，\(breakdown.aneAvailable ? String(localized: "CPU、GPU 與 ANE") : String(localized: "CPU 與 GPU"))為系統估算；「其他」是差值，只是近似值。")
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 240, alignment: .leading)
            .padding(12)
        }
    }
}

struct ComponentPowerFlowView: View {
    let breakdown: PowerBreakdown
    let ui: PanelState
    /// 省電模式關掉流動動畫
    var animated = true
    /// 桌上型 Mac 的面板：來源畫成桌機；值是有沒有內建螢幕（iMac 有，Mac mini 沒有），沒有時「其他」不含螢幕
    var desktopWithDisplay: Bool? = nil
    private var desktop: Bool { desktopWithDisplay != nil }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var chip: Bool { ui.powerFlowLevel == .chip }
    private var settings: AppSettings { .shared }
    /// 依設定隱藏的項目不顯示；沒有 ANE 通道的機型直接拿掉 ANE
    private var rows: [ComponentRow] {
        let all: [ComponentRow] = chip ? [
            ComponentRow(item: .cpu, name: "CPU", symbol: "cpu", watts: breakdown.cpuWatts),
            ComponentRow(item: .gpu, name: "GPU", symbol: "square.stack.3d.up", watts: breakdown.gpuWatts),
            ComponentRow(item: .ane, name: "ANE", symbol: "brain", watts: breakdown.aneWatts),
        ] : [
            ComponentRow(item: .backlight, name: String(localized: "螢幕背光"), symbol: "display", watts: breakdown.backlightWatts),
            ComponentRow(item: .chip, name: String(localized: "晶片運算"), symbol: "cpu", watts: breakdown.chipWatts),
            ComponentRow(item: .other, name: otherName, symbol: "ellipsis", watts: breakdown.otherWatts),
        ]
        return all.filter { available($0.item) && settings.isVisible($0.item) }
    }
    /// 這台機器讀不到的項目（沒有 ANE 通道、沒有背光感測器）直接不顯示
    private func available(_ item: FlowItem) -> Bool {
        switch item {
        case .ane: return breakdown.aneAvailable
        case .backlight: return breakdown.backlightAvailable
        default: return true
        }
    }
    private var otherName: String {
        if breakdown.otherIncludesMissing { return String(localized: "未分類（估算）") }
        if breakdown.backlightAvailable { return String(localized: "其他（估算）") }
        // 沒有背光感測器：MacBook、iMac 的螢幕算在其他裡；Mac mini 這類沒有內建螢幕的桌上型 Mac 就只是其他
        return desktopWithDisplay ?? true ? String(localized: "其他（含螢幕）") : String(localized: "其他（估算）")
    }
    private var chipComplete: Bool {
        breakdown.cpuWatts != nil && breakdown.gpuWatts != nil && (breakdown.aneWatts != nil || !breakdown.aneAvailable)
    }
    private var chipItemsText: String { breakdown.aneAvailable ? String(localized: "CPU、GPU 與 ANE") : String(localized: "CPU 與 GPU") }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                VStack(spacing: 5) {
                    Image(systemName: chip ? "cpu" : (desktop ? "desktopcomputer" : "laptopcomputer")).font(.system(size: 21))
                    Text(Format.watts(chip ? breakdown.chipWatts : breakdown.systemWatts))
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                    Text(!chip ? "系統負載" : chipComplete ? "晶片合計" : "已取得合計").font(.system(size: 9)).foregroundStyle(.secondary)
                }
                .frame(width: 58, height: FlowSize.source)
                .background(Color.primary.opacity(0.055), in: UnevenRoundedRectangle(topLeadingRadius: 13, bottomLeadingRadius: 13))
                ComponentRibbons(values: rows.map(\.watts), zeroLabels: rows.map { $0.item == .cpu }, total: chip ? breakdown.chipWatts : breakdown.systemWatts,
                                 animated: animated && !reduceMotion, dark: scheme == .dark)
                    .frame(maxWidth: .infinity).frame(height: FlowSize.height)
                    .accessibilityHidden(true)
                VStack(spacing: FlowSize.gap) {
                    if rows.isEmpty {
                        Button { ui.openSettings(.menuBar) } label: {
                            Text("項目都已隱藏\n點這裡到設定調整")
                                .font(.system(size: 9)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        .buttonStyle(.plain)
                        .help("打開設定 → 電源顯示")
                    }
                    ForEach(rows, id: \.item) { row in
                        if row.item == .chip {
                            Button { ui.powerFlowLevel = .chip } label: {
                                endpoint(row, expandable: true)
                            }
                            .buttonStyle(.plain)
                            .help("展開 \(chipItemsText) 功耗")
                            .accessibilityLabel("晶片運算，\(Format.watts(row.watts))，展開細項")
                        } else {
                            endpoint(row, expandable: false)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(row.name)，\(Format.watts(row.watts))")
                        }
                    }
                }
                .frame(width: 72)
            }
        }
    }

    private func endpoint(_ row: ComponentRow, expandable: Bool) -> some View {
        // 圖示小一點、行距收緊，卡片上下才有留白
        VStack(spacing: 1) {
            Image(systemName: row.symbol).font(.system(size: 12))
            HStack(spacing: 2) {
                Text(row.name).font(.system(size: 9))
                if expandable { Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)) }
            }
        }
        .frame(maxWidth: .infinity).frame(height: FlowSize.card(count: rows.count))
        .background(Color.primary.opacity(expandable ? 0.085 : 0.055),
                    in: UnevenRoundedRectangle(bottomTrailingRadius: 11, topTrailingRadius: 11))
    }
}

private struct ComponentRow {
    var item: FlowItem
    var name: String
    var symbol: String
    var watts: Double?
}

private struct ComponentRibbons: NSViewRepresentable {
    let values: [Double?]
    /// 0 W 也要標數字的項目
    let zeroLabels: [Bool]
    let total: Double?
    let animated: Bool
    let dark: Bool
    func makeNSView(context: Context) -> ComponentRibbonView { ComponentRibbonView() }
    func updateNSView(_ view: ComponentRibbonView, context: Context) {
        let config = ComponentRibbonView.Configuration(values: values, zeroLabels: zeroLabels, total: total, animated: animated, dark: dark)
        if view.configuration != config { view.configuration = config; view.needsLayout = true }
    }
}

private final class ComponentRibbonView: NSView {
    struct Configuration: Equatable {
        var values: [Double?]
        var zeroLabels: [Bool]
        var total: Double?
        var animated: Bool
        var dark: Bool
    }
    var configuration: Configuration?
    private let flows = PowerFlowLayers()
    override var isFlipped: Bool { true }
    override init(frame: NSRect) { super.init(frame: frame); wantsLayer = true }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard let layer, let c = configuration, bounds.width > 8 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayers?.filter { !(($0.name ?? "").hasPrefix("flow-")) }.forEach { $0.removeFromSuperlayer() }
        flows.begin(in: layer)
        // Match the source card and destination cards (FlowSize).
        // Only measured positive branches participate in the source split.
        let active = c.values.map { $0.map { $0.isFinite && $0 > 0 } ?? false }
        let count = active.filter { $0 }.count
        let sourceWidth: CGFloat = count > 0 ? FlowSize.source / CGFloat(count) : 0
        var source: CGFloat = (bounds.height - FlowSize.source) / 2
        // 右側卡片依張數填滿高度（見 FlowSize.card）；項目被隱藏時卡片變少，流帶終點跟著卡片位置
        let card = FlowSize.card(count: c.values.count)
        let pitch = card + FlowSize.gap
        let top = max(0, (bounds.height - (CGFloat(c.values.count) * pitch - FlowSize.gap)) / 2)
        let start: CGFloat = 4
        let end = bounds.width - 4
        let ink = c.dark ? NSColor(white: 0.95, alpha: 1) : NSColor(white: 0.24, alpha: 1)
        for index in c.values.indices {
            let center = top + CGFloat(index) * pitch + card / 2
            let width = card
            // 標籤在圖的水平正中央；那裡流帶的中線是起點與終點中線的平均（貝茲曲線 t = 0.5）
            var labelY = center
            if active[index] {
                labelY = (source + sourceWidth / 2 + center) / 2
                let path = CGMutablePath()
                path.move(to: CGPoint(x: start, y: source))
                path.addCurve(to: CGPoint(x: end, y: center - width / 2),
                              control1: CGPoint(x: bounds.width / 2, y: source),
                              control2: CGPoint(x: bounds.width / 2, y: center - width / 2))
                path.addLine(to: CGPoint(x: end, y: center + width / 2))
                path.addCurve(to: CGPoint(x: start, y: source + sourceWidth),
                              control1: CGPoint(x: bounds.width / 2, y: center + width / 2),
                              control2: CGPoint(x: bounds.width / 2, y: source + sourceWidth))
                path.closeSubpath()
                let base = CAShapeLayer()
                base.path = path
                base.fillColor = (c.dark ? NSColor.white : NSColor.black).withAlphaComponent(0.065).cgColor
                layer.addSublayer(base)
                flows.update(id: "flow-\(index)", path: path, bounds: bounds, animated: c.animated,
                             dark: c.dark, startX: start, endX: end)
                source += sourceWidth
            }
            // 閒置（量到 0 W）不標數字；讀不到（nil）仍顯示「—」。CPU 的 0 W 是計數不更新（M1、M2 Pro），照樣標出來
            if !c.zeroLabels[index], let value = c.values[index], value.isFinite, value <= 0 { continue }
            let label = CATextLayer()
            label.contentsScale = window?.backingScaleFactor ?? 2
            label.frame = CGRect(x: 4, y: labelY - 8, width: bounds.width - 8, height: 20)
            label.alignmentMode = .center
            label.string = NSAttributedString(string: Format.watts(c.values[index]), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold), .foregroundColor: ink])
            layer.addSublayer(label)
        }
        flows.end()
        CATransaction.commit()
    }
}
