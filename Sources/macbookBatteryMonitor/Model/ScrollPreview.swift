import Foundation

/// 捲動方向設定的示範動畫：滾輪（或手指）往上、往下時，畫面內容實際往哪邊移。只算位置，畫圖在 ScrollDirectionTiles。
/// 位置都是 -1（最上面）到 1（最下面）
enum ScrollPreview {
    enum Direction: Equatable { case up, down }

    struct Frame: Equatable {
        /// 滾輪或手指的位置
        var input: Double
        /// 畫面內容的位置
        var content: Double
        /// 滾輪或手指正往哪邊動；停著時為 nil
        var inputDirection: Direction?
        var contentDirection: Direction?
    }

    /// 移一次、停一次各幾秒；一輪是往上、停、往下、停
    static let stroke = 1.2, rest = 0.8
    static var period: Double { 2 * (stroke + rest) }

    /// 內容跟著手指同方向移（自然捲動）還是反方向。「反向」是把系統目前的方向反過來，所以要和系統設定一起看
    static func contentFollowsInput(systemNatural: Bool, reversed: Bool) -> Bool { systemNatural != reversed }

    static func frame(at time: Double, follows: Bool) -> Frame {
        let phase = (time.truncatingRemainder(dividingBy: period) + period).truncatingRemainder(dividingBy: period)
        switch phase {
        case ..<stroke: return frame(input: 1 - 2 * eased(phase / stroke), direction: .up, follows: follows)
        case ..<(stroke + rest): return frame(input: -1, direction: nil, follows: follows)
        case ..<(2 * stroke + rest): return frame(input: -1 + 2 * eased((phase - stroke - rest) / stroke), direction: .down, follows: follows)
        default: return frame(input: 1, direction: nil, follows: follows)
        }
    }

    /// 開啟「減少動態效果」時顯示的靜止畫面：正往上滾
    static func still(follows: Bool) -> Frame { frame(input: -0.5, direction: .up, follows: follows) }

    private static func frame(input: Double, direction: Direction?, follows: Bool) -> Frame {
        let opposite: Direction? = direction.map { $0 == .up ? .down : .up }
        return Frame(input: input, content: follows ? input : -input, inputDirection: direction, contentDirection: follows ? direction : opposite)
    }

    /// 先慢後快再慢
    private static func eased(_ x: Double) -> Double { x * x * (3 - 2 * x) }

    /// 系統設定的「自然捲動」；從沒改過時沒有這個值，系統預設是開
    static func systemNatural(stored: Any?) -> Bool { stored as? Bool ?? true }
}
