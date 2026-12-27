import AppKit
import ApplicationServices
import OSLog

/// 焦點跟著滑鼠（判斷在 FocusFollowsMouse）。只監聽滑鼠移動（listenOnly），不攔截；不監聽按鍵，只向系統問「離上次按鍵幾秒」。
/// 每次移動只記下時間與位置，停下來才看指標下是哪個視窗。需要「輔助使用」權限
@MainActor
final class FocusFollowsMouseController {
    static let shared = FocusFollowsMouseController()
    nonisolated static let log = Logger(subsystem: "com.kuan.batterymonitor", category: "focusFollowsMouse")

    /// 權限被撤銷或系統讓監聽失效時也會反映出來
    var isRunning: Bool { port.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false }
    private var port: CFMachPort?
    private var watchdog: Timer?

    /// 這次移動：開始與最後一次移動的時間；停下來處理完就清掉
    private var move: (started: CFTimeInterval, last: CFTimeInterval)?
    /// 上次停的地方
    private var origin = CGPoint.zero
    /// 每次移動加一：在背景問 App 的期間指標又動了，就不切
    private var generation = 0

    /// 問 App 與切換視窗都在這裡：沒有回應的 App 不會卡住主執行緒
    private let queue = DispatchQueue(label: "com.kuan.batterymonitor.focusFollowsMouse", qos: .userInteractive)

