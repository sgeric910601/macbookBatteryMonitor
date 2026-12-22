import Foundation

/// 測試用：排程只存在記憶體
final class MemoryChargingPlanStorage: ChargingPlanStorage {
    var saved: ChargingPlan?
    func load() -> ChargingPlan? { saved }
    func save(_ plan: ChargingPlan?) { saved = plan }
}

final class ChargingPlanTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        return calendar
    }

    private func date(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: text)!
    }

    private func input(_ now: Date, percent: Int, connected: Bool = true, limit: Int = 80, estimate: Int? = nil,
                       charging: Bool = false, paused: Bool = false, supported: Bool = true) -> ChargingPlanInput {
        ChargingPlanInput(now: now, percent: percent, connected: connected, limitSupported: supported, currentLimit: limit,
                          estimatedMinutes: estimate, isCharging: charging, systemPaused: paused)
    }

    func testScheduleDeadlines() {
        // 2026-10-13 是星期二
        let now = date("2026-10-13 21:00")
        XCTAssertNil(ChargingSchedule.once(now.addingTimeInterval(-60)).nextDeadline(after: now, calendar: calendar))
        XCTAssertEqual(ChargingSchedule.once(date("2026-10-14 08:00")).nextDeadline(after: now, calendar: calendar), date("2026-10-14 08:00"))
        // 上班日 8:00：星期二晚上的下一次是星期三早上
        let weekdays = ChargingSchedule.weekly(weekdays: [2, 3, 4, 5, 6], minuteOfDay: 8 * 60)
        XCTAssertEqual(weekdays.nextDeadline(after: now, calendar: calendar), date("2026-10-14 08:00"))
        // 只選星期一：跳到下週一
        XCTAssertEqual(ChargingSchedule.weekly(weekdays: [2], minuteOfDay: 7 * 60 + 30).nextDeadline(after: now, calendar: calendar),
                       date("2026-10-19 07:30"))
        XCTAssertNil(ChargingSchedule.weekly(weekdays: [], minuteOfDay: 480).nextDeadline(after: now, calendar: calendar))
        XCTAssertNil(ChargingSchedule.weekly(weekdays: [9], minuteOfDay: 480).nextDeadline(after: now, calendar: calendar))
        XCTAssertNil(ChargingSchedule.weekly(weekdays: [2], minuteOfDay: 24 * 60).nextDeadline(after: now, calendar: calendar))
    }

    func testRequiredMinutesIncludesSlowTopUp() {
        let now = date("2026-10-13 21:00")
        let plan = ChargingPlan(schedule: .once(date("2026-10-14 08:00")), deadline: date("2026-10-14 08:00"), targetPercent: 100,
                                holdPercent: 80, restoreLimit: 80, sleepStrategy: .readinessFirst, createdAt: now)
        // 沒有預估：每小時 20%，70→100 線性 90 分鐘，80% 以上的 2/3 乘 1.8 → 138 分鐘
        XCTAssertEqual(ChargingPlanEngine.requiredMinutes(plan, input(now, percent: 70)), 138)
        // 全部在 80% 以下不加
        var low = plan
        low.targetPercent = 80
        XCTAssertEqual(ChargingPlanEngine.requiredMinutes(low, input(now, percent: 60)), 60)
        // 有預估用預估：80→100 的 30 分鐘全部在 80% 以上 → 54 分鐘
        XCTAssertEqual(ChargingPlanEngine.requiredMinutes(plan, input(now, percent: 80, estimate: 30)), 54)
        XCTAssertEqual(ChargingPlanEngine.requiredMinutes(plan, input(now, percent: 100)), 0)
        // 保養上限不能高於目標，數值限制在 50–100
        let odd = ChargingPlan(schedule: .once(now), deadline: now, targetPercent: 120, holdPercent: 90, restoreLimit: 10,
                               sleepStrategy: .readinessFirst, createdAt: now)
        XCTAssertEqual(odd.targetPercent, 100)
        XCTAssertEqual(odd.restoreLimit, 50)
        let capped = ChargingPlan(schedule: .once(now), deadline: now, targetPercent: 85, holdPercent: 95, restoreLimit: 80,
                                  sleepStrategy: .readinessFirst, createdAt: now)
        XCTAssertEqual(capped.holdPercent, 85)
    }

    /// 電量已高於保養上限時不把上限降到電量以下（macOS 會先放電再充回來）：進位到 5% 一格，不超過完成目標
    func testHoldNeverBelowCurrentLevel() {
        let deadline = date("2026-10-15 03:24")
        let plan = ChargingPlan(schedule: .once(deadline), deadline: deadline, targetPercent: 100, holdPercent: 80,
                                restoreLimit: 95, sleepStrategy: .readinessFirst, createdAt: date("2026-10-15 00:24"))
        XCTAssertEqual(ChargingPlanEngine.holdLimit(plan, percent: 60), 80)
        XCTAssertEqual(ChargingPlanEngine.holdLimit(plan, percent: 80), 80)
        XCTAssertEqual(ChargingPlanEngine.holdLimit(plan, percent: 81), 85)
        XCTAssertEqual(ChargingPlanEngine.holdLimit(plan, percent: 93), 95)
        let decision = ChargingPlanEngine.evaluate(plan, input: input(date("2026-10-15 00:25"), percent: 93, limit: 95))
        XCTAssertEqual(decision.phase, .waiting)
        XCTAssertEqual(decision.desiredLimit, 95)
        // 完成目標是原本的上限（95%）：93% 時直接維持 95%，不會降到 80%
        var original = plan
        original.targetPercent = 95
        XCTAssertEqual(ChargingPlanEngine.holdLimit(original, percent: 93), 95)
        XCTAssertEqual(ChargingPlanEngine.holdLimit(original, percent: 98), 95)
    }

    func testEnginePhases() {
        let deadline = date("2026-10-14 08:00")
        let plan = ChargingPlan(schedule: .once(deadline), deadline: deadline, targetPercent: 100, holdPercent: 80,
                                restoreLimit: 80, sleepStrategy: .preciseWake, createdAt: date("2026-10-13 21:00"))
        // 80→100 沒有預估：線性 60 分鐘，全部在 80% 以上 → 108 分鐘，加 15 分鐘緩衝 → 5:57 開始
        var decision = ChargingPlanEngine.evaluate(plan, input: input(date("2026-10-13 23:00"), percent: 80))
        XCTAssertEqual(decision.phase, .waiting)
        XCTAssertEqual(decision.desiredLimit, 80)
        XCTAssertEqual(decision.requiredMinutes, 108)
        XCTAssertEqual(decision.startAt, date("2026-10-14 05:57"))
        XCTAssertEqual(decision.wakeAt, date("2026-10-14 05:56"))
        // 已經充好就不排喚醒（每週排程不會每天白白叫醒 Mac）
        XCTAssertNil(ChargingPlanEngine.evaluate(plan, input: input(date("2026-10-13 23:00"), percent: 100, limit: 100)).wakeAt)
        XCTAssertNil(ChargingPlanEngine.evaluate(plan, input: input(date("2026-10-13 23:00"), percent: 80, connected: false)).wakeAt)
        // 精準喚醒在 5:56 叫醒 Mac：醒來就提高上限，不等到 5:57（被叫醒的 Mac 可能十幾秒就又睡回去）
        decision = ChargingPlanEngine.evaluate(plan, input: input(date("2026-10-14 05:56").addingTimeInterval(5), percent: 80, limit: 80))
        XCTAssertEqual(decision.phase, .starting)
        XCTAssertEqual(decision.desiredLimit, 100)
        XCTAssertNil(decision.wakeAt)
        // 優先準時完成照開始時間
        var readiness = plan
        readiness.sleepStrategy = .readinessFirst
        decision = ChargingPlanEngine.evaluate(readiness, input: input(date("2026-10-14 05:56").addingTimeInterval(5), percent: 80, limit: 80))
        XCTAssertEqual(decision.phase, .waiting)
        XCTAssertNil(decision.wakeAt)
        // 到了開始時間：上限提高到目標，macOS 還沒開始充是「準備充電」
        decision = ChargingPlanEngine.evaluate(plan, input: input(date("2026-10-14 06:00"), percent: 80, limit: 80))
        XCTAssertEqual(decision.phase, .starting)
        XCTAssertEqual(decision.desiredLimit, 100)
        XCTAssertNil(decision.wakeAt)
        // 充到 84%、還要 72 分鐘：重新算的開始時間（6:33）比現在晚，但這一輪已經開始，不回到等待
        let charging = input(date("2026-10-14 06:30"), percent: 84, limit: 100, estimate: 40, charging: true)
        XCTAssertEqual(ChargingPlanEngine.evaluate(plan, input: charging).phase, .waiting)
        var started = plan
        started.startedFor = deadline
        decision = ChargingPlanEngine.evaluate(started, input: charging)
        XCTAssertEqual(decision.phase, .charging)
        XCTAssertEqual(decision.desiredLimit, 100)
        // 上限已經是目標卻沒在充：系統暫停
        decision = ChargingPlanEngine.evaluate(started, input: input(date("2026-10-14 06:30"), percent: 84, limit: 100, estimate: 40, paused: true))
        XCTAssertEqual(decision.phase, .systemPaused)
        // 趕不上：剩 30 分鐘還要 72 分鐘
        decision = ChargingPlanEngine.evaluate(plan, input: input(date("2026-10-14 07:30"), percent: 90, limit: 100, estimate: 40, charging: true))
        XCTAssertEqual(decision.phase, .late)
        XCTAssertEqual(decision.desiredLimit, 100)
        decision = ChargingPlanEngine.evaluate(plan, input: input(date("2026-10-14 07:50"), percent: 100, limit: 100))
        XCTAssertEqual(decision.phase, .ready)
        XCTAssertEqual(ChargingPlanEngine.evaluate(plan, input: input(date("2026-10-13 23:00"), percent: 80, connected: false)).phase, .unplugged)
        XCTAssertNil(ChargingPlanEngine.evaluate(plan, input: input(date("2026-10-13 23:00"), percent: 80, connected: false)).desiredLimit)
        XCTAssertEqual(ChargingPlanEngine.evaluate(plan, input: input(date("2026-10-13 23:00"), percent: 80, supported: false)).phase, .unsupported)
    }

    func testFullCycleWritesHoldThenTargetThenRestores() {
        let storage = MemoryChargingPlanStorage()
        var lines: [String] = []
        let controller = ChargingPlanController(storage: storage, calendar: calendar, log: { lines.append($0) })
        let now = date("2026-10-13 21:00")
        // 原本上限 90%、電量 78%：排程 8:00 前充到 100%，等待時維持 80%
        XCTAssertTrue(controller.start(.once(date("2026-10-14 08:00")), target: 100, hold: 80, currentLimit: 90,
                                       strategy: .readinessFirst, now: now))
        XCTAssertEqual(storage.saved?.restoreLimit, 90)
        XCTAssertEqual(controller.evaluate(input(now, percent: 78, limit: 90)), 80)
        // 寫入中不重複要求
        XCTAssertNil(controller.evaluate(input(now, percent: 78, limit: 90)))
        controller.writeFinished(target: 80, success: true, readBack: 80, now: now)
        XCTAssertEqual(storage.saved?.appliedLimit, 80)
        XCTAssertNil(controller.evaluate(input(now.addingTimeInterval(60), percent: 80, limit: 80)))
        XCTAssertEqual(controller.decision?.phase, .waiting)
        // 開始時間到了：提高到 100%
        let start = date("2026-10-14 06:30")
        XCTAssertEqual(controller.evaluate(input(start, percent: 80, limit: 80)), 100)
        controller.writeFinished(target: 100, success: true, readBack: 100, now: start)
        XCTAssertEqual(storage.saved?.startedFor, date("2026-10-14 08:00"))
        // 剛提高上限、macOS 還沒開始充（實測約 13 秒）：顯示準備充電，不是系統暫停；超過 2 分鐘還沒充才算系統暫停
        _ = controller.evaluate(input(start.addingTimeInterval(13), percent: 85, limit: 100, estimate: 30, paused: true))
        XCTAssertEqual(controller.decision?.phase, .starting)
        _ = controller.evaluate(input(start.addingTimeInterval(150), percent: 85, limit: 100, estimate: 30, paused: true))
        XCTAssertEqual(controller.decision?.phase, .systemPaused)
        XCTAssertNil(controller.evaluate(input(start.addingTimeInterval(60), percent: 86, limit: 100, estimate: 30, charging: true)))
        XCTAssertEqual(controller.decision?.phase, .charging)
        // 充好了：通知一次
        let done = date("2026-10-14 07:40")
        XCTAssertNil(controller.evaluate(input(done, percent: 100, limit: 100)))
        XCTAssertEqual(controller.takeNotification(), .ready)
        XCTAssertNil(controller.takeNotification())
        // 重開 App 也不會再通知
        let reloaded = ChargingPlanController(storage: storage, calendar: calendar, log: { _ in })
        _ = reloaded.evaluate(input(done.addingTimeInterval(60), percent: 100, limit: 100))
        XCTAssertNil(reloaded.takeNotification())
        // 拔掉電源：還原原本的 90%，寫入成功才結束排程
        XCTAssertEqual(controller.evaluate(input(date("2026-10-14 08:10"), percent: 100, connected: false, limit: 100)), 90)
        XCTAssertTrue(storage.saved?.restoring == true)
        controller.writeFinished(target: 90, success: true, readBack: 90)
        XCTAssertNil(controller.plan)
        XCTAssertNil(storage.saved)
        XCTAssertTrue(lines.contains { $0.contains("排程結束") })
    }

    func testFailedWritesRetryAfterAMinute() {
        let controller = ChargingPlanController(storage: MemoryChargingPlanStorage(), calendar: calendar, log: { _ in })
        let now = date("2026-10-13 21:00")
        controller.start(.once(date("2026-10-14 08:00")), target: 100, hold: 80, currentLimit: 100, strategy: .readinessFirst, now: now)
        XCTAssertEqual(controller.evaluate(input(now, percent: 70, limit: 100)), 80)
        controller.writeFinished(target: 80, success: false, readBack: 100, now: now)
        XCTAssertTrue(controller.writeError != nil)
        XCTAssertNil(controller.evaluate(input(now.addingTimeInterval(30), percent: 70, limit: 100)))
        XCTAssertEqual(controller.evaluate(input(now.addingTimeInterval(61), percent: 70, limit: 100)), 80)
        controller.writeFinished(target: 80, success: true, readBack: 80, now: now.addingTimeInterval(61))
        XCTAssertNil(controller.writeError)
        // 還原失敗也保留排程，稍後重試
        XCTAssertEqual(controller.cancel(input(now.addingTimeInterval(120), percent: 70, limit: 80)), 100)
        controller.writeFinished(target: 100, success: false, readBack: 80, now: now.addingTimeInterval(120))
        XCTAssertTrue(controller.plan?.restoring == true)
        XCTAssertNil(controller.evaluate(input(now.addingTimeInterval(150), percent: 70, limit: 80)))
        XCTAssertEqual(controller.evaluate(input(now.addingTimeInterval(181), percent: 70, limit: 80)), 100)
        controller.writeFinished(target: 100, success: true, readBack: 100, now: now.addingTimeInterval(181))
        XCTAssertNil(controller.plan)
    }

    func testUserChangesEndThePlanWithoutRestoring() {
        let storage = MemoryChargingPlanStorage()
        let controller = ChargingPlanController(storage: storage, calendar: calendar, log: { _ in })
        let now = date("2026-10-13 21:00")
        controller.start(.once(date("2026-10-14 08:00")), target: 100, hold: 80, currentLimit: 100, strategy: .readinessFirst, now: now)
        XCTAssertEqual(controller.evaluate(input(now, percent: 70, limit: 100)), 80)
        controller.writeFinished(target: 80, success: true, readBack: 80, now: now)
        // 在系統設定改成 95%：結束排程，不改回去
        XCTAssertNil(controller.evaluate(input(now.addingTimeInterval(60), percent: 70, limit: 95)))
        XCTAssertNil(controller.plan)
        XCTAssertNil(storage.saved)
        // 在面板拖動滑桿：同樣結束
        controller.start(.once(date("2026-10-14 08:00")), target: 100, hold: 80, currentLimit: 95, strategy: .readinessFirst, now: now)
        controller.userChangedLimit(to: 85)
        XCTAssertNil(controller.plan)
        // 取代排程時沿用第一次記下的原本上限
        controller.start(.once(date("2026-10-14 08:00")), target: 100, hold: 80, currentLimit: 95, strategy: .readinessFirst, now: now)
        controller.start(.once(date("2026-10-14 09:00")), target: 100, hold: 80, currentLimit: 80, strategy: .readinessFirst, now: now)
        XCTAssertEqual(controller.plan?.restoreLimit, 95)
    }

    func testSleepStrategies() {
        let now = date("2026-10-13 23:00")
        let controller = ChargingPlanController(storage: MemoryChargingPlanStorage(), calendar: calendar, log: { _ in })
        controller.start(.once(date("2026-10-14 08:00")), target: 100, hold: 80, currentLimit: 80, strategy: .readinessFirst, now: now)
        // 優先準時完成：睡眠前還在等待就先提高到目標
        XCTAssertNil(controller.evaluate(input(now, percent: 80, limit: 80)))
        XCTAssertEqual(controller.evaluate(input(now, percent: 80, limit: 80), event: .willSleep), 100)
        controller.writeFinished(target: 100, success: true, readBack: 100, now: now)
        // 醒來後還在等待：回到保養上限，但已經充到 84%，維持在 85%，不先放電到 80%
        XCTAssertEqual(controller.evaluate(input(now.addingTimeInterval(3600), percent: 84, limit: 100), event: .didWake), 85)
        controller.writeFinished(target: 85, success: true, readBack: 85, now: now.addingTimeInterval(3600))
        // 精準喚醒：已經排好喚醒就維持保養上限；喚醒沒排好時退回優先準時完成
        controller.setSleepStrategy(.preciseWake)
        XCTAssertNil(controller.evaluate(input(now.addingTimeInterval(3700), percent: 84, limit: 85), event: .willSleep, preciseWakeReady: true))
        XCTAssertEqual(controller.evaluate(input(now.addingTimeInterval(3700), percent: 84, limit: 85), event: .willSleep, preciseWakeReady: false), 100)
    }

    func testWeeklyPlanMovesToNextDeadline() {
        let storage = MemoryChargingPlanStorage()
        let controller = ChargingPlanController(storage: storage, calendar: calendar, log: { _ in })
        let now = date("2026-10-13 21:00")
        controller.start(.weekly(weekdays: [2, 3, 4, 5, 6], minuteOfDay: 8 * 60), target: 100, hold: 80, currentLimit: 80,
                         strategy: .readinessFirst, now: now)
        XCTAssertEqual(controller.plan?.deadline, date("2026-10-14 08:00"))
        XCTAssertEqual(controller.evaluate(input(date("2026-10-14 06:30"), percent: 85, limit: 80)), 100)
        controller.writeFinished(target: 100, success: true, readBack: 100)
        _ = controller.evaluate(input(date("2026-10-14 07:50"), percent: 100, limit: 100))
        XCTAssertEqual(controller.takeNotification(), .ready)
        // 過了完成時間且已充好：換到星期四；新的一輪還沒提高過上限，不會馬上又通知
        _ = controller.evaluate(input(date("2026-10-14 08:05"), percent: 100, limit: 100))
        XCTAssertEqual(controller.plan?.deadline, date("2026-10-15 08:00"))
        XCTAssertNil(controller.takeNotification())
        // 每週排程拔電不會結束
        _ = controller.evaluate(input(date("2026-10-14 09:00"), percent: 97, connected: false, limit: 100))
        XCTAssertTrue(controller.plan != nil)
        XCTAssertTrue(controller.plan?.restoring == false)
    }

    func testOnceExpiresTwoHoursAfterDeadline() {
        let controller = ChargingPlanController(storage: MemoryChargingPlanStorage(), calendar: calendar, log: { _ in })
        let now = date("2026-10-13 21:00")
        controller.start(.once(date("2026-10-14 08:00")), target: 100, hold: 80, currentLimit: 90, strategy: .readinessFirst, now: now)
        // 95% 還要 27 分鐘，7:18 才開始；之前維持保養上限，但電量已經 95%，維持 95%、不先放電
        XCTAssertEqual(controller.evaluate(input(date("2026-10-14 07:00"), percent: 95, limit: 90)), 95)
        controller.writeFinished(target: 95, success: true, readBack: 95)
        XCTAssertEqual(controller.evaluate(input(date("2026-10-14 07:30"), percent: 95, limit: 95)), 100)
        controller.writeFinished(target: 100, success: true, readBack: 100)
        // 一直沒拔電：完成時間後 2 小時還原
        XCTAssertNil(controller.evaluate(input(date("2026-10-14 09:30"), percent: 100, limit: 100)))
        XCTAssertEqual(controller.evaluate(input(date("2026-10-14 10:01"), percent: 100, limit: 100)), 90)
    }

    func testLateNotificationAndQuietReadyAtCreation() {
        let controller = ChargingPlanController(storage: MemoryChargingPlanStorage(), calendar: calendar, log: { _ in })
        let now = date("2026-10-13 21:00")
        // 建立時就已經達到目標：不通知
        controller.start(.once(date("2026-10-13 23:00")), target: 80, hold: 80, currentLimit: 80, strategy: .readinessFirst, now: now)
        _ = controller.evaluate(input(now, percent: 85, limit: 80))
        XCTAssertEqual(controller.decision?.phase, .ready)
        XCTAssertNil(controller.takeNotification())
        // 一小時後要從 40% 充到 100%：可能延遲，只通知一次
        controller.start(.once(now.addingTimeInterval(3600)), target: 100, hold: 80, currentLimit: 80, strategy: .readinessFirst, now: now)
        XCTAssertEqual(controller.evaluate(input(now, percent: 40, limit: 80)), 100)
        XCTAssertEqual(controller.decision?.phase, .late)
        XCTAssertEqual(controller.takeNotification(), .late)
        XCTAssertNil(controller.takeNotification())
    }

    func testForecastBeforeCreatingAPlan() {
        // 每小時 30%：65→80 要 30 分鐘，80→100 變慢（每小時 30/1.8 ≈ 16.7%）要 72 分鐘，共 102 分鐘
        var forecast = ChargingForecast.make(percent: 65, target: 100, minutesAvailable: 60, percentPerHour: 30)
        XCTAssertEqual(forecast.neededMinutes, 102)
        XCTAssertTrue(!forecast.onTime)
        // 一小時：前 30 分鐘到 80%，之後 30 分鐘約 +8% → 88%
        XCTAssertEqual(forecast.reachablePercent, 88)
        forecast = ChargingForecast.make(percent: 65, target: 100, minutesAvailable: 120, percentPerHour: 30)
        XCTAssertTrue(forecast.onTime)
        XCTAssertEqual(forecast.reachablePercent, 100)
        // 80% 以下的目標不必算變慢
        forecast = ChargingForecast.make(percent: 50, target: 80, minutesAvailable: 30, percentPerHour: 60)
        XCTAssertEqual(forecast.neededMinutes, 30)
        XCTAssertTrue(forecast.onTime)
        // 已經在 80% 以上
        forecast = ChargingForecast.make(percent: 85, target: 90, minutesAvailable: 10, percentPerHour: 30)
        XCTAssertEqual(forecast.neededMinutes, 18)
        XCTAssertEqual(forecast.reachablePercent, 87)
    }

    func testChargingRateFromHistory() {
        let start = date("2026-10-13 20:00")
        var samples: [HistorySample] = []
        // 每 10 分鐘 +5%（每小時 30%），中間一段斷了 2 小時不算，用電池的時段不算
        for i in 0..<6 {
            samples.append(HistorySample(t: start.addingTimeInterval(Double(i) * 600), pct: 50 + i * 5, watts: nil, plugged: true, charging: true))
        }
        samples.append(HistorySample(t: start.addingTimeInterval(3 * 3600), pct: 90, watts: nil, plugged: true, charging: true))
        samples.append(HistorySample(t: start.addingTimeInterval(3 * 3600 + 600), pct: 85, watts: nil, plugged: false, charging: false))
        let rate = ChargingRateEstimator.percentPerHour(samples: samples, now: start.addingTimeInterval(4 * 3600))
        XCTAssertEqual(rate.map { Int($0.rounded()) }, 30)
        XCTAssertNil(ChargingRateEstimator.percentPerHour(samples: Array(samples.prefix(1)), now: start))
        // 實際的歷史是每分鐘一筆、電量是整數：每 2 分鐘 +1%（每小時 30%），不能只算電量有上升的那幾分鐘（會變成每小時 60%）
        let minute = (0...60).map { i in
            HistorySample(t: start.addingTimeInterval(Double(i) * 60), pct: 50 + i / 2, watts: nil, plugged: true, charging: true)
        }
        XCTAssertEqual(ChargingRateEstimator.percentPerHour(samples: minute, now: start.addingTimeInterval(3600)).map { Int($0.rounded()) }, 30)
        // 太短的充電（不到 10 分鐘或不到 3%）不採用
        XCTAssertNil(ChargingRateEstimator.percentPerHour(samples: Array(minute.prefix(6)), now: start.addingTimeInterval(3600)))
    }

    func testDailyRecap() {
        let midnight = date("2026-10-13 00:00")
        func sample(_ minutes: Int, _ pct: Int, _ plugged: Bool) -> HistorySample {
            HistorySample(t: midnight.addingTimeInterval(Double(minutes) * 60), pct: pct, watts: nil, plugged: plugged, charging: plugged)
        }
        var samples = [sample(-10, 60, true)]
        // 0:00–8:00 接電 60→80（中間在 80 附近 ±1 跳動不重複算）
        samples += stride(from: 0, through: 480, by: 10).map { sample($0, min(80, 60 + $0 / 20), true) }
        samples += [sample(490, 79, true), sample(500, 80, true)]
        // 8:30 拔電，用到 12:00 剩 50%
        samples += stride(from: 510, through: 720, by: 10).map { sample($0, 80 - ($0 - 510) / 7, false) }
        // 12:10 接電 30 分鐘到 60%
        samples += [sample(730, 50, true), sample(760, 60, true)]
        // 13:00 再拔電用到 14:00
        samples += stride(from: 780, through: 840, by: 10).map { sample($0, 60 - ($0 - 780) / 10, false) }
        let recap = DailyBatteryRecap.make(samples: samples, day: midnight.addingTimeInterval(15 * 3600), calendar: calendar)
        XCTAssertEqual(recap.startPercent, 60)
        XCTAssertEqual(recap.endPercent, 54)
        XCTAssertEqual(recap.plugInCount, 1)
        XCTAssertEqual(recap.chargedPercent, 30)
        XCTAssertEqual(recap.usedPercent, 36)
        XCTAssertEqual(recap.netChange, -6)
        // 8:30–12:10 共 220 分鐘、13:00–14:00 共 60 分鐘
        XCTAssertEqual(recap.unpluggedMinutes, 280)
        XCTAssertEqual(recap.longestUnpluggedMinutes, 220)
        // 標成沒插電的樣本後面隔了很久（睡眠）不算用電池時間
        let sleepy = [sample(0, 80, false), sample(1, 80, false), sample(200, 80, false)]
        XCTAssertEqual(DailyBatteryRecap.make(samples: sleepy, day: midnight, calendar: calendar).unpluggedMinutes, 1)
        // 接著電源、中間夾一筆沒插電的紀錄再斷很久：空檔不算用電池
        let blip = [sample(0, 80, true), sample(1, 80, false), sample(200, 80, true)]
        XCTAssertEqual(DailyBatteryRecap.make(samples: blip, day: midnight, calendar: calendar).unpluggedMinutes, 0)
        // 剛好 12 分鐘還算
        let edge = [sample(0, 80, false), sample(12, 79, false), sample(25, 78, false)]
        XCTAssertEqual(DailyBatteryRecap.make(samples: edge, day: midnight, calendar: calendar).unpluggedMinutes, 12)
        // 沒有紀錄、或桌上型 Mac
        XCTAssertNil(DailyBatteryRecap.make(samples: [], day: midnight, calendar: calendar).startPercent)
        XCTAssertNil(DailyBatteryRecap.make(samples: [HistorySample(t: midnight, pct: -1, watts: 30, plugged: true, charging: false)],
                                            day: midnight, calendar: calendar).startPercent)
    }

    func testDailyRecapEnergyAndWeek() {
        let midnight = date("2026-10-13 00:00")
        func sample(_ minutes: Int, _ watts: Double?, day: Int = 0) -> HistorySample {
            HistorySample(t: midnight.addingTimeInterval(Double(day * 1440 + minutes) * 60), pct: 50, watts: watts, plugged: true, charging: false)
        }
        // 0:00–1:00 每分鐘 20 W → 20 Wh；接著睡 5 小時（只算 3 分鐘 20 W = 1 Wh）；6:00–6:30 10 W → 5 Wh
        var samples = (0...60).map { sample($0, 20) }
        samples += (360...390).map { sample($0, 10) }
        let today = DailyBatteryRecap.make(samples: samples, day: midnight, calendar: calendar)
        XCTAssertTrue(abs((today.energyWh ?? -1) - (26)) < 0.001)
        // 沒有功率資料（pmset 回填）時是 nil，不是 0
        XCTAssertNil(DailyBatteryRecap.make(samples: (0...10).map { sample($0, nil) }, day: midnight, calendar: calendar).energyWh)
        // 讀不到功率時寫進歷史的 0 W 也不算，不會顯示成「0 Wh」
        XCTAssertNil(DailyBatteryRecap.make(samples: (0...10).map { sample($0, 0) }, day: midnight, calendar: calendar).energyWh)
        // 隔天 0:00–0:30 30 W → 15 Wh（前一天最後一筆之後沒有紀錄，不往後延伸）
        samples += (0...30).map { sample($0, 30, day: 1) }
        let week = DailyBatteryRecap.days(samples: samples, endingOn: midnight.addingTimeInterval(86400 + 3600), calendar: calendar)
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.last?.day, midnight.addingTimeInterval(86400))
        XCTAssertNil(week[0].recap.startPercent)
        XCTAssertTrue(abs((week[6].recap.energyWh ?? -1) - (15)) < 0.001)
        let total = DailyBatteryRecap.total(week.map(\.recap))
        XCTAssertTrue(abs((total.energyWh ?? -1) - (26 + 15)) < 0.001)
        XCTAssertEqual(total.startPercent, 50)
        XCTAssertNil(DailyBatteryRecap.total([DailyBatteryRecap(), DailyBatteryRecap()]).energyWh)
        // 午夜前 1 分鐘的紀錄延續到午夜後第一筆（0:02）：2 分鐘 × 60 W = 2 Wh；前一筆太舊時不延續
        let late = [sample(-1, 60), sample(2, 60)]
        XCTAssertTrue(abs((DailyBatteryRecap.make(samples: late, day: midnight, calendar: calendar).energyWh ?? -1) - 2) < 0.001)
        XCTAssertNil(DailyBatteryRecap.make(samples: [sample(-60, 60), sample(2, 60)], day: midnight, calendar: calendar).energyWh)
    }

    func testDesktopEnergyRecap() {
        let midnight = date("2026-10-13 00:00")
        // 桌上型 Mac 的紀錄沒有電量（pct = -1）
        func sample(_ minutes: Int, _ watts: Double?, day: Int = 0) -> HistorySample {
            HistorySample(t: midnight.addingTimeInterval(Double(day * 1440 + minutes) * 60), pct: -1, watts: watts, plugged: true, charging: false)
        }
        // 0:00–1:00 每分鐘 30 W → 30 Wh；睡 5 小時只算 3 分鐘 30 W = 1.5 Wh；6:00–6:30 15 W → 7.5 Wh
        var samples = (0...60).map { sample($0, 30) }
        samples += (360...390).map { sample($0, 15) }
        let today = DailyEnergyRecap.make(samples: samples, day: midnight, calendar: calendar)
        XCTAssertTrue(abs((today.energyWh ?? -1) - 39) < 0.001)
        XCTAssertEqual(today.activeMinutes, 60 + 3 + 30)
        XCTAssertTrue(abs((today.averageWatts ?? -1) - 39 * 60 / 93) < 0.001)
        XCTAssertEqual(today.peakWatts, 30)
        XCTAssertEqual(today.lowestWatts, 15)
        // 筆電的電量回顧不會把桌上型的紀錄算進去
        XCTAssertNil(DailyBatteryRecap.make(samples: samples, day: midnight, calendar: calendar).energyWh)
        // 沒有功率或只有 0 W：用電、平均都是 nil，不顯示成 0
        let empty = DailyEnergyRecap.make(samples: (0...10).map { sample($0, 0) }, day: midnight, calendar: calendar)
        XCTAssertNil(empty.energyWh)
        XCTAssertNil(empty.averageWatts)
        XCTAssertNil(empty.peakWatts)
        XCTAssertEqual(empty.activeMinutes, 0)
        // 隔天 0:00–0:20 60 W → 20 Wh；近 7 天合計
        samples += (0...20).map { sample($0, 60, day: 1) }
        let week = DailyEnergyRecap.days(samples: samples, endingOn: midnight.addingTimeInterval(86400 + 3600), calendar: calendar)
        XCTAssertEqual(week.count, 7)
        XCTAssertNil(week[0].recap.energyWh)
        let total = DailyEnergyRecap.total(week.map(\.recap))
        XCTAssertTrue(abs((total.energyWh ?? -1) - 59) < 0.001)
        XCTAssertEqual(total.activeMinutes, 93 + 20)
        XCTAssertEqual(total.peakWatts, 60)
        XCTAssertEqual(total.lowestWatts, 15)
        XCTAssertNil(DailyEnergyRecap.total([DailyEnergyRecap(), DailyEnergyRecap()]).energyWh)
        // 午夜前一筆 100 W 延續到 0:02：用電算進今天，但最高耗電只看今天自己的紀錄
        let carried = DailyEnergyRecap.make(samples: [sample(-1, 100), sample(2, 30), sample(3, 30)], day: midnight, calendar: calendar)
        XCTAssertTrue(abs((carried.energyWh ?? -1) - (100 * 2 + 30) / 60) < 0.001)
        XCTAssertEqual(carried.peakWatts, 30)
        // 只有一筆紀錄：沒有用電，最高／最低也是 nil
        let single = DailyEnergyRecap.make(samples: [sample(600, 40)], day: midnight, calendar: calendar)
        XCTAssertNil(single.energyWh)
        XCTAssertNil(single.peakWatts)
        XCTAssertNil(single.lowestWatts)
    }

    func testWakePolicy() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(ChargingWakePolicy.isAllowed(now.timeIntervalSince1970 + 61, now: now))
        XCTAssertTrue(!ChargingWakePolicy.isAllowed(now.timeIntervalSince1970 + 30, now: now))
        XCTAssertTrue(!ChargingWakePolicy.isAllowed(now.timeIntervalSince1970 + 8 * 24 * 3600, now: now))
        XCTAssertTrue(!ChargingWakePolicy.isAllowed(.nan, now: now))
        XCTAssertTrue(!ChargingWakePolicy.isAllowed(.infinity, now: now))
        XCTAssertTrue(ChargingWakePolicy.shouldReplace(existing: nil, with: now))
        XCTAssertTrue(!ChargingWakePolicy.shouldReplace(existing: now, with: now.addingTimeInterval(120)))
        XCTAssertTrue(ChargingWakePolicy.shouldReplace(existing: now, with: now.addingTimeInterval(-600)))
        XCTAssertTrue(ChargingWakePolicy.keepsHelper(cpuSampling: false, chargingWake: true))
        XCTAssertTrue(!ChargingWakePolicy.keepsHelper(cpuSampling: false, chargingWake: false))
    }
}
