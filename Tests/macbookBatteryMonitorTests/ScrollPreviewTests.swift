import Foundation

struct ScrollPreviewTests {
    /// 「反向」是把系統的方向反過來：自然捲動開著時反向＝傳統方向，關著時反向＝自然捲動
    func testReverseIsRelativeToSystem() {
        XCTAssertTrue(ScrollPreview.contentFollowsInput(systemNatural: true, reversed: false))
        XCTAssertTrue(!ScrollPreview.contentFollowsInput(systemNatural: true, reversed: true))
        XCTAssertTrue(!ScrollPreview.contentFollowsInput(systemNatural: false, reversed: false))
        XCTAssertTrue(ScrollPreview.contentFollowsInput(systemNatural: false, reversed: true))
        // 沒存過是系統預設的開
        XCTAssertTrue(ScrollPreview.systemNatural(stored: nil))
        XCTAssertTrue(!ScrollPreview.systemNatural(stored: false))
    }

    /// 箭頭和實際移動的方向一致；同方向時內容跟著手指，反方向時相反
    func testDirections() {
        for follows in [true, false] {
            for step in 0..<400 {
                let time = Double(step) / 100
                let now = ScrollPreview.frame(at: time, follows: follows), next = ScrollPreview.frame(at: time + 0.001, follows: follows)
                XCTAssertEqual(now.content, follows ? now.input : -now.input)
                XCTAssertTrue(abs(now.input) <= 1)
                guard now.inputDirection == next.inputDirection else { continue }
                XCTAssertTrue(matches(now.inputDirection, next.input - now.input))
                XCTAssertTrue(matches(now.contentDirection, next.content - now.content))
            }
        }
        XCTAssertEqual(ScrollPreview.still(follows: true).contentDirection, .up)
        XCTAssertEqual(ScrollPreview.still(follows: false).contentDirection, .down)
    }

    /// 一輪接一輪、階段交界都不會跳動
    func testLoopsSmoothly() {
        for step in 0..<1000 {
            let time = Double(step) / 100
            let jump = ScrollPreview.frame(at: time + 0.01, follows: true).input - ScrollPreview.frame(at: time, follows: true).input
            XCTAssertTrue(abs(jump) < 0.03)
        }
    }

    private func matches(_ direction: ScrollPreview.Direction?, _ change: Double) -> Bool {
        switch direction {
        case .up: return change <= 0
        case .down: return change >= 0
        case nil: return change == 0
        }
    }
}
