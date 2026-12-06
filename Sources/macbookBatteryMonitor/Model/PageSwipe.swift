import Foundation

/// 觸控板雙指（或 Magic Mouse）左右滑動換頁：一次手勢最多換一頁，水平移動夠遠、而且明顯比垂直多才算（上下捲動不會誤觸）
struct PageSwipe {
    enum Phase { case began, changed, ended }

    /// 內容要水平捲動多少點才換頁
    static let threshold: Double = 40

    private var dx = 0.0
    private var dy = 0.0
    private var fired = false

    /// dx、dy：收到的捲動量（內容往右、往下為正），所以換頁方向和這台 Mac 左右捲動內容的方向一致
    /// （跟著系統的「自然捲動」設定）。回傳 +1 下一頁（內容往左）、-1 上一頁，nil 不換頁
    mutating func handle(_ phase: Phase, dx deltaX: Double, dy deltaY: Double) -> Int? {
        switch phase {
        case .began:
            self = PageSwipe()
            dx = deltaX
            dy = deltaY
        case .changed:
            dx += deltaX
            dy += deltaY
        case .ended:
            self = PageSwipe()
            return nil
        }
        guard !fired, abs(dx) >= Self.threshold, abs(dx) > abs(dy) * 1.5 else { return nil }
        fired = true
        return dx < 0 ? 1 : -1
    }
}
