import AppKit
import CPUPowerShared
import UserNotifications

if CommandLine.arguments.contains("--selftest-xdr") {
    let passed: Bool = MainActor.assumeIsolated { runXDRSelfTest() }
    exit(passed ? 0 : 1)
}

// 開發用的自我測試多半在背景執行、最後被結束：輸出改成逐行寫出，才不會留在緩衝區裡遺失
if CommandLine.arguments.contains(where: { $0.hasPrefix("--selftest") }) {
    setvbuf(stdout, nil, _IOLBF, 0)
}

/// 開發用：印出 App 選到的介面語言與幾個代表字串（Scripts/test-localization.sh 用 -AppleLanguages 檢查）
if CommandLine.arguments.contains("--selftest-l10n") {
    MainActor.assumeIsolated {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        LocalizationSelfTest.run()
    }
    exit(0)
}

if CommandLine.arguments.contains("--dump-monitors") {
    MainActor.assumeIsolated { MonitorDebug.dump() }
    exit(0)
}

/// 開發用：讀一次周邊設備電量（含所有藍牙設備）並印出
if CommandLine.arguments.contains("--dump-peripherals") {
    let start = Date()
    let services = PeripheralReader.hidServices()
    let audio = PeripheralReader.bluetoothAudioConnected()
    // 藍牙低功耗設備（羅技、Razer 等）：要從 .app 啟動才會用這個 App 的藍牙權限；最多等 6 秒讀到電量
    if !BLEBatteryReader.denied {
        // 等型號讀完再列出，診斷輸出才看得到機型
        BLEBatteryReader.shared.setHoldUntilModel(true)
        BLEBatteryReader.shared.start()
        let deadline = Date().addingTimeInterval(11)
        while Date() < deadline, BLEBatteryReader.shared.currentReadings().isEmpty { Thread.sleep(forTimeInterval: 0.3) }
    }
    print("藍牙權限：\(BLEBatteryReader.authorized ? "已允許" : BLEBatteryReader.denied ? "已拒絕" : "尚未決定")・藍牙低功耗電量 \(BLEBatteryReader.shared.currentReadings().count) 個")
    let devices = PeripheralReader.read(includeAllBluetooth: true)
    print("HID 電量服務 \(services.count) 個・藍牙音訊裝置連線中：\(audio)・耗時 \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    for device in devices {
        print("\(device.name)（\(device.kind.rawValue)）\(device.lowest.map { "\($0)%" } ?? "—") \([device.modelName, device.detailText].compactMap { $0 }.joined(separator: " "))")
    }
    if devices.isEmpty { print("沒有連線中、會回報電量的周邊設備") }
    exit(0)
}

/// 檢查智慧充電：印出排程、目前的系統充電上限與電量、排定的喚醒事件，以及最近的事件紀錄（只讀，不寫入任何設定）。
/// 要執行 .app 裡的執行檔，才會讀到 App 的設定
if CommandLine.arguments.contains("--charging-plan-status") {
    if let plan = DefaultsChargingPlanStorage().load() {
        print("排程：\(plan.schedule.isWeekly ? "每週" : "一次")，\(plan.deadline.formatted(date: .abbreviated, time: .standard)) 前充到 \(plan.targetPercent)%，"
              + "保養上限 \(plan.holdPercent)%，原本上限 \(plan.restoreLimit)%，睡眠策略 \(plan.sleepStrategy.title)"
              + (plan.restoring ? "（還原中）" : "") + (plan.completedAt.map { "，已於 \($0.formatted(date: .omitted, time: .standard)) 達到目標" } ?? ""))
    } else {
        print("排程：沒有")
    }
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        let reading = await PowerUIChargeLimit().read()
        print("系統充電上限：\(reading.map { "\($0.limit)%（\($0.enabled ? "套用中" : "暫時沒有套用")），可選 \($0.options.map(String.init).joined(separator: "、"))" } ?? "讀不到")")
        done.signal()
    }
    done.wait()
    if let s = BatteryReader.read(includeTemperature: false) {
        print("電量：\(s.percent)%・\(s.externalConnected ? "接著電源" : "使用電池")・\(s.isCharging ? "充電中" : "沒在充電")")
    }
    let sched = Shell.runSync("/usr/bin/pmset", ["-g", "sched"]) ?? ""
    let wakes = sched.split(separator: "\n").filter { $0.contains(CPUHelperConstants.chargingWakeIdentifier) }
    print("精準喚醒事件：\(wakes.isEmpty ? "沒有" : wakes.map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "；"))")
    print("事件紀錄：\(ChargingPlanLog.shared.url.path)")
    for line in ChargingPlanLog.shared.tail(25) { print("  \(line)") }
    exit(0)
}

/// 開發用：每秒印一份感測器表格，可接次數，例如 --dump-sensors 10
if let index = CommandLine.arguments.firstIndex(of: "--dump-sensors") {
    let next = CommandLine.arguments.dropFirst(index + 1).first
    SensorDump.run(count: min(600, max(1, next.flatMap { Int($0) } ?? 1)))
    exit(0)
}

