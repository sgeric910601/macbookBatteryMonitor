import AppKit
import IOKit.ps
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let store = BatteryStore()
    private let settings = AppSettings.shared
    private let ui = PanelState()
    /// CPU／GPU、記憶體、磁碟、網路模組
    private let monitors = ModuleCoordinator()
    private lazy var desktopPet = DesktopPetController(store: store, settings: settings)
    /// 獨立的設定視窗
    private lazy var settingsWindow = SettingsWindowController(store: store, settings: settings, ui: ui)
    /// 合併顯示時，點選單列的圖示在下方展開的第二條狀態列
    private lazy var strip: MenuBarStrip = {
        let strip = MenuBarStrip(monitors: monitors, mergedButton: { [weak self] in self?.statusItem?.button })
        strip.openBattery = { [weak self] view in self?.showPopover(page: .main, anchor: view, behavior: .applicationDefined) }
        strip.closeBattery = { [weak self] in self?.popover?.closeNow() }
        strip.batteryShown = { [weak self] in self?.popover?.isShown == true }
        strip.batteryWindow = { [weak self] in self?.popover?.contentViewController?.view.window }
        return strip
    }()

    /// 合併顯示而且有開系統監控時，點選單列的圖示是展開第二條狀態列
    private var combinedMenuBar: Bool { settings.menuBarCombined && !monitors.enabledKinds.isEmpty }
    private var statusItem: NSStatusItem!
    /// 每次打開都建立新的，關閉後整個釋放（連同視窗和 SwiftUI 畫面）
    private var popover: NSPopover?
    /// 面板開著時監聽面板外的點擊。系統的 .transient 有時不會收起面板，這是第二道保險
    private var outsideClickMonitors: [Any] = []
    private var refreshTimer: Timer?
    /// 等使用者允許「輔助使用」：允許了就開始分開設定捲動方向
    private var scrollTrustTimer: Timer?
    private var quitGuardTrustTimer: Timer?
    /// 這個使用者的工作階段在前景。快速切換使用者後留在背景的攔截，會讓前景使用者的每個輸入都要等它逾時，
    /// 所以切到背景時停掉所有按鍵與滑鼠攔截，切回來再依設定開始
    private var sessionActive = true
    /// 會擋住輸入的按鍵與滑鼠功能能不能運作：工作階段在前景，而且 EventTapAccess 沒有進入停用狀態。
    /// 只監聽的功能（Dock 點擊、視窗吸附、焦點跟著滑鼠、關閉最後視窗）不受停用影響，只看 sessionActive
    private var inputAllowed: Bool { sessionActive && !EventTapAccess.shared.isLost }
    private var mouseButtonsTrustTimer: Timer?
    private var lastWindowTrustTimer: Timer?
    private var shiftTrustTimer: Timer?
    /// 更新頻率慢於每秒時，下一次更新前 1 秒先讀變壓器輸入（見 BatteryReader.recordAdapterInput）
    private var adapterPreReadTimer: Timer?
    private var processTimer: Timer?
    private var timers: [Timer] = []
    /// 只在有對應功能開著時才存在的計時器（關掉功能就停）
    private var accessCheckTimer: Timer?
    private var updateCheckTimer: Timer?
    /// 上次畫到選單列的內容，沒變就不重畫
    private var lastStatusKey = ""
    private var chargingIconFlow: ChargingIconFlowView?
    private var sleeping = false
    /// 啟動時螢幕可能已經關著（例如夜裡被重新開啟）：先讀一次，之後靠通知更新
    private var screensAsleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
    /// 螢幕關著或切到其他使用者時沒人看得到：監控只留警示、定時更新拉長（見 RefreshPacing）
    private var unseen: Bool { screensAsleep || !sessionActive }
    private var powerTransitionTask: Task<Void, Never>?

    /// 所有資訊依設定的更新頻率更新（預設每秒，省電模式至少 2 秒）；面板關著時也一樣（插拔電源另由 IOPS 通知立即更新）。
    /// 同一個間隔也用來檢查耗電排行分頁是否顯示中，以決定要不要持續取樣
    private var interval: TimeInterval { settings.sampleInterval }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 已經有一個在執行（例如登入項目與舊的 LaunchAgent 同時啟動）就直接結束，避免兩個圖示、兩份通知
        if let id = Bundle.main.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != NSRunningApplication.current }) {
            NSApp.terminate(nil)
            return
        }
        // 從 DMG 打開、或被 macOS 搬到暫存位置執行時，詢問要不要改從「應用程式」裡的那一份執行
        if AppLocation.promptIfNeeded() {
            NSApp.terminate(nil)
            return
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        applyXDRBrightness()
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageTrailing
        }

        settings.onChange = { [weak self] in
            self?.lastStatusKey = ""
            self?.updateStatusItem()
        }
        settings.onIntervalChange = { [weak self] in self?.applySampleInterval() }
        // 全新安裝：所有需要授權的東西都在第一次啟動時問完（系統監控、管理員 CPU 取樣、通知、藍牙）
        let freshInstall = settings.needsModeChoice
        if freshInstall { askForMode() }
        // 系統監控關閉時不建立任何模組圖示與計時器
        settings.onMonitorsChange = { [weak self] in
            guard let self else { return }
            monitors.syncItems()
            if !combinedMenuBar { strip.close() }
        }
        monitors.openSettings = { [weak self] in self?.showSettings(.monitor) }
        ui.openSettings = { [weak self] page in self?.showSettings(page) }
        ui.openUpdateSettings = { [weak self] in self?.showUpdateSettings() }
        monitors.start()
        store.adminCPU.authorizationChanged = { [weak self] pending in
            self?.popover?.behavior = pending ? .applicationDefined : .transient
        }
        if freshInstall { askForAdminCPU() }
        Notifier.shared.setup()
        EventTapAccess.shared.announceIfRelaunched()
        EventTapAccess.shared.onStateChange = { [weak self] in
            let paused = EventTapAccess.shared.isLost
            if paused { KeyboardCleaningController.shared.stop() }
            self?.ui.inputPaused = paused
            self?.applyInputFeatures()
        }
        // 藍牙權限還沒決定時 macOS 會跳出詢問（從舊版升級也會問這一次）；已經允許就直接在背景讀；拒絕過就不再問
        if !BLEBatteryReader.denied { store.peripherals.startBluetoothLE() }
        // 用新版覆蓋 App 後，自訂的 App 圖示會消失，套回使用者選的顏色
        AppIconChanger.restoreIfNeeded(settings.appIconColor)

        refresh()
        store.recordHistory()
        store.refreshHealth()
        store.resolveUnpluggedDateIfNeeded()
        store.backfillHistory()
        scheduleRefresh(every: interval)
        timers.append(repeating(every: 60) { $0.store.recordHistory() })
        timers.append(repeating(every: 6 * 3600) { $0.store.refreshHealth() })
        // 周邊設備電量變化很慢，每 60 秒查一次；面板停在周邊設備分頁時連所有藍牙設備一起查
        store.peripherals.refresh()
        // 系統充電上限：啟動時讀一次，之後由系統通知、打開面板時重新讀取；在面板上調整後立即更新選單列與面板
        // 睡眠交界時（例如智慧充電在睡前寫入上限）系統也會發出變更通知，睡眠中不重新整理
        store.chargeLimit.onChange = { [weak self] in
            guard let self, !self.sleeping else { return }
            self.refresh()
        }
        store.chargeLimit.start()
        // 智慧充電：繼續上次的排程；精準喚醒的開關改變時排定或取消喚醒
        store.startChargingPlan()
        settings.onChargingWakeChange = { [weak self] in self?.store.syncChargingWake() }
        settings.onDesktopPetChange = { [weak self] in self?.desktopPet.sync() }
        settings.onScrollDirectionChange = { [weak self] in self?.applyScrollDirection(prompt: true) }
        ScrollDirection.shared.onChange = { [weak self] in
            self?.ui.scrollTrusted = ScrollDirection.trusted
            self?.ui.scrollRunning = ScrollDirection.shared.isRunning
        }
        applyScrollDirection(prompt: false)
        settings.onWindowSwitcherChange = { [weak self] in self?.applyWindowSwitcher(prompt: true) }
        InputController.shared.onChange = { [weak self] in
            self?.ui.scrollTrusted = ScrollDirection.trusted
            self?.ui.inputTapRunning = InputController.shared.isRunning
        }
        applyWindowSwitcher(prompt: false)
        settings.onInputSourceFixChange = { [weak self] in self?.applyInputSourceFix(prompt: true) }
        applyInputSourceFix(prompt: false)
        settings.onXDRBrightnessChange = { [weak self] in self?.applyXDRBrightness() }
        settings.onFeatureInstallChange = { [weak self] feature in
            self?.applyFeature(feature)
            self?.updateTapWanted()
        }
        settings.onQuitGuardChange = { [weak self] in self?.applyQuitGuard(prompt: true) }
        applyQuitGuard(prompt: false)
        applyQuickMenu()
        settings.onMouseButtonsChange = { [weak self] in self?.applyMouseButtons(prompt: true) }
        applyMouseButtons(prompt: false)
        settings.onLastWindowQuitChange = { [weak self] in self?.applyLastWindowQuit(prompt: false) }
        applyLastWindowQuit(prompt: false)
        updateAccessCheck()
        desktopPet.openPanel = { [weak self] in self?.showPopover(page: .main) }
        desktopPet.openSettings = { [weak self] in self?.showSettings(.companion) }
        desktopPet.sync()
        if CommandLine.arguments.contains("--selftest-pet") { desktopPet.runSelfTest() }
        // 自動檢查發現新版本時發通知（可在設定 → 更新關閉），點通知打開設定視窗的「更新」
        store.updater.onNewRelease = { [weak self] release in
            guard let self, self.settings.updateNotification else { return }
            Notifier.shared.notifyUpdate(release, currentVersion: self.store.updater.currentVersion)
        }
        Notifier.shared.onOpenUpdate = { [weak self] in
            self?.showUpdateSettings()
        }
        // 自動檢查更新：啟動 15 秒後與之後每 6 小時看一次，距離上次檢查超過一天才真的連線
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.settings.autoCheckUpdates else { return }
            self.store.updater.checkIfDue()
        }
        settings.onAutoCheckUpdatesChange = { [weak self] in self?.updateUpdateCheck() }
        updateUpdateCheck()
        timers.append(repeating(every: PeripheralStore.interval) { delegate in
            guard !delegate.sleeping else { return }
            delegate.store.peripherals.refresh(includeAllBluetooth: delegate.ui.isVisible && delegate.ui.page == .main && delegate.ui.tab == .peripherals)
        })

        observePowerSourceChanges()
        updateTapWanted()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(sessionResigned), name: NSWorkspace.sessionDidResignActiveNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(sessionBecameActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screensDidSleep), name: NSWorkspace.screensDidSleepNotification, object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(screensDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil
        )
        if unseen { monitors.setUnseen(true) }
        KeepAwakeController.shared.battery = { [weak self] in
            guard let s = self?.store.snapshot else { return (nil, false) }
            return (s.percent, !s.externalConnected)
        }
        KeepAwakeController.shared.autoApps = settings.keepAwakeApps
        settings.onKeepAwakeAppsChange = { [weak self] in
            guard let self else { return }
            KeepAwakeController.shared.autoApps = self.settings.keepAwakeApps
        }
        // 上次睡眠關掉藍牙、還沒等到醒來 App 就結束了：打開
        applyBluetooth(bluetoothSleep.didLaunch())
        registerLoginItemIfNeeded()
        runPanelSelfTestIfRequested()
        runUpdateSelfTestIfRequested()
        runSettingsSelfTestIfRequested()
        runPreciseWakeSelfTestIfRequested()
        runStripSelfTestIfRequested()
    }

    /// 第一次啟動：只看電池（和以前的電池版一樣），還是另外在選單列加上系統監控
    private func askForMode() {
        let battery = BatteryReader.hasBattery
        let alert = NSAlert()
        alert.messageText = String(localized: "要在選單列顯示哪些資訊？")
        alert.informativeText = battery
            ? String(localized: "「電池＋系統監控」會在選單列加上 CPU、記憶體、磁碟與網路圖示；「只看電池」最省電。\n\n之後可以在「設定」>「系統監控」更改。")
            : String(localized: "「耗電＋系統監控」會在選單列加上 CPU、記憶體、磁碟與網路圖示；「只看耗電」最省電。\n\n之後可以在「設定」>「系統監控」更改。")
        alert.addButton(withTitle: battery ? String(localized: "電池＋系統監控") : String(localized: "耗電＋系統監控"))
        alert.addButton(withTitle: battery ? String(localized: "只看電池") : String(localized: "只看耗電"))
        NSApp.activate()
        settings.chooseMode(systemMonitors: alert.runModal() == .alertFirstButtonReturn)
    }

    /// 第一次啟動：要不要開管理員 CPU 取樣（Apple 晶片的 CPU 能量計數器在部分機型不會更新）。
    /// Intel 直接由 SMC 讀 CPU 功耗，不需要
    private func askForAdminCPU() {
        guard !ChipInfo.isIntel else { return }
        let alert = NSAlert()
        alert.messageText = String(localized: "要開啟「管理員 CPU 取樣」嗎？")
        alert.informativeText = String(localized: """
            部分 Apple 晶片的 CPU 功耗會顯示「—」。開啟後會安裝一個只讀取 CPU 功耗的系統服務（需要管理員密碼），只在面板打開時取樣。

            之後可以在「設定」>「系統監控」>「進階」關閉，關閉時會移除服務。
            """)
        alert.addButton(withTitle: String(localized: "開啟…"))
        alert.addButton(withTitle: String(localized: "暫不開啟"))
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        // 第一次 update 只記錄「啟動時的狀態」，選項從關變開才會安裝服務並跳出管理員授權
        store.adminCPU.update(active: false, enabled: false)
        settings.adminCPUSampling = true
        store.adminCPU.update(active: false, enabled: true)
    }

    /// 開發用：`--selftest-settings` 從面板打開設定視窗、依序切換每個分類，確認 App 暫時出現在 Dock，
    /// 關閉後恢復成只在選單列
    private func runSettingsSelfTestIfRequested() {
        guard CommandLine.arguments.contains("--selftest-settings") else { return }
        func state(_ label: String) {
            let policy = NSApp.activationPolicy() == .regular ? "Dock" : "只在選單列" // l10n-ignore: --selftest 診斷輸出
            print("selftest: \(label)：設定視窗 \(settingsWindow.frame.map { "\(Int($0.width))×\(Int($0.height))" } ?? "關閉")、\(policy)、"
                  + "分類 \(settingsWindow.pageTitle)、面板 \(popover?.isShown == true ? "開著" : "關著")、面板取樣 \(store.panelVisible ? "進行中" : "停止")")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.showPopover(page: .main)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            // 和面板上「有新版本」按鈕相同的路徑
            self?.ui.openUpdateSettings()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { state("從面板打開") } // l10n-ignore: --selftest 診斷輸出
        for (index, page) in SettingsV2Page.allCases.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 7 + Double(index)) { [weak self] in
                self?.settingsWindow.show(page: page)
                state("切換") // l10n-ignore: --selftest 診斷輸出
            }
        }
        let end = 8 + Double(SettingsV2Page.allCases.count)
        DispatchQueue.main.asyncAfter(deadline: .now() + end) { [weak self] in
            self?.settingsWindow.close()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + end + 1) { state("關閉後") } // l10n-ignore: --selftest 診斷輸出
        DispatchQueue.main.asyncAfter(deadline: .now() + end + 2) { [weak self] in
            self?.monitors.openSettings?()
            state("從系統監控打開") // l10n-ignore: --selftest 診斷輸出
            self?.settingsWindow.close()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + end + 3) {
            state("結束") // l10n-ignore: --selftest 診斷輸出
            fflush(stdout)
        }
    }

    /// 加入或移除擴充功能後，依新的狀態啟動或停止它；開關原本就關著的功能，加入時不會跳出權限詢問
    private func applyXDRBrightness() {
        let controller = XDRBrightnessController.shared
        if settings.isInstalled(.xdrBrightness) {
            controller.setInputAvailable(inputAllowed)
            controller.start()
            controller.reconcile()
        } else {
            controller.stop()
        }
    }

    /// 告訴 EventTapAccess 有沒有功能會用到會擋輸入的攔截：權限異常停用中、而且都不需要時，不再定時試建
    private func updateTapWanted() {
        EventTapAccess.shared.setWanted(ExtensionFeature.blockingTap.contains(where: settings.isInstalled))
    }

    private func applyFeature(_ feature: ExtensionFeature) {
        defer { updateAccessCheck() }
        switch feature {
        case .xdrBrightness: applyXDRBrightness()
        case .scrollDirection: applyScrollDirection(prompt: true)
        case .windowSwitcher: applyWindowSwitcher(prompt: true)
        case .inputMethod: applyInputSourceFix(prompt: true)
        case .quitGuard: applyQuitGuard(prompt: true)
        case .lastWindowQuit, .dockClick, .greenButton, .windowSnap, .focusFollowsMouse, .finderKeys: applyLastWindowQuit(prompt: true)
        case .mouseButtons: applyMouseButtons(prompt: true)
        // 只在面板上多一個按鈕，加入或移除時面板自己會更新；移除時把調到 0 的輸入音量還原（按鈕不見了就沒辦法自己取消）
        case .audioSwitch:
            if !settings.isInstalled(.audioSwitch) { AudioSwitchController.shared.restoreInputVolumes() }
        case .quickMenu: applyQuickMenu()
        // 只在網路面板與 CPU／記憶體清單多出操作，面板自己會依啟用狀態顯示
        case .portManager: break
        case .speedTest: settings.onMonitorsChange?()
        // 只在打開「登入項目」頁時讀取，沒有背景工作
        case .startupItems: break
        case .clipboardHistory: applyQuickMenu()
        case .keyboardCleaning:
            // 清潔時才攔截；加入時先要權限，移除時結束進行中的清潔
            if settings.isInstalled(.keyboardCleaning) {
                if !ScrollDirection.trusted { ScrollDirection.requestTrust() }
            } else {
                KeyboardCleaningController.shared.stop()
            }
        }
    }

    /// 「視窗與 Dock」的擴充功能：關閉最後視窗時結束 App、點 Dock 圖示縮到 Dock。
    /// 需要「輔助使用」：剛加入時跳出系統的詢問，允許之後每 2 秒檢查一次就開始
    private func applyLastWindowQuit(prompt: Bool) {
        let lastWindow = sessionActive && settings.isInstalled(.lastWindowQuit), dock = sessionActive && settings.isInstalled(.dockClick)
        let green = inputAllowed && settings.isInstalled(.greenButton)
        let snap = sessionActive && settings.isInstalled(.windowSnap)
        let focus = sessionActive && settings.isInstalled(.focusFollowsMouse)
        let finder = inputAllowed && settings.isInstalled(.finderKeys)
        let wanted = lastWindow || dock || green || snap || focus || finder
        LastWindowQuitController.shared.excluded = settings.lastWindowQuitExcluded
        DockClickController.shared.mode = settings.dockClickMode
        // 每一個都要呼叫到（不能用 && 短路）：前面一個沒權限失敗時，後面該停的也要停
        let results = [LastWindowQuitController.shared.apply(enabled: lastWindow), DockClickController.shared.apply(enabled: dock),
                       WindowMaximizeController.shared.apply(enabled: green), WindowSnapController.shared.apply(enabled: snap),
                       FocusFollowsMouseController.shared.apply(enabled: focus), FinderKeysController.shared.apply(enabled: finder)]
        ui.focusFollowsMouseRunning = focus && FocusFollowsMouseController.shared.isRunning
        ui.finderKeysRunning = finder && FinderKeysController.shared.isRunning
        let running = results.allSatisfy { $0 }
        ui.windowSnapRunning = snap && WindowSnapController.shared.isRunning
        ui.greenButtonRunning = green && WindowMaximizeController.shared.isRunning
        ui.lastWindowQuitRunning = lastWindow && LastWindowQuitController.shared.isRunning
        ui.dockClickRunning = dock && DockClickController.shared.isRunning
        lastWindowTrustTimer?.invalidate()
        lastWindowTrustTimer = nil
        guard wanted, !running else { return }
        if prompt { ScrollDirection.requestTrust() }
        lastWindowTrustTimer = repeating(every: 2) { delegate in
            guard ScrollDirection.trusted else { return }
            delegate.applyLastWindowQuit(prompt: false)
        }
    }

    /// 選單列的貓咪快捷選單
    private func applyQuickMenu() {
        QuickMenuController.shared.apply(enabled: settings.isInstalled(.quickMenu), settings: settings) { [weak self] page in
            self?.showSettings(page)
        }
        // 剪貼簿歷史只在快捷選單裡看得到、清得掉，沒開快捷選單時不記錄
        ClipboardHistoryController.shared.apply(enabled: settings.isInstalled(.clipboardHistory) && settings.isInstalled(.quickMenu))
    }

    /// 滑鼠側鍵。需要「輔助使用」：剛設定時跳出系統的詢問，允許之後每 2 秒檢查一次就開始
    private func applyMouseButtons(prompt: Bool) {
        let installed = inputAllowed && settings.isInstalled(.mouseButtons)
        let buttons = MouseButtons(back: installed ? settings.mouseBackButton : .none, forward: installed ? settings.mouseForwardButton : .none)
        let running = MouseButtonsController.shared.apply(buttons)
        ui.mouseButtonsRunning = buttons.isActive && MouseButtonsController.shared.isRunning
        mouseButtonsTrustTimer?.invalidate()
        mouseButtonsTrustTimer = nil
        guard buttons.isActive, !running else { return }
        if prompt { ScrollDirection.requestTrust() }
        mouseButtonsTrustTimer = repeating(every: 2) { delegate in
            guard ScrollDirection.trusted else { return }
            delegate.applyMouseButtons(prompt: false)
        }
    }

    /// ⌘Q／⌘W 防誤觸。需要「輔助使用」：剛加入或打開時跳出系統的詢問，允許之後每 2 秒檢查一次就開始
    private func applyQuitGuard(prompt: Bool) {
        let installed = inputAllowed && settings.isInstalled(.quitGuard)
        let quit = installed && settings.quitGuardQuit, close = installed && settings.quitGuardClose
        let running = QuitGuardController.shared.apply(quit: quit, close: close, duration: settings.quitGuardDuration)
        ui.quitGuardRunning = (quit || close) && QuitGuardController.shared.isRunning
        quitGuardTrustTimer?.invalidate()
        quitGuardTrustTimer = nil
        guard quit || close, !running else { return }
        if prompt { ScrollDirection.requestTrust() }
        quitGuardTrustTimer = repeating(every: 2) { delegate in
            guard ScrollDirection.trusted else { return }
            delegate.applyQuitGuard(prompt: false)
        }
    }

    /// 滑鼠與觸控板分開的捲動方向。需要「輔助使用」權限：使用者剛打開開關時跳出系統的詢問，
    /// 之後每 2 秒檢查一次，允許了就開始（不用重開 App）；兩個開關都關掉就完全不攔截
    private func applyScrollDirection(prompt: Bool) {
        let installed = inputAllowed && settings.isInstalled(.scrollDirection)
        let mouse = installed && settings.scrollReverseMouse
        let trackpad = installed && settings.scrollReverseTrackpad
        let linear = installed ? settings.scrollLinearLines : 0
        let horizontalKey = installed ? settings.scrollHorizontalKey : .off
        let smooth = installed && settings.scrollSmooth
        let wanted = mouse || trackpad || linear > 0 || horizontalKey != .off || smooth
        let running = ScrollDirection.shared.apply(reverseMouse: mouse, reverseTrackpad: trackpad,
                                                   reverseHorizontal: settings.scrollReverseHorizontal, linearLines: linear,
                                                   horizontalKey: horizontalKey, smooth: smooth)
        scrollTrustTimer?.invalidate()
        scrollTrustTimer = nil
        guard wanted, !running else { return }
        if prompt { ScrollDirection.requestTrust() }
        scrollTrustTimer = repeating(every: 2) { delegate in
            guard ScrollDirection.trusted else { return }
            delegate.applyScrollDirection(prompt: false)
        }
    }

    /// 視窗切換同樣需要「輔助使用」；剛打開開關、還沒有權限時跳出系統的詢問，允許之後每 5 秒的檢查會自己開始
    private func applyWindowSwitcher(prompt: Bool) {
        let options = settings.switcher
        InputTap.shared.setSwitcher(shortcuts: options.profiles.map(\.shortcut), vimKeys: options.vimKeys, releaseCommits: !options.keepOpenAfterRelease)
        WindowSwitcher.shared.configure(options)
        let wanted = inputAllowed && settings.windowSwitcher && settings.isInstalled(.windowSwitcher)
        InputController.shared.apply(keys: wanted)
        if prompt, wanted, !ScrollDirection.trusted { ScrollDirection.requestTrust() }
    }

    /// 中文輸入法：Caps Lock 不延遲（hidutil，不需權限）、按住 Shift 打半形（需要「輔助使用」，允許後每 2 秒檢查一次就開始）
    private func applyInputSourceFix(prompt: Bool) {
        InputSourceFix.applyCapsLockDelay(short: settings.capsLockNoDelay && settings.isInstalled(.inputMethod))
        applyShiftHalfWidth(prompt: prompt)
        updateAccessCheck()
    }

    /// 「輔助使用」被收回又給回、或攔截重建失敗時，各功能自己的看門狗救不回來：每 5 秒重新套用一次（比照 InputController.check），
    /// 沒權限就停、有權限而且沒在運作就重新開始，設定頁的「運作中」也跟著更新。這些功能都沒開時連計時器都不建立
    private func updateAccessCheck() {
        let features: [ExtensionFeature] = [.quitGuard, .mouseButtons, .lastWindowQuit, .dockClick, .greenButton, .windowSnap, .focusFollowsMouse, .finderKeys]
        let shiftWanted = settings.shiftHalfWidth && settings.isInstalled(.inputMethod)
        guard features.contains(where: settings.isInstalled) || shiftWanted else {
            accessCheckTimer?.invalidate()
            accessCheckTimer = nil
            return
        }
        guard accessCheckTimer == nil else { return }
        accessCheckTimer = repeating(every: 5) { delegate in
            // Shift 半形由自己的檢查停止、重新開始，不會通知畫面：設定頁的「運作中」在這裡跟上（值有變才寫，免得每 5 秒重畫）
            let shift = delegate.inputAllowed && delegate.settings.shiftHalfWidth && delegate.settings.isInstalled(.inputMethod)
                && InputSourceFix.shared.isRunning
            if delegate.ui.shiftRunning != shift { delegate.ui.shiftRunning = shift }
            guard features.contains(where: delegate.settings.isInstalled) else { return }
            delegate.applyQuitGuard(prompt: false)
            delegate.applyMouseButtons(prompt: false)
            delegate.applyLastWindowQuit(prompt: false)
        }
    }

    /// 自動檢查更新開著時每 6 小時看一次（距離上次超過一天才真的連線）；關掉就停
    private func updateUpdateCheck() {
        guard settings.autoCheckUpdates else {
            updateCheckTimer?.invalidate()
            updateCheckTimer = nil
            return
        }
        guard updateCheckTimer == nil else { return }
        updateCheckTimer = repeating(every: 6 * 3600) { delegate in
            guard !delegate.sleeping else { return }
            delegate.store.updater.checkIfDue()
        }
    }

    private func applyShiftHalfWidth(prompt: Bool) {
        let wanted = inputAllowed && settings.shiftHalfWidth && settings.isInstalled(.inputMethod)
        let running = InputSourceFix.shared.applyShift(wanted)
        ui.shiftRunning = wanted && InputSourceFix.shared.isRunning
        ui.scrollTrusted = ScrollDirection.trusted
        shiftTrustTimer?.invalidate()
        shiftTrustTimer = nil
        guard wanted, !running else { return }
        if prompt { ScrollDirection.requestTrust() }
        shiftTrustTimer = repeating(every: 2) { delegate in
            guard ScrollDirection.trusted else { return }
            delegate.applyShiftHalfWidth(prompt: false)
        }
    }

    /// 開發用：`--selftest-update` 檢查 GitHub 上的新版本，有就直接一鍵更新（App 會結束並由安裝程序重新開啟）
    private func runUpdateSelfTestIfRequested() {
        guard CommandLine.arguments.contains("--selftest-update") else { return }
        Task { [weak self] in
            guard let updater = self?.store.updater else { return }
            print("selftest: 目前版本 \(updater.currentVersion)，可以安裝：\(updater.canInstall)")
            await updater.check(userInitiated: true)
            print("selftest: 檢查結果 \(updater.state)")
            guard updater.available != nil else { return }
            await updater.install()
            print("selftest: 安裝結果 \(updater.state)")
        }
    }

    /// 開發用：`--selftest-strip` 展開第二條狀態列，依序從上面打開 CPU 與電池面板，印出各視窗的位置與層級，最後收起來
    private func runStripSelfTestIfRequested() {
        guard CommandLine.arguments.contains("--selftest-strip") else { return }
        func describe(_ name: String, _ window: NSWindow?) {
            print("selftest: \(name) \(window.map { "frame \($0.frame) level \($0.level.rawValue) visible \($0.isVisible)" } ?? "沒有")")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            strip.show()
            describe("選單列圖示", statusItem.button?.window) // l10n-ignore: --selftest 診斷輸出
            describe("第二條狀態列", strip.window) // l10n-ignore: --selftest 診斷輸出
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            print("selftest: 點 CPU \(strip.selfTestClick(MonitorKind.cpu.rawValue))")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in
            guard let self else { return }
            describe("CPU 面板", monitors.panelWindow) // l10n-ignore: --selftest 診斷輸出
            print("selftest: 點電池 \(strip.selfTestClick("battery"))")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in
            guard let self else { return }
            describe("電池面板", popover?.contentViewController?.view.window) // l10n-ignore: --selftest 診斷輸出
            print("selftest: CPU 面板還開著 \(monitors.panelWindow?.isVisible == true)")
            print("selftest: 再點電池 \(strip.selfTestClick("battery"))，電池面板開著 \(popover?.isShown == true)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self else { return }
            print("selftest: 一秒後電池面板 \(popover?.isShown == true) behavior \(popover?.behavior.rawValue ?? -1) active \(NSApp.isActive) authorizing \(store.adminCPU.authorizing)")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 11) { [weak self] in
            guard let self else { return }
            strip.close()
            print("selftest: 收起後第二條狀態列 \(strip.isShown)、電池面板 \(popover?.isShown == true)、CPU 面板 \(monitors.panelWindow?.isVisible == true)")
        }
    }

    /// 開發用：`--selftest-precise-wake <分鐘>` 用精準喚醒建立一個這麼多分鐘後完成、充到 100% 的排程（App 會一直執行），
    /// 讓 Mac 睡著後實測是否準時醒來提高上限。提高上限 2 分鐘後自動取消排程、還原原本的上限與睡眠策略，
    /// 不讓電池停在 100%；經過記在 charging-plan.log。完成目標的設定不變
    private func runPreciseWakeSelfTestIfRequested() {
        guard let index = CommandLine.arguments.firstIndex(of: "--selftest-precise-wake"),
              let minutes = CommandLine.arguments.dropFirst(index + 1).first.flatMap({ Int($0) }), minutes > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            let strategy = settings.chargingSleepStrategy
            let wakeEnabled = settings.chargingWakeEnabled
            settings.chargingSleepStrategy = .preciseWake
            settings.chargingWakeEnabled = true
            let target = settings.chargingTargetPercent
            settings.chargingTargetPercent = 100
            store.startChargingPlan(.once(Date().addingTimeInterval(Double(minutes) * 60)))
            settings.chargingTargetPercent = target
            let decision = store.chargingPlan.decision
            print("selftest: 排程 \(store.chargingPlan.plan.map { "\($0.deadline)" } ?? "建立失敗")，"
                  + "狀態 \(decision?.phase.title ?? "—")，開始 \(decision.map { "\($0.startAt)" } ?? "—")，"
                  + "喚醒 \(decision?.wakeAt.map { "\($0)" } ?? "—")，上限 \(decision?.desiredLimit.map { "\($0)%" } ?? "不動")")
            timers.append(repeating(every: 30) { delegate in
                guard let plan = delegate.store.chargingPlan.plan, let raisedAt = plan.raisedAt,
                      Date().timeIntervalSince(raisedAt) > 120 else { return }
                print("selftest: \(raisedAt) 已提高上限，取消排程並還原")
                delegate.store.cancelChargingPlan()
                delegate.settings.chargingSleepStrategy = strategy
                delegate.settings.chargingWakeEnabled = wakeEnabled
                delegate.store.setChargingSleepStrategy(strategy)
            })
        }
    }

    /// 開發用：`--selftest-panel` 會打開面板（耗電排行分頁）20 秒後自動關閉，用來確認關閉後取樣會停
    private func runPanelSelfTestIfRequested() {
        let hardware = CommandLine.arguments.contains("--selftest-hardware")
        guard hardware || CommandLine.arguments.contains("--selftest-panel") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self else { return }
            ui.tab = hardware ? .details : .processes
            ui.powerFlowLevel = hardware ? .components : .overview
            showPopover(page: .main)
            if hardware {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                    self?.ui.powerFlowLevel = .chip
                    print("selftest: chip expanded")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                    self?.ui.page = .chargingPlan
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 9) { [weak self] in
                    print("selftest: other page sampling stopped \(self?.store.componentPower == nil)")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 11) { [weak self] in
                    self?.ui.page = .main
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 14) { [weak self] in
                    print("selftest: hardware sampling resumed \(self?.store.componentPower != nil)")
                    // 管理員 CPU 取樣開著時，確認讀得到 powermetrics 的 CPU 功耗
                    let cpu = self?.store.componentPower?.cpuWatts.map { String(format: "%.2f W", $0) } ?? "—"
                    print("selftest: cpu \(cpu)（管理員 CPU 取樣：\(self?.store.adminCPU.status ?? "")）")
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 22) { [weak self] in
                    print("selftest: closed sampling stopped \(self?.store.componentPower == nil)")
                }
            }
            print("selftest: opened \(popover?.contentSize ?? .zero)，前景 \(NSApp.isActive)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                self?.popover?.closeNow()
                print("selftest: closed \(self?.popover?.isShown == true ? "還開著" : "已關閉")，前景 \(NSApp.isActive)，behavior \(self?.popover?.behavior.rawValue ?? -1)")
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        XDRBrightnessController.shared.disable()
        // 結束或更新重啟前停止攔截；剛好按著 Shift 時，還排在主佇列的按鍵會被丟掉，不會晚到別的 App
        InputSourceFix.shared.applyShift(false)
        store.adminCPU.stop()
        store.chargingWake.stop()
        store.history.save()
        monitors.stop()
        AudioSwitchController.shared.restoreInputVolumes()
    }

    // MARK: - Refresh

    private func refresh() {
        if settings.isInstalled(.xdrBrightness) { XDRBrightnessController.shared.reconcile() }
        store.refresh()
        // 接電狀態改變且設定為「只在使用電池時省電」時，這裡會重排計時器；桌上型 Mac 一律視為接著電源
        if let s = store.snapshot {
            settings.onACPower = s.externalConnected
        } else if !BatteryReader.hasBattery {
            settings.onACPower = true
        }
        scheduleAdapterPreRead()
        store.setHardwareSampling(active: ui.isVisible && ui.page == .main && !sleeping && !unseen)
        updateStatusItem()
        if let s = store.snapshot, let e = store.estimates {
            Notifier.shared.evaluate(s, state: e.state, settings: settings)
        }
        if let note = store.chargingPlan.takeNotification(), let plan = store.chargingPlan.plan {
            Notifier.shared.notifyChargingPlan(note, plan: plan)
        }
    }

    /// 更新頻率或省電模式改變後，所有計時器與 top 改用新的間隔
    private func applySampleInterval() {
        scheduleRefresh(every: interval)
        if processTimer != nil { scheduleProcessCheck() }
        monitors.applySampleInterval()
    }

    private func scheduleRefresh(every interval: TimeInterval) {
        refreshTimer?.invalidate()
        refreshTimer = repeating(every: RefreshPacing.interval(base: interval, unseen: unseen)) { $0.refresh() }
        refreshTimer?.tolerance = RefreshPacing.tolerance(base: interval, unseen: unseen)
    }

    private func scheduleAdapterPreRead() {
        adapterPreReadTimer?.invalidate()
        adapterPreReadTimer = nil
        guard interval > 1, !sleeping, !unseen else { return }
        let timer = Timer(fire: Date().addingTimeInterval(interval - 1), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { BatteryReader.recordAdapterInput() }
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        adapterPreReadTimer = timer
    }

    private func repeating(every interval: TimeInterval, _ action: @escaping (AppDelegate) -> Void) -> Timer {
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                action(self)
            }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    /// 插拔電源時馬上更新，不用等計時器
    private func observePowerSourceChanges() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { delegate.powerSourceChanged() }
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    /// 插拔通知可能比 Registry／SMC 資料早到；短暫重讀後恢復正常間隔。
    private func powerSourceChanged() {
        powerTransitionTask?.cancel()
        refresh()
        // 低電量時沒有自動防止休眠；接上電源後要重新判斷，不用等 App 開關
        KeepAwakeController.shared.updateAuto()
        powerTransitionTask = Task { [weak self] in
            for delay in [1, 2, 3] {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, !sleeping else { return }
                refresh()
            }
        }
    }

    @objc private func sessionResigned() {
        sessionActive = false
        KeyboardCleaningController.shared.stop()
        applyInputFeatures()
        visibilityChanged()
    }

    @objc private func sessionBecameActive() {
        sessionActive = true
        applyInputFeatures()
        visibilityChanged()
    }

    @objc private func screensDidSleep() {
        screensAsleep = true
        visibilityChanged()
    }

    @objc private func screensDidWake() {
        screensAsleep = false
        visibilityChanged()
    }

    /// 螢幕關著（例如插電過夜）或切到其他使用者時，每秒更新沒人看得到：監控只留警示、定時更新拉長；回來時馬上更新一次
    private func visibilityChanged() {
        guard !sleeping else { return }
        monitors.setUnseen(unseen)
        // 面板開著時螢幕睡著，面板不會自己收起：硬體與 top 取樣也停
        if unseen {
            store.setHardwareSampling(active: false)
            store.setProcessSampling(active: false)
        }
        scheduleRefresh(every: interval)
        scheduleAdapterPreRead()
        if !unseen { refresh() }
    }

    /// 依設定（與工作階段是否在前景）重新開始或停止所有按鍵與滑鼠攔截
    private func applyInputFeatures() {
        XDRBrightnessController.shared.setInputAvailable(inputAllowed)
        applyScrollDirection(prompt: false)
        applyWindowSwitcher(prompt: false)
        applyShiftHalfWidth(prompt: false)
        applyQuitGuard(prompt: false)
        applyLastWindowQuit(prompt: false)
        applyMouseButtons(prompt: false)
    }

    @objc private func willSleep() {
        chargingIconFlow?.removeFromSuperview()
        chargingIconFlow = nil
        if store.chargingPlan.isActive { ChargingPlanLog.shared.write("系統即將睡眠") }
        sleeping = true
        powerTransitionTask?.cancel()
        store.setHardwareSampling(active: false)
        store.setProcessSampling(active: false)
        monitors.setSleeping(true)
        store.history.save()
        // 只在有內建鍵盤的 Mac（有電池的筆電）關：桌上型 Mac 的藍牙鍵鼠閒置時會自己斷線，偵測不到就關掉，醒來只剩電源鍵
        if settings.bluetoothOffDuringSleep, BluetoothPower.isAvailable, BatteryReader.hasBattery {
            applyBluetooth(bluetoothSleep.willSleep(enabled: true, poweredOn: BluetoothPower.isOn,
                                                   wakeInputConnected: BluetoothPower.wakeInputConnected(),
                                                   lidClosed: BluetoothPower.lidClosedWithExternalDisplay()))
        }
    }

    private lazy var bluetoothSleep = BluetoothSleep(turnedOff: settings.bluetoothTurnedOffForSleep)

    private func applyBluetooth(_ action: BluetoothSleep.Action, attempt: Int = 1) {
        // 先記下狀態再開關：開關途中 App 被結束，下次啟動仍知道要不要打開
        settings.bluetoothTurnedOffForSleep = bluetoothSleep.turnedOff
        switch action {
        case .none: return
        case .powerOff: BluetoothPower.setOn(false)
        case .powerOn:
            BluetoothPower.setOn(true)
            // 剛醒來時藍牙控制器可能還沒準備好：每次送出 2 秒後確認（打開了就清掉標記），沒打開就再送，最多送 5 次；
            // 5 次都沒打開時標記留著，下次醒來或啟動再試
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.sleeping else { return }
                    let next = self.bluetoothSleep.confirm(poweredOn: BluetoothPower.isOn)
                    self.applyBluetooth(attempt < 5 ? next : .none, attempt: attempt + 1)
                }
            }
        }
    }

    @objc private func didWake() {
        if store.chargingPlan.isActive { ChargingPlanLog.shared.write("系統已喚醒") }
        sleeping = false
        applyBluetooth(bluetoothSleep.didWake())
        // 闔蓋接外接螢幕等情況醒來時螢幕可能還關著
        monitors.setUnseen(unseen)
        monitors.setSleeping(false)
        scheduleRefresh(every: interval)
        store.evaluateChargingPlan(.didWake)
        // hidutil 的設定在睡眠後可能被重設
        InputSourceFix.applyCapsLockDelay(short: settings.capsLockNoDelay && settings.isInstalled(.inputMethod))
        refresh()
        store.peripherals.refresh()
        store.recordHistory()
    }

    // MARK: - Status item

    /// 桌上型 Mac：電腦圖示加整機耗電（取整數，數字才不會每秒跳動）；「只有圖示」時不顯示瓦數
    private func updateDesktopStatusItem(_ button: NSStatusBarButton, watts: Double) {
        let text = "\(Int(watts.rounded())) W"
        let key = "desktop|\(text)|\(settings.display)"
        // 提示框不跟著比對鍵：滑鼠停著時跳過的更新，移開後下一次就補上（文字沒變不會重設）
        button.setLiveToolTip(String(localized: "系統耗電 \(Format.watts(watts))"))
        guard key != lastStatusKey else { return }
        lastStatusKey = key
        // 和 MacBook 的「78% 加電池圖示」一樣，數字在圖示左邊
        button.imagePosition = .imageTrailing
        button.image = settings.display == .percentOnly ? nil
            : NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: String(localized: "系統耗電"))
        button.title = settings.display == .iconOnly ? "" : text
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        let flowActive = store.estimates?.state == .charging && settings.display != .percentOnly
            && settings.chargingIconFlow && !settings.powerSavingActive && !sleeping
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if flowActive {
            if chargingIconFlow == nil {
                let flow = ChargingIconFlowView(frame: button.bounds)
                button.addSubview(flow)
                chargingIconFlow = flow
            }
            chargingIconFlow?.percent = store.snapshot?.percent ?? 0
            chargingIconFlow?.inlinePercent = settings.display == .iconPercentAndTime
            chargingIconFlow?.alphaValue = settings.chargingIconOpacity
            chargingIconFlow?.needsLayout = true
        } else {
            chargingIconFlow?.removeFromSuperview()
            chargingIconFlow = nil
        }
        if store.snapshot == nil, let desktop = store.desktop, let watts = desktop.systemWatts {
            updateDesktopStatusItem(button, watts: watts)
            return
        }
        guard let s = store.snapshot, let e = store.estimates else {
            guard lastStatusKey != "noBattery" else { return }
            // 桌上型 Mac（Mac mini、iMac 等）沒有電池：不要畫成空電池，免得看起來像沒電
            button.image = NSImage(systemSymbolName: "desktopcomputer", accessibilityDescription: String(localized: "這台 Mac 沒有電池"))
            button.title = ""
            button.setLiveToolTip(String(localized: "這台 Mac 沒有電池・點一下打開面板與設定"))
            lastStatusKey = "noBattery"
            return
        }
        let low = e.state == .discharging && s.percent <= settings.lowThreshold
        let minutes = e.state == .charging ? e.headlineToFull : e.headlineToEmpty
        let showsTime = settings.display == .iconAndTime || settings.display == .iconPercentAndTime
        let key = "\(s.percent)|\(e.state)|\(low)|\(settings.display)|\(showsTime ? minutes ?? -1 : 0)"
        // 提示框不跟著比對鍵：滑鼠停著時跳過的更新，移開後下一次就補上（文字沒變不會重設）
        button.setLiveToolTip(tooltip(s, e))
        guard key != lastStatusKey else { return }
        lastStatusKey = key

        let inlinePercent = settings.display == .iconPercentAndTime
        button.imagePosition = inlinePercent ? .imageLeading : .imageTrailing
        button.image = settings.display == .percentOnly ? nil : StatusIconRenderer.image(percent: s.percent, state: e.state,
            low: low, showsPercent: inlinePercent, chargingColor: settings.chargingIconColor,
            chargingTextColor: settings.chargingIconTextColor)
        let text: String
        switch settings.display {
        case .iconAndPercent:
            text = "\(s.percent)%"
        case .percentOnly:
            text = e.state == .charging ? "⚡\(s.percent)%" : "\(s.percent)%"
        case .iconOnly:
            text = ""
        case .iconAndTime, .iconPercentAndTime:
            let fallback = inlinePercent ? "—" : "\(s.percent)%"
            switch e.state {
            case .discharging: text = Format.clock(e.headlineToEmpty) ?? fallback
            case .charging: text = Format.clock(e.headlineToFull) ?? fallback
            case .full: text = inlinePercent ? String(localized: "已充飽") : fallback
            case .pluggedIdle: text = e.drainingOnAC ? (Format.clock(e.headlineToEmpty) ?? fallback) : (inlinePercent ? String(localized: "接電") : fallback)
            case .limitReached: text = inlinePercent ? String(localized: "已達上限") : fallback
            }
        }
        button.attributedTitle = NSAttributedString(
            string: text,
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)]
        )
        chargingIconFlow?.needsLayout = true
    }

    private func tooltip(_ s: BatterySnapshot, _ e: Estimates) -> String {
        switch e.state {
        case .discharging:
            return String(localized: "電池 \(s.percent)% · 剩餘 \(Format.duration(e.headlineToEmpty))")
        case .charging:
            if let limit = s.chargeLimit?.limit, s.percent < limit {
                return String(localized: "電池 \(s.percent)% · 充到 \(limit)% 還要 \(Format.duration(e.toLimit))")
            }
            return String(localized: "電池 \(s.percent)% · 充滿還要 \(Format.duration(e.toFull))")
        case .limitReached:
            return String(localized: "電池 \(s.percent)% · 已達充電上限 \(s.chargeLimit?.limit ?? 100)%")
        case .pluggedIdle, .full:
            return String(localized: "電池 \(s.percent)% · \(e.state.title)")
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showContextMenu()
        } else if combinedMenuBar, !(popover?.isShown == true && !strip.isShown) {
            strip.toggle()
        } else if let popover, popover.isShown {
            popover.closeNow()
        } else {
            showPopover(page: .main)
        }
    }

    /// anchor：面板指向的位置（預設是選單列的圖示，第二條狀態列打開時是上面的電池圖示）
    private func showPopover(page: PanelPage, anchor: NSView? = nil, behavior: NSPopover.Behavior = .transient) {
        guard let button = anchor ?? statusItem.button else { return }
        if let popover, popover.isShown {
            ui.page = page
            return
        }
        ui.page = page
        ui.isVisible = true
        store.panelVisible = true
        store.chargeLimit.panelOpened()
        refresh()
        // 面板每次打開才建立、關掉就釋放，關著時不會有任何 SwiftUI 畫面在背景更新
        let hosting = NSHostingController(rootView: RootView(store: store, settings: settings, ui: ui))
        hosting.sizingOptions = [.preferredContentSize]
        let popover = NSPopover()
        popover.behavior = store.adminCPU.authorizing ? .applicationDefined : behavior
        popover.delegate = self
        popover.contentViewController = hosting
        // 先算好尺寸再顯示，避免面板從 0 大小長出來
        popover.contentSize = hosting.view.fittingSize
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.allowInFullScreen()
        NSApp.activate()
        popover.contentViewController?.view.window?.makeKey()
        startOutsideClickMonitoring()
    }

    private static let clickMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

    private func startOutsideClickMonitoring() {
        stopOutsideClickMonitoring()
        // 其他 App、桌面的點擊
        if let global = NSEvent.addGlobalMonitorForEvents(matching: Self.clickMask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.closeForOutsideClick() }
        }) {
            outsideClickMonitors.append(global)
        }
        // 本 App 其他視窗（例如系統監控圖示的面板）的點擊；面板本身與這個圖示交給原本的處理
        if let local = NSEvent.addLocalMonitorForEvents(matching: Self.clickMask, handler: { [weak self] event in
            guard let self, let popover = self.popover else { return event }
            let inside = event.window === popover.contentViewController?.view.window
                || event.window === self.statusItem.button?.window
                || (self.strip.isShown && event.window === self.strip.window)
            if !inside { self.closeForOutsideClick() }
            return event
        }) {
            outsideClickMonitors.append(local)
        }
    }

    private func stopOutsideClickMonitoring() {
        outsideClickMonitors.forEach(NSEvent.removeMonitor)
        outsideClickMonitors.removeAll()
    }

    private func closeForOutsideClick() {
        // 管理員授權視窗是別的程序的視窗，點它不能把面板關掉
        guard let popover, popover.isShown, !store.adminCPU.authorizing else { return }
        popover.closeNow()
    }

    private func showContextMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: String(localized: "打開面板"), action: #selector(openPanel), keyEquivalent: "").target = self
        menu.addItem(withTitle: String(localized: "設定…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: String(localized: "結束\(AppEdition.appName)"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openPanel() {
        showPopover(page: .main)
    }

    @objc private func openSettings() {
        showSettings(nil)
    }

    /// 打開設定視窗；page 是要打開的頁面，nil 時維持上次的頁面
    private func showSettings(_ page: SettingsV2Page?) {
        popover?.closeNow(animated: false)
        settingsWindow.show(page: page)
    }

    private func showUpdateSettings() {
        popover?.closeNow(animated: false)
        settingsWindow.showUpdate()
    }

    // MARK: - NSPopoverDelegate

    func popoverWillShow(_ notification: Notification) {
        scheduleRefresh(every: interval)
        scheduleProcessCheck()
    }

    private func scheduleProcessCheck() {
        processTimer?.invalidate()
        processTimer = repeating(every: interval) { delegate in
            delegate.store.setProcessSampling(active: !delegate.sleeping && !delegate.unseen && delegate.ui.page == .main && delegate.ui.tab == .processes)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === popover else { return }
        stopOutsideClickMonitoring()
        store.panelVisible = false
        store.setHardwareSampling(active: false)
        store.setProcessSampling(active: false)
        processTimer?.invalidate()
        processTimer = nil
        scheduleRefresh(every: interval)
        ui.page = .main
        ui.isVisible = false
        // 等這次 delegate 回呼結束再釋放；這段時間若又打開新面板，不要動到它
        DispatchQueue.main.async { [weak self] in
            closed.contentViewController = nil
            if self?.popover === closed { self?.popover = nil }
        }
    }

    // MARK: - Login item

    /// 從 /Applications 啟動、而且這個位置還沒註冊過開機自啟動時（第一次安裝、App 改名或搬移）自動註冊。
    /// macOS 13 用 cdhash 辨認登入項目，新版覆蓋 App 後（cdhash 不同）系統會清掉登錄，所以 App 換了、登錄又不見時也再註冊一次；
    /// 同一份 App 在系統設定移除後不會被加回來。使用者在 App 的設定裡關掉後就不再自動開啟。
    private func registerLoginItemIfNeeded() {
        let defaults = UserDefaults.standard
        let path = Bundle.main.bundlePath
        guard LoginItem.isInApplications, !defaults.bool(forKey: LoginItem.disabledByUserKey) else { return }
        let identity = LoginItem.codeIdentity
        let moved = defaults.string(forKey: LoginItem.registeredPathKey) != path
        let replacedAndDropped = defaults.string(forKey: LoginItem.registeredCodeKey) != identity && LoginItem.status == .disabled
        guard moved || replacedAndDropped else { return }
        // 登錄成功才記下位置與 cdhash，失敗的話下次啟動會再試
        if (try? LoginItem.setEnabled(true)) != nil {
            defaults.set(path, forKey: LoginItem.registeredPathKey)
            defaults.set(identity, forKey: LoginItem.registeredCodeKey)
        }
    }
}
