import Foundation

/// 「回顧」分頁：從電量歷史算出某一天用掉、補回多少電量，接電幾次，用電池多久，整機用了多少電
struct DailyBatteryRecap: Equatable {
    var usedPercent = 0
    var chargedPercent = 0
    var plugInCount = 0
    var unpluggedMinutes = 0
    var longestUnpluggedMinutes = 0
    /// 今天開始（或第一筆紀錄）與最新的電量；沒有紀錄時是 nil
    var startPercent: Int?
    var endPercent: Int?
    /// 整機用電（Wh）：每筆紀錄的系統耗電 × 到下一筆的時間；整天都沒有功率資料時是 nil
    var energyWh: Double?

    var netChange: Int? {
        guard let startPercent, let endPercent else { return nil }
        return endPercent - startPercent
    }

    static func make(samples: [HistorySample], day: Date = Date(), calendar: Calendar = .current) -> DailyBatteryRecap {
        make(ordered: ordered(samples), day: day, calendar: calendar)
    }

    /// 有電量的紀錄，由舊到新（桌上型 Mac 的紀錄沒有電量，pct = -1）
    private static func ordered(_ samples: [HistorySample]) -> [HistorySample] {
        samples.filter { $0.pct >= 0 }.sorted { $0.t < $1.t }
    }

    private static func make(ordered: [HistorySample], day: Date, calendar: Calendar) -> DailyBatteryRecap {
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return DailyBatteryRecap() }
        let today = ordered.filter { $0.t >= start && $0.t < end }
        guard !today.isEmpty else { return DailyBatteryRecap() }

        // 午夜前最後一筆當作今天開始的狀態
        var points = today
        if let before = ordered.last(where: { $0.t < start }) {
            // 午夜前最後一筆太舊（睡眠、App 沒開）時，不把它的瓦數延續到今天
            let watts = start.timeIntervalSince(before.t) <= 3 * 60 ? before.watts : nil
            points.insert(HistorySample(t: start, pct: before.pct, watts: watts, plugged: before.plugged,
                                        charging: before.charging), at: 0)
        }

        var recap = DailyBatteryRecap(startPercent: points[0].pct, endPercent: today[today.count - 1].pct)
        var unplugged: TimeInterval = 0
        var stretch: TimeInterval = 0
        var longest: TimeInterval = 0
        var joules: Double?
        // 依接電／用電池分段，每段只算頭尾的淨變化（接著電源時電量在上限附近 ±1% 跳動不重複計算）
        var segmentPlugged = points[0].plugged
        var segmentStart = points[0].pct
        func close(at percent: Int) {
            let net = percent - segmentStart
            if segmentPlugged { recap.chargedPercent += max(0, net) } else { recap.usedPercent += max(0, -net) }
        }
        for (left, right) in zip(points, points.dropFirst()) {
            // 中間斷了很久（睡眠、App 沒開）最多算 30 分鐘
            let dt = min(max(0, right.t.timeIntervalSince(left.t)), 30 * 60)
            // 紀錄每分鐘一筆：斷超過 3 分鐘多半是睡眠，睡眠耗電很低，不能把醒著的瓦數套上去
            // 運作中的 Mac 不會是 0 W：0 是讀不到功率，不算進用電（否則整天顯示「0 Wh」像真的量到）
            if let watts = left.watts, watts.isFinite, watts > 0 {
                joules = (joules ?? 0) + watts * min(dt, 3 * 60)
            }
            if !left.plugged {
                unplugged += dt
                stretch += dt
                longest = max(longest, stretch)
            }
            guard left.plugged != right.plugged else { continue }
            // 插拔之間的變化算進前一段
            close(at: right.pct)
            if right.plugged { recap.plugInCount += 1 }
            stretch = 0
            segmentPlugged = right.plugged
            segmentStart = right.pct
        }
        close(at: points[points.count - 1].pct)
        recap.unpluggedMinutes = Int((unplugged / 60).rounded())
        recap.longestUnpluggedMinutes = Int((longest / 60).rounded())
        recap.energyWh = joules.map { $0 / 3600 }
        return recap
    }

    /// 以 day 那天為最後一天、往前共 count 天，由舊到新
    static func days(samples: [HistorySample], endingOn day: Date = Date(), count: Int = 7,
                     calendar: Calendar = .current) -> [(day: Date, recap: DailyBatteryRecap)] {
        let last = calendar.startOfDay(for: day)
        // 整份歷史只排序一次，七天共用
        let sorted = ordered(samples)
        return (0..<max(0, count)).reversed().compactMap { back in
            guard let date = calendar.date(byAdding: .day, value: -back, to: last) else { return nil }
            return (date, make(ordered: sorted, day: date, calendar: calendar))
        }
    }

    /// 多天合計：次數與時間相加，最長一次取最大，起點是最早有紀錄那天、終點是最晚那天
    static func total(_ recaps: [DailyBatteryRecap]) -> DailyBatteryRecap {
        let energies = recaps.compactMap(\.energyWh)
        return DailyBatteryRecap(
            usedPercent: recaps.reduce(0) { $0 + $1.usedPercent },
            chargedPercent: recaps.reduce(0) { $0 + $1.chargedPercent },
            plugInCount: recaps.reduce(0) { $0 + $1.plugInCount },
            unpluggedMinutes: recaps.reduce(0) { $0 + $1.unpluggedMinutes },
            longestUnpluggedMinutes: recaps.map(\.longestUnpluggedMinutes).max() ?? 0,
            startPercent: recaps.first { $0.startPercent != nil }?.startPercent,
            endPercent: recaps.last { $0.endPercent != nil }?.endPercent,
            energyWh: energies.isEmpty ? nil : energies.reduce(0, +))
    }
}