/// 開發用：印出這個 App 的通知權限（要執行 .app 裡的執行檔，系統才認得是哪個 App）
if CommandLine.arguments.contains("--notification-status") {
    let done = DispatchSemaphore(value: 0)
    UNUserNotificationCenter.current().getNotificationSettings { settings in
        // l10n-ignore: --notification-status 的開發用輸出
        let status = ["尚未詢問", "已拒絕", "已允許", "暫時允許", "短暫允許"]
        let style = ["無", "橫幅", "提示"]  // l10n-ignore: 開發用輸出
        let toggle = ["不支援", "關閉", "開啟"]  // l10n-ignore: 開發用輸出
        print("通知權限：\(status[safe: settings.authorizationStatus.rawValue])")
        print("提示樣式：\(style[safe: settings.alertStyle.rawValue])・橫幅／提示：\(toggle[safe: settings.alertSetting.rawValue])・通知中心：\(toggle[safe: settings.notificationCenterSetting.rawValue])・聲音：\(toggle[safe: settings.soundSetting.rawValue])")
        done.signal()
    }
    done.wait()
    exit(0)
}

if CommandLine.arguments.contains("--dump-hardware") {
    DumpCommand.runHardware()
    exit(0)
}

if CommandLine.arguments.contains("--dump") {
    DumpCommand.run()
    exit(0)
}

if CommandLine.arguments.contains("--selftest-scroll") {
    MainActor.assumeIsolated { ScrollDirection.shared.selfTest() }
    exit(0)
}

// 開發用：用一鍵更新的流程從本機的 DMG 取出 App 並驗證（版本號要和這個 App 相同），不安裝
if let index = CommandLine.arguments.firstIndex(of: "--selftest-dmg"), index + 1 < CommandLine.arguments.count {
    let dmg = URL(fileURLWithPath: CommandLine.arguments[index + 1])
    let version = AppVersion.current()
    let release = ReleaseInfo(tag: "v" + version.numbers.map(String.init).joined(separator: "."), version: version.numbers,
                              pageURL: dmg, assetName: dmg.lastPathComponent, assetURL: dmg, assetSize: 0, checksumURL: nil,
                              beta: version.beta)
    let work = FileManager.default.temporaryDirectory.appendingPathComponent("selftest-dmg-\(UUID().uuidString)")
    var passed = false
    do {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let app = try Updater.unpack(dmg, release: release, into: work)
        print("selftest: DMG 取出並驗證通過 \(app.lastPathComponent)")
        passed = true
    } catch {
        print("selftest: DMG 失敗 \((error as? Updater.UpdateError)?.message ?? error.localizedDescription)")
    }
    try? FileManager.default.removeItem(at: work)
    exit(passed ? 0 : 1)
}

// 開發用：`--selftest-location` 印出 App 從哪裡執行、該改從哪裡執行；加 `relaunch` 就照啟動時按下按鈕的流程做
// （拷貝或確認簽章、清掉隔離標記，這個行程結束後從那裡打開），不跳出詢問。
// 加一個 App 的路徑則只檢查那個位置（例如另一個正在暫存位置執行的 App 的路徑），印出原本的位置
if let index = CommandLine.arguments.firstIndex(of: "--selftest-location") {
    if let path = CommandLine.arguments.dropFirst(index + 1).first, path != "relaunch" {
        let url = URL(fileURLWithPath: path)
        let problem = AppLocation.problem(for: url)
        print("selftest: \(path)：\(problem == .translocated ? "暫存位置" : problem == .diskImage ? "DMG" : "一般位置")，"
              + "原本的位置 \(AppLocation.originalURL(of: url)?.path ?? "—")")
        exit(0)
    }
    MainActor.assumeIsolated {
        guard let problem = AppLocation.problem() else {
            print("selftest: 從一般位置執行 \(Bundle.main.bundlePath)")
            exit(0)
        }
        let target = AppLocation.preferredURL(for: problem)
        let installed = AppLocation.installedVersion(at: target)?.text
        let install = AppLocation.needsInstall(problem, at: target)
        print("selftest: \(problem == .diskImage ? "從 DMG 執行" : "從暫存位置執行") \(Bundle.main.bundlePath)")
        print("selftest: 原本的位置 \(AppLocation.originalURL()?.path ?? "—")、改從 \(target.path)（那裡的版本 \(installed ?? "沒有")）、\(install ? "要先拷貝這一版過去" : "直接打開")")
        guard CommandLine.arguments.dropFirst(index + 1).first == "relaunch" else { exit(0) }
        do {
            try AppLocation.relaunch(at: target, installing: install)
            print("selftest: 已安排重新打開")
            exit(0)
        } catch {
            print("selftest: 失敗 \((error as? AppLocation.LocationError)?.message ?? error.localizedDescription)")
            exit(1)
        }
    }
}

if let index = CommandLine.arguments.firstIndex(of: "--screenshots"), index + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        ScreenshotCommand.run(directory: CommandLine.arguments[index + 1])
    }
    exit(0)
}

if let index = CommandLine.arguments.firstIndex(of: "--snapshot"), index + 1 < CommandLine.arguments.count {
    MainActor.assumeIsolated {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        SnapshotCommand.run(directory: CommandLine.arguments[index + 1])
    }
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

private extension Array where Element == String {
    subscript(safe index: Int) -> String { indices.contains(index) ? self[index] : "未知（\(index)）" }  // l10n-ignore: 開發用輸出
}
