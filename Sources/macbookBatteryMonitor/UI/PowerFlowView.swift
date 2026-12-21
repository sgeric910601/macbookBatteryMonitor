import SwiftUI

struct PowerFlowView: View {
    let s: BatterySnapshot
    let e: Estimates
    var breakdown: PowerBreakdown? = nil
    var ui: PanelState? = nil
    /// 省電模式：改用靜態圖示，不跑動畫
    var powerSaving = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var showsNote = false

    var body: some View {
        // 標題列和圖之間不用留太寬
        VStack(spacing: 6) {
            if let ui, let breakdown {
                HStack {
                    if ui.powerFlowLevel != .overview {
                        Button {
                            ui.powerFlowLevel = ui.powerFlowLevel == .chip ? .components : .overview
                        } label: {
                            Label(ui.powerFlowLevel == .chip ? "系統細項" : "電力總覽", systemImage: "chevron.left")
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        // 滿電時流向圖可能維持待命拓樸，即時帶正負號的電池功率放在標題列，面板高度不變
                        Text(e.state == .full ? "電力流向・電池 \(Format.watts(e.batteryWatts))" : "電力流向")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    Spacer()
                    if ui.powerFlowLevel == .overview {
                        Button {
                            ui.powerFlowLevel = .components
                        } label: {
                            // 箭頭在文字右邊；整個範圍（含中間空白）都能點
                            HStack(spacing: 3) {
                                Text("系統細項")
                                Image(systemName: "chevron.right")
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("展開螢幕背光、晶片運算與其他功耗")
                    } else {
                        // 細項的估算說明收進 ⓘ，圖才能和總覽同高，切換時面板不跳
                        HStack(spacing: 4) {
                            Text(AppSettings.shared.updateText)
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
                        .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                if ui.powerFlowLevel == .overview {
                    diagram
                } else {
                    ComponentPowerFlowView(breakdown: breakdown, ui: ui, animated: !powerSaving)
                }
            } else {
                diagram
            }
        }
    }

    private var diagram: some View {
        Group {
            if powerSaving {
                StaticPowerFlowView(s: s, e: e)
            } else {
                PowerFlowDiagram(snapshot: s, estimates: e, animated: !reduceMotion, dark: colorScheme == .dark)
            }
        }
        .frame(height: FlowSize.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("電力流向")
        .accessibilityValue("\(e.state.title)，系統耗電 \(Format.watts(e.systemWatts))，電池功率 \(Format.watts(e.batteryWatts))")
    }
}

private struct PowerFlowDiagram: NSViewRepresentable {
    let snapshot: BatterySnapshot
    let estimates: Estimates
    let animated: Bool
    let dark: Bool

    func makeNSView(context: Context) -> DiagramView { DiagramView() }
    func updateNSView(_ view: DiagramView, context: Context) {
        let configuration = DiagramView.Configuration(
            connected: snapshot.externalConnected, flowKind: estimates.flowKind, batteryWatts: estimates.batteryWatts,
            systemWatts: estimates.systemWatts, adapterWatts: estimates.adapterInputWatts,
            ratedWatts: snapshot.adapter?.watts, animated: animated, dark: dark)
        if view.configuration != configuration {
            view.configuration = configuration
            view.needsLayout = true
        }
    }
}

/// 灰色 Sankey 圖由 Core Animation 合成，標籤固定在流帶中央。
private final class DiagramView: NSView {
    struct Configuration: Equatable {
        var connected: Bool
        var flowKind: PowerFlowKind
        var batteryWatts: Double
        var systemWatts: Double?
        var adapterWatts: Double?
        var ratedWatts: Int?
        var animated: Bool
        var dark: Bool
    }
    var configuration: Configuration?
    private let flows = PowerFlowLayers()
    private var branchIndex = 0
    override var isFlipped: Bool { true }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard let layer, let c = configuration, bounds.width > 100 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayers?.filter { !($0.name ?? "").hasPrefix("flow-") }.forEach { $0.removeFromSuperlayer() }
        flows.begin(in: layer)
        branchIndex = 0
        let clipping = CAShapeLayer()
        // 圓角不能超過寬高的一半，否則 CGPath 會觸發斷言閃退
        let radius = max(0, min(15, bounds.width / 2, bounds.height / 2))
        clipping.path = bounds.isEmpty ? nil : CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        layer.mask = clipping
        let h = bounds.height
        let w = bounds.width
        let sourceWidth: CGFloat = 44
        let sinkX = w - 44
        let x1 = sourceWidth + 4
        let x2 = sinkX - 4
        let charging = c.connected && c.flowKind == .charging
        let mixed = c.connected && c.flowKind == .mixed
        // 流向圖確認期間（10 秒）可能沿用方向相反的舊圖，電池那條最少畫 0 W，不顯示負瓦數
        let active = c.connected || abs(c.batteryWatts) >= 0.05
        let adapterText: String = c.adapterWatts.map { Format.watts($0) }
            ?? c.ratedWatts.map { "\($0) W*" } ?? "—"

        if charging {
            // 右上電池、右下系統，來源端的兩條流帶相接。
            let share = max(0.28, min(0.65, c.batteryWatts / max(0.1, c.batteryWatts + (c.systemWatts ?? 0))))
            let split = h * CGFloat(share)
            let sourceSplit = 12 + (h - 24) * CGFloat(share)
            node(CGRect(x: 0, y: 12, width: sourceWidth, height: h - 24),
                 symbol: "bolt.fill", value: adapterText, bolt: true)
            node(CGRect(x: sinkX, y: 0, width: 44, height: split - 4), symbol: "battery.100percent.bolt")
            node(CGRect(x: sinkX, y: split + 10, width: 44, height: h - split - 10), symbol: "laptopcomputer")
            ribbon(x1: x1, x2: x2, sourceTop: 12, sourceBottom: sourceSplit,
                   sinkTop: 0, sinkBottom: split - 4, value: Format.watts(max(0, c.batteryWatts)), watts: max(0, c.batteryWatts), active: active)
            ribbon(x1: x1, x2: x2, sourceTop: sourceSplit, sourceBottom: h - 12,
                   sinkTop: split + 10, sinkBottom: h, value: Format.watts(c.systemWatts), watts: c.systemWatts, active: active)
        } else if mixed {
            let split = h / 2
            node(CGRect(x: 0, y: 0, width: sourceWidth, height: split - 5),
                 symbol: "bolt.fill", value: adapterText, bolt: true)
            node(CGRect(x: 0, y: split + 5, width: sourceWidth, height: split - 5),
                 symbol: "battery.75percent", value: Format.watts(max(0, -c.batteryWatts)))
            node(CGRect(x: sinkX, y: 12, width: 44, height: h - 24), symbol: "laptopcomputer")
            let share = max(0.25, min(0.75, abs(c.batteryWatts) / max(0.1, c.systemWatts ?? 0)))
            let join = h - 12 - (h - 24) * CGFloat(share)
            ribbon(x1: x1, x2: x2, sourceTop: 0, sourceBottom: split - 5,
                   sinkTop: 12, sinkBottom: join, value: Format.watts(c.adapterWatts), watts: c.adapterWatts, active: true)
            ribbon(x1: x1, x2: x2, sourceTop: split + 5, sourceBottom: h,
                   sinkTop: join, sinkBottom: h - 12, value: Format.watts(max(0, -c.batteryWatts)), watts: max(0, -c.batteryWatts), active: true)
        } else {
            // 單一條流帶：上下不留邊，圖的上緣才不會離標題一截空白
            let rect = CGRect(x: 0, y: 0, width: sourceWidth, height: h)
            node(rect, symbol: c.connected ? "bolt.fill" : "battery.75percent",
                 value: c.connected ? adapterText : nil, bolt: c.connected)
            node(CGRect(x: sinkX, y: 0, width: 44, height: h), symbol: "laptopcomputer")
            ribbon(x1: x1, x2: x2, sourceTop: 0, sourceBottom: h,
                   sinkTop: 0, sinkBottom: h, value: Format.watts(c.systemWatts), watts: c.systemWatts, active: active)
        }
        flows.end()
        CATransaction.commit()
    }

    private var surface: NSColor {
        configuration?.dark == true ? NSColor(white: 1, alpha: 0.065) : NSColor(white: 0, alpha: 0.055)
    }
    private var ink: NSColor {
        configuration?.dark == true ? NSColor(white: 0.95, alpha: 1) : NSColor(white: 0.24, alpha: 1)
    }

    private func node(_ rect: CGRect, symbol: String, value: String? = nil, bolt: Bool = false) {
        let shape = CAShapeLayer()
        let outline = CGMutablePath()
        outline.addRoundedRect(in: rect, cornerWidth: 13, cornerHeight: 13)
        // 接流帶的一側為直角，外側保留大圓角。
        outline.addRect(CGRect(x: rect.minX == 0 ? rect.midX : rect.minX,
                               y: rect.minY, width: rect.width / 2, height: rect.height))
        shape.path = outline
        shape.fillColor = surface.cgColor
        layer?.addSublayer(shape)
        let iconSize: CGFloat = bolt ? 20 : 21
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: iconSize, weight: .regular))?
            .withSymbolConfiguration(.init(paletteColors: [bolt ? .systemYellow : ink]))
        if let image, let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            let icon = CALayer()
            icon.contents = cgImage
            icon.contentsGravity = .resizeAspect
            icon.frame = CGRect(x: rect.midX - 13, y: rect.midY - (value == nil ? 13 : 22), width: 26, height: 26)
            layer?.addSublayer(icon)
        }
        if let value {
            text(value, rect: CGRect(x: rect.minX + 1, y: rect.midY + 6, width: rect.width - 2, height: 18), size: 10.5, weight: .medium)
        }
    }

    private func ribbon(x1: CGFloat, x2: CGFloat, sourceTop: CGFloat, sourceBottom: CGFloat,
                        sinkTop: CGFloat, sinkBottom: CGFloat, value: String, watts: Double?, active: Bool) {
        let length = x2 - x1
        let centerY = (sourceTop + sourceBottom + sinkTop + sinkBottom) / 4
        guard let watts, watts.isFinite, watts > 0 else {
            text(value, rect: CGRect(x: x1 + 4, y: centerY - 9, width: length - 8, height: 20), size: 12.5, weight: .semibold)
            branchIndex += 1
            return
        }
        let path = CGMutablePath()
        path.move(to: CGPoint(x: x1, y: sourceTop))
        path.addCurve(to: CGPoint(x: x2, y: sinkTop),
                      control1: CGPoint(x: x1 + length * 0.5, y: sourceTop),
                      control2: CGPoint(x: x2 - length * 0.5, y: sinkTop))
        path.addLine(to: CGPoint(x: x2, y: sinkBottom))
        path.addCurve(to: CGPoint(x: x1, y: sourceBottom),
                      control1: CGPoint(x: x2 - length * 0.5, y: sinkBottom),
                      control2: CGPoint(x: x1 + length * 0.5, y: sourceBottom))
        path.closeSubpath()
        let base = CAShapeLayer()
        base.path = path
        base.fillColor = surface.cgColor
        layer?.addSublayer(base)
        flows.update(id: "flow-\(branchIndex)", path: path, bounds: bounds,
                     animated: active && configuration?.animated == true,
                     dark: configuration?.dark == true, startX: x1, endX: x2)
        branchIndex += 1
        text(value, rect: CGRect(x: x1 + 4, y: centerY - 9, width: length - 8, height: 20), size: 12.5, weight: .semibold)
    }

    private func text(_ value: String, rect: CGRect, size: CGFloat, weight: NSFont.Weight) {
        let label = CATextLayer()
        label.contentsScale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        label.frame = rect
        label.alignmentMode = .center
        label.string = NSAttributedString(string: value, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight),
            .foregroundColor: ink,
        ])
        layer?.addSublayer(label)
    }
}
