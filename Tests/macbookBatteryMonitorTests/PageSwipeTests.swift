import Foundation

struct PageSwipeTests {
    /// 內容往左捲夠遠換下一頁，往右換上一頁；一次手勢只換一頁
    func testOneStepPerGesture() {
        var swipe = PageSwipe()
        XCTAssertNil(swipe.handle(.began, dx: -10, dy: 0))
        XCTAssertNil(swipe.handle(.changed, dx: -20, dy: 1))
        XCTAssertEqual(swipe.handle(.changed, dx: -15, dy: 0), 1)
        XCTAssertNil(swipe.handle(.changed, dx: -100, dy: 0))
        XCTAssertNil(swipe.handle(.ended, dx: 0, dy: 0))
        XCTAssertNil(swipe.handle(.began, dx: 30, dy: 0))
        XCTAssertEqual(swipe.handle(.changed, dx: 15, dy: 0), -1)
    }

    /// 上下捲動（垂直比水平多）不換頁
    func testVerticalScrollDoesNotSwitch() {
        var swipe = PageSwipe()
        XCTAssertNil(swipe.handle(.began, dx: 5, dy: 20))
        XCTAssertNil(swipe.handle(.changed, dx: 40, dy: 60))
        XCTAssertNil(swipe.handle(.changed, dx: 0, dy: 30))
    }
}
