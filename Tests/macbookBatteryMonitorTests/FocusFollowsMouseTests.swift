import Foundation

struct FocusFollowsMouseTests {
    private func window(_ id: UInt32, pid: Int32 = 1, layer: Int = 0, alpha: Double = 1, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> FocusFollowsMouse.Window {
        FocusFollowsMouse.Window(id: id, pid: pid, layer: layer, alpha: alpha, frame: CGRect(x: x, y: y, width: w, height: h))
    }

    /// 有意移動、停下來、沒在打字也沒按著什麼，才看指標下的視窗
    func testInputState() {
        func look(travel: CGFloat = 300, moving: Double = 0.4, key: Double = 10, button: Bool = false, modifier: Bool = false) -> Bool {
            FocusFollowsMouse.shouldLook(.init(travel: travel, sinceMoveStarted: moving, sinceKeyDown: key, mouseButtonDown: button, modifierDown: modifier))
        }
        XCTAssertTrue(look())
        // 打完字馬上移過去：按鍵在移動之前，照切
        XCTAssertTrue(look(moving: 0.4, key: 0.5))
        // 移動開始後又打字：不切
        XCTAssertTrue(!look(moving: 0.4, key: 0.1))
        XCTAssertTrue(!look(travel: 5))
        XCTAssertTrue(!look(button: true))
        XCTAssertTrue(!look(modifier: true))
    }

    /// 左右分割與另一個螢幕：不管哪一個在前面，兩邊都切得過去；一點點重疊不算蓋住
    func testSideBySide() {
        let left = window(1, 0, 40, 900, 1000), right = window(2, pid: 2, 880, 40, 900, 1000), external = window(3, pid: 3, 1800, -200, 1920, 1080)
        for id in [UInt32(1), 2, 3] {
            XCTAssertEqual(FocusFollowsMouse.target(hit: id, windows: [left, right, external])?.id, id)
            XCTAssertEqual(FocusFollowsMouse.target(hit: id, windows: [external, right, left])?.id, id)
        }
    }

    /// 被蓋住的視窗不切；看不見的視窗與浮動面板不算蓋住
    func testCovered() {
        let back = window(1, 0, 0, 1000, 800), front = window(2, pid: 2, 500, 100, 1000, 800)
        XCTAssertTrue(FocusFollowsMouse.target(hit: 1, windows: [front, back]) == nil)
        XCTAssertEqual(FocusFollowsMouse.target(hit: 2, windows: [front, back])?.id, 2)
        XCTAssertEqual(FocusFollowsMouse.target(hit: 1, windows: [window(2, pid: 2, alpha: 0, 500, 100, 1000, 800), back])?.id, 1)
        XCTAssertEqual(FocusFollowsMouse.target(hit: 1, windows: [window(2, pid: 2, layer: 3, 500, 100, 300, 300), back])?.id, 1)
    }

    /// 全螢幕時獨立的工具列算視窗的一部分；同一個 App 疊在上面的小視窗、別的 App 的長條視窗不算
    func testAttachedToolbar() {
        let main = window(1, 0, 0, 1800, 1100)
        XCTAssertEqual(FocusFollowsMouse.target(hit: 1, windows: [window(2, 0, 0, 1800, 90), main])?.id, 1)
        XCTAssertTrue(FocusFollowsMouse.target(hit: 1, windows: [window(2, 200, 200, 600, 400), main]) == nil)
        XCTAssertTrue(FocusFollowsMouse.target(hit: 1, windows: [window(2, pid: 2, 0, 0, 1800, 90), main]) == nil)
    }

    /// 桌面、Dock、選單列不是一般視窗；有選單開著時整個不切
    func testOtherLayers() {
        let main = window(1, 0, 0, 900, 900)
        XCTAssertTrue(FocusFollowsMouse.target(hit: 5, windows: [main, window(5, layer: -2_147_483_603, 0, 0, 1800, 1100)]) == nil)
        XCTAssertTrue(FocusFollowsMouse.target(hit: 5, windows: [window(5, layer: 20, 0, 1000, 1800, 100), main]) == nil)
        XCTAssertTrue(FocusFollowsMouse.target(hit: 1, windows: [window(5, layer: 101, 1000, 0, 200, 300), main]) == nil)
        XCTAssertTrue(FocusFollowsMouse.target(hit: 9, windows: [main]) == nil)
    }

    /// 已經是作用中不重複切；同一個 App 正開著對話框時不動；問不到狀態時照切
    func testShouldFocus() {
        func focus(_ frontmost: Bool?, _ window: UInt32?, _ standard: Bool?) -> Bool {
            FocusFollowsMouse.shouldFocus(target: 7, frontmost: frontmost, focusedWindow: window, focusedIsStandard: standard)
        }
        XCTAssertTrue(!focus(true, 7, true))
        XCTAssertTrue(focus(true, 8, true))
        XCTAssertTrue(!focus(true, 8, false))
        XCTAssertTrue(focus(false, 7, true))
        XCTAssertTrue(focus(false, 8, false))
        XCTAssertTrue(focus(nil, nil, nil))
        XCTAssertTrue(focus(true, nil, nil))
    }
}
