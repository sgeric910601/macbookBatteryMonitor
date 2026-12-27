import AppKit
import SwiftUI

/// 捲動方向的兩個開關（滑鼠、觸控板），各附一個小動畫：滾輪或手指往上、往下時，畫面實際往哪邊捲
struct ScrollDirectionTiles: View {
    @Binding var reverseMouse: Bool
    @Binding var reverseTrackpad: Bool
    @State var systemNatural = ScrollDirectionTiles.readSystemNatural()

    var body: some View {
        HStack(spacing: 8) {
            ScrollDirectionTile(title: String(localized: "滑鼠滾輪反向"), device: .mouse, systemNatural: systemNatural, isOn: $reverseMouse)
            ScrollDirectionTile(title: String(localized: "觸控板反向"), device: .trackpad, systemNatural: systemNatural, isOn: $reverseTrackpad)
        }
        // 到系統設定改了「自然捲動」再回來：重讀一次
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            systemNatural = Self.readSystemNatural()
        }
    }

    /// 全系統共用的設定值，App 自己的 UserDefaults 就讀得到；只讀不寫
    static func readSystemNatural() -> Bool {
        ScrollPreview.systemNatural(stored: UserDefaults.standard.object(forKey: "com.apple.swipescrolldirection"))
    }
}

struct ScrollDirectionTile: View {
    let title: String
    let device: ScrollPreviewGraphic.Device
    let systemNatural: Bool
    @Binding var isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var activeState

    private var follows: Bool { ScrollPreview.contentFollowsInput(systemNatural: systemNatural, reversed: isOn) }
    private var summary: String {
        follows ? String(localized: "往上滾，內容往上移") : String(localized: "往上滾，內容往下移")
    }

    var body: some View {
        Button { isOn.toggle() } label: {
            VStack(spacing: 6) {
                // 設定視窗不在最前面（或已經關掉）時停住，不在背景耗電
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || activeState == .inactive)) { timeline in
                    ScrollPreviewGraphic(device: device,
                                         frame: reduceMotion ? ScrollPreview.still(follows: follows)
                                             : ScrollPreview.frame(at: timeline.date.timeIntervalSinceReferenceDate, follows: follows),
                                         tint: isOn ? V2Theme.on : Color.secondary)
                }
                .frame(width: ScrollPreviewGraphic.size.width, height: ScrollPreviewGraphic.size.height)
                Text(title).font(.caption).foregroundStyle(isOn ? .primary : .secondary)
                Text(summary).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(V2TileBackground(selected: isOn))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "開啟" : "關閉")
        .accessibilityHint(summary)
        .accessibilityAddTraits(.isToggle)
    }
}

/// 左邊是滑鼠或觸控板，右邊是畫面；各自旁邊的箭頭是正在動的方向
struct ScrollPreviewGraphic: View {
    enum Device { case mouse, trackpad }

    static let size = CGSize(width: 148, height: 60)

    let device: Device
    let frame: ScrollPreview.Frame
    let tint: Color

    var body: some View {
        Canvas { context, _ in
            switch device {
            case .mouse: drawMouse(context)
            case .trackpad: drawTrackpad(context)
            }
            drawArrow(context, x: 69, direction: frame.inputDirection)
            drawPage(context)
            drawArrow(context, x: 140, direction: frame.contentDirection)
        }
    }

    // 先換成 CGFloat 再算座標：混用 Double 時編譯器要花很久判斷型別
    private var input: CGFloat { CGFloat(frame.input) }
    private var content: CGFloat { CGFloat(frame.content) }

    private func outline(_ context: GraphicsContext, _ path: Path) {
        context.stroke(path, with: .color(tint), lineWidth: 1.5)
    }

    private func drawMouse(_ context: GraphicsContext) {
        outline(context, Path(roundedRect: CGRect(x: 14, y: 5, width: 32, height: 50), cornerRadius: 16))
        let slot = Path(roundedRect: CGRect(x: 25, y: 12, width: 10, height: 20), cornerRadius: 5)
        context.drawLayer { layer in
            layer.clip(to: slot)
            // 滾輪上的刻痕跟著轉
            for index in -4...4 {
                let y: CGFloat = 21 + CGFloat(index) * 5 + input * 10
                layer.fill(Path(CGRect(x: 25, y: y, width: 10, height: 2)), with: .color(tint))
            }
        }
        context.stroke(slot, with: .color(tint), lineWidth: 1)
    }

    private func drawTrackpad(_ context: GraphicsContext) {
        outline(context, Path(roundedRect: CGRect(x: 4, y: 9, width: 52, height: 42), cornerRadius: 7))
        // 兩指一起上下
        let top: CGFloat = 25.5 + input * 11
        for left: CGFloat in [18.5, 32.5] {
            context.fill(Path(ellipseIn: CGRect(x: left, y: top, width: 9, height: 9)), with: .color(tint))
        }
    }

    private func drawPage(_ context: GraphicsContext) {
        let page = Path(roundedRect: CGRect(x: 82, y: 4, width: 48, height: 52), cornerRadius: 6)
        let widths: [CGFloat] = [30, 22, 34, 26]
        context.drawLayer { layer in
            layer.clip(to: page)
            for index in -5...5 {
                let y: CGFloat = 30 + CGFloat(index) * 8 + content * 13
                // 中間那一行比較粗、比較明顯，看得出內容往哪邊移
                let marked = index == 0
                let width: CGFloat = marked ? 34 : widths[abs(index) % 4]
                let height: CGFloat = marked ? 5 : 2
                let line = Path(roundedRect: CGRect(x: 89, y: y - height / 2, width: width, height: height), cornerRadius: height / 2)
                layer.fill(line, with: .color(marked ? tint : tint.opacity(0.45)))
            }
        }
        outline(context, page)
    }

    private func drawArrow(_ context: GraphicsContext, x: CGFloat, direction: ScrollPreview.Direction?) {
        guard let direction else { return }
        let tip: CGFloat = direction == .up ? -9 : 9
        var path = Path()
        path.move(to: CGPoint(x: x, y: 30 - tip))
        path.addLine(to: CGPoint(x: x, y: 30 + tip))
        path.move(to: CGPoint(x: x - 4, y: 30 + tip * 0.5))
        path.addLine(to: CGPoint(x: x, y: 30 + tip))
        path.addLine(to: CGPoint(x: x + 4, y: 30 + tip * 0.5))
        context.stroke(path, with: .color(tint), style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
    }
}
