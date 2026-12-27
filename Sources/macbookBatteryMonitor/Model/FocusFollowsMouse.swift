import CoreGraphics

/// 焦點跟著滑鼠：指標移到另一個視窗並停下來，那個視窗就成為作用中，不用先點一下。
/// 只切到沒被蓋住的視窗（左右分割的兩半、另一個螢幕上的視窗），切過去時畫面上的前後順序看起來不變。
/// 座標是左上角為原點的全域座標。只做判斷，監聽滑鼠與切換在 FocusFollowsMouseController
enum FocusFollowsMouse {
    /// 指標停下這麼久才算停在視窗上；只是經過的視窗不切
    static let settle: Double = 0.15
    /// 離上次停的地方至少這麼遠才算有意移動；手碰到觸控板的小晃動不切
    static let minimumTravel: CGFloat = 24
    /// 前面的視窗蓋到目標的寬和高都超過這麼多才算蓋住：並排的視窗常有一點點重疊
    static let overlapTolerance: CGFloat = 40
    /// 同一個 App 疊在目標裡、不高於這個高度的視窗當成目標的一部分（例如全螢幕時獨立成一個視窗的工具列）
    static let attachedHeight: CGFloat = 120
    /// 選單與彈出式選單的視窗層級（kCGPopUpMenuWindowLevel）
    static let menuLayer = 101

    struct Window: Equatable {
        var id: UInt32
        var pid: Int32
        var layer: Int
        var alpha: Double
        var frame: CGRect
    }

    /// 停下來那一刻的輸入狀態
    struct Input: Equatable {
        /// 離上次停的地方多遠
        var travel: CGFloat
        /// 這次移動從開始到現在幾秒
        var sinceMoveStarted: Double
        /// 離上次按下按鍵幾秒
        var sinceKeyDown: Double
        var mouseButtonDown: Bool
        var modifierDown: Bool
    }

    /// 要不要看指標下的視窗。移動開始之後又按過鍵：使用者還在原本的視窗打字，不搶焦點（也不會打斷正在組的注音）。
    /// 按著滑鼠鍵（拖曳）或修飾鍵（快捷鍵、視窗切換）時也不切
    static func shouldLook(_ input: Input) -> Bool {
        input.travel >= minimumTravel && !input.mouseButtonDown && !input.modifierDown && input.sinceKeyDown > input.sinceMoveStarted
    }

    /// 指標下的視窗 hit 可不可以切過去；windows 是畫面上的視窗，由前到後。
    /// 不是一般視窗（桌面、Dock、選單列、浮動面板）、有選單開著、或被別的視窗蓋住時回傳 nil
    static func target(hit: UInt32, windows: [Window]) -> Window? {
        guard !windows.contains(where: { $0.layer == menuLayer && $0.alpha > 0 }),
              let index = windows.firstIndex(where: { $0.id == hit }), windows[index].layer == 0 else { return nil }
        let window = windows[index]
        return windows[..<index].contains { covers($0, window) } ? nil : window
    }

    private static func covers(_ front: Window, _ window: Window) -> Bool {
        guard front.layer == 0, front.alpha > 0 else { return false }
        if front.pid == window.pid, front.frame.height <= attachedHeight, window.frame.contains(front.frame) { return false }
        let overlap = front.frame.intersection(window.frame)
        return !overlap.isNull && overlap.width > overlapTolerance && overlap.height > overlapTolerance
    }

    /// 要不要切：已經是作用中就不動。同一個 App 的焦點在對話框、面板之類不是一般視窗的地方時也不動，免得把它關掉或蓋住。
    /// frontmost、focusedWindow、focusedIsStandard 是目標那個 App 的狀態，問不到為 nil
    static func shouldFocus(target: UInt32, frontmost: Bool?, focusedWindow: UInt32?, focusedIsStandard: Bool?) -> Bool {
        guard frontmost == true else { return true }
        return focusedWindow != target && focusedIsStandard != false
    }
}