    @discardableResult
    func apply(enabled: Bool) -> Bool {
        guard enabled else {
            stop()
            return true
        }
        // 權限被收回：停掉；重新允許後 AppDelegate 的定時檢查會再呼叫這裡重新開始
        guard AXIsProcessTrusted() else {
            stop()
            return false
        }
        if let port, !CFMachPortIsValid(port) { stop() }
        guard port == nil else { return isRunning }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                           eventsOfInterest: 1 << CGEventType.mouseMoved.rawValue,
                                           callback: focusFollowsMouseCallback, userInfo: nil) else { return false }
        // 監聽剛好被作廢時建不出來源
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) as CFRunLoopSource? else {
            CFMachPortInvalidate(port)
            return false
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port
        origin = CGEvent(source: nil)?.location ?? .zero
        watchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { FocusFollowsMouseController.shared.keepAlive() }
        }
        // 各功能的 5 秒檢查容許晚 1 秒：系統可以把它們併成同一次喚醒
        watchdog?.tolerance = 1
        Self.log.notice("開始監聽滑鼠移動")
        return true
    }

    /// 系統暫停監聽時重新打開；失效（例如權限被撤銷又給回）時重建
    private func keepAlive() {
        guard let port else { return }
        if !AXIsProcessTrusted() {
            stop()
        } else if !CFMachPortIsValid(port) {
            stop()
            apply(enabled: true)
        } else if !CGEvent.tapIsEnabled(tap: port) {
            CGEvent.tapEnable(tap: port, enable: true)
        }
    }

    private func stop() {
        watchdog?.invalidate()
        watchdog = nil
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        port = nil
        move = nil
        generation += 1
    }

    fileprivate func reenable() {
        if let port, AXIsProcessTrusted() { CGEvent.tapEnable(tap: port, enable: true) }
    }

    // MARK: - 移動與停下

    fileprivate func moved() {
        guard port != nil else { return }
        generation += 1
        let now = CACurrentMediaTime()
        if let move {
            self.move = (move.started, now)
        } else {
            move = (now, now)
            checkSettled(after: FocusFollowsMouse.settle)
        }
    }

    /// 一次移動只排一個檢查：時間到了還在動就再等，不用每個移動事件都建計時器
    private func checkSettled(after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            MainActor.assumeIsolated {
                let controller = FocusFollowsMouseController.shared
                guard let move = controller.move else { return }
                let left = FocusFollowsMouse.settle - (CACurrentMediaTime() - move.last)
                if left > 0.005 { return controller.checkSettled(after: left) }
                controller.move = nil
                controller.settled(started: move.started)
            }
        }
    }

    private func settled(started: CFTimeInterval) {
        guard let location = CGEvent(source: nil)?.location else { return }
        let input = FocusFollowsMouse.Input(
            travel: hypot(location.x - origin.x, location.y - origin.y),
            sinceMoveStarted: CACurrentMediaTime() - started,
            sinceKeyDown: Self.secondsSinceKeyDown(),
            mouseButtonDown: NSEvent.pressedMouseButtons != 0,
            modifierDown: !NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty)
        // 距離不夠時不更新起點：慢慢移過去，累積夠遠一樣算
        guard input.travel >= FocusFollowsMouse.minimumTravel else { return }
        origin = location
        guard FocusFollowsMouse.shouldLook(input), let window = Self.window(under: location) else { return }
        if window.pid == getpid() { return focusOwn(window.id) }
        guard NSRunningApplication(processIdentifier: window.pid)?.activationPolicy == .regular else { return }
        let request = generation, asked = CACurrentMediaTime()
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        queue.async {
            guard let element = Self.elementToFocus(window, frontmost: frontmost) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    let controller = FocusFollowsMouseController.shared
                    // 問 App 的期間指標又動了、按了滑鼠或按鍵、或功能關掉了：不切
                    guard controller.generation == request, NSEvent.pressedMouseButtons == 0,
                          Self.secondsSinceKeyDown() > CACurrentMediaTime() - asked else { return }
                    controller.queue.async { Self.focus(element, window: window) }
                }
            }
        }
    }

    private static func secondsSinceKeyDown() -> Double {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
    }

    // MARK: - 指標下的視窗

    /// 點下去會點到的視窗（公開 API，會略過不收滑鼠的透明視窗），再用畫面上的視窗清單判斷可不可以切
    private static func window(under location: CGPoint) -> FocusFollowsMouse.Window? {
        guard let primary = NSScreen.screens.first else { return nil }
        // 左上角為原點換成 AppKit 的左下角為原點
        let number = NSWindow.windowNumber(at: NSPoint(x: location.x, y: primary.frame.height - location.y), belowWindowWithWindowNumber: 0)
        guard number > 0 else { return nil }
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let windows = list.compactMap { info -> FocusFollowsMouse.Window? in
            guard let id = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let pid = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return FocusFollowsMouse.Window(id: id, pid: pid, layer: (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0,
                                            alpha: (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1, frame: frame)
        }
        return FocusFollowsMouse.target(hit: UInt32(number), windows: windows)
    }

    // MARK: - 切換

    /// 本 App 自己的視窗（例如設定）：不經過「輔助使用」，直接用 AppKit
    private func focusOwn(_ id: UInt32) {
        guard let window = NSApp.windows.first(where: { $0.windowNumber == Int(id) }), window.canBecomeKey, !window.isKeyWindow else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// 要切過去的視窗物件；已經是作用中、不該切、或 App 沒有回應時為 nil。在 queue 上呼叫
    private nonisolated static func elementToFocus(_ window: FocusFollowsMouse.Window, frontmost: pid_t?) -> AXUIElement? {
        // 鍵盤焦點在最前面 App 以外的地方（例如 Spotlight 這類浮動輸入框）：搶走焦點會把它關掉
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.2)
        var focusedApp: AnyObject?
        if let frontmost, AXUIElementCopyAttributeValue(system, kAXFocusedApplicationAttribute as CFString, &focusedApp) == .success,
           let focusedApp, CFGetTypeID(focusedApp) == AXUIElementGetTypeID() {
            var pid: pid_t = 0
            if AXUIElementGetPid(focusedApp as! AXUIElement, &pid) == .success, pid != frontmost { return nil }
        }
        let state = AX.focusState(of: window.pid)
        guard FocusFollowsMouse.shouldFocus(target: window.id, frontmost: state.frontmost, focusedWindow: state.window,
                                            focusedIsStandard: state.isStandard) else { return nil }
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.2)
        // 不在 App 視窗清單裡的（彈出框、提示、獨立的工具列）不切
        guard let element = AX.array(app, kAXWindowsAttribute).first(where: { AX.windowID(of: $0) == window.id }) else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.2)
        return AX.string(element, kAXSubroleAttribute) == kAXStandardWindowSubrole ? element : nil
    }

    /// 只把這個視窗帶到前面，不帶上同一個 App 的其他視窗（它們可能蓋住別的視窗）。在 queue 上呼叫
    private nonisolated static func focus(_ element: AXUIElement, window: FocusFollowsMouse.Window) {
        if AX.focusState(of: window.pid).frontmost != true, !SkyLight.focus(windowID: window.id, pid: window.pid) {
            // 私有函式不能用時退回一般的啟用
            let app = AXUIElementCreateApplication(window.pid)
            AXUIElementSetMessagingTimeout(app, 0.2)
            AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
        }
        AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
        AXUIElementPerformAction(element, kAXRaiseAction as CFString)
        log.debug("焦點跟著滑鼠：切到視窗 \(window.id)")
    }
}

private func focusFollowsMouseCallback(proxy _: CGEventTapProxy, type: CGEventType, event: CGEvent, userInfo _: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    MainActor.assumeIsolated {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            FocusFollowsMouseController.shared.reenable()
        } else {
            FocusFollowsMouseController.shared.moved()
        }
    }
    return Unmanaged.passUnretained(event)
}
