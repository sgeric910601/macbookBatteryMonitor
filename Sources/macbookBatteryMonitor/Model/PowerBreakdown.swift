import Foundation

struct PowerBreakdown: Equatable {
    enum Status: String { case available, sampling, incomplete, inconsistent, stale }
    var systemWatts: Double?
    var backlightWatts: Double?
    var cpuWatts: Double?
    var gpuWatts: Double?
    var aneWatts: Double?
    var chipWatts: Double?
    var otherWatts: Double?
    var otherIncludesMissing = false
    /// 這台機器有沒有 ANE 通道；沒有就不顯示、也不算缺值
    var aneAvailable = true
    /// 這台機器有沒有螢幕背光感測器；沒有就不顯示背光，「其他」改為包含螢幕
    var backlightAvailable = true
    var status: Status

    /// 晶片細項應該有幾項
    var expectedChips: Int { aneAvailable ? 3 : 2 }

    static func make(systemWatts: Double?, components: ComponentPowerSample, now: TimeInterval) -> Self {
        func valid(_ value: Double?) -> Double? {
            guard let value, value.isFinite, value >= 0, value < 500 else { return nil }
            return value
        }
        var result = Self(systemWatts: valid(systemWatts), status: .incomplete)
        guard now >= components.uptime, now - components.uptime <= 3 else {
            result.status = .stale
            return result
        }
        result.backlightAvailable = components.backlightAvailable
        result.backlightWatts = components.backlightAvailable ? valid(components.backlightWatts) : nil
        result.cpuWatts = valid(components.cpuWatts)
        result.gpuWatts = valid(components.gpuWatts)
        result.aneAvailable = components.aneAvailable
        result.aneWatts = components.aneAvailable ? valid(components.aneWatts) : nil
        let chips = [result.cpuWatts, result.gpuWatts, result.aneWatts].compactMap { $0 }
        result.chipWatts = chips.isEmpty ? nil : chips.reduce(0, +)
        guard !components.sampling else { result.status = .sampling; return result }
        // 沒有背光感測器時背光算在「其他」裡
        guard let system = result.systemWatts, let backlight = result.backlightAvailable ? result.backlightWatts : 0,
              let chip = result.chipWatts else { return result }
        let expected = result.expectedChips
        guard components.systemWindowAligned || components.systemWindowEstimated else {
            if chips.count == expected { result.status = .inconsistent }
            return result
        }
        guard chips.count == expected || components.systemWindowEstimated else { return result }
        let residual = system - backlight - chip
        guard residual >= 0 else { result.status = .inconsistent; return result }
        result.otherWatts = residual
        result.otherIncludesMissing = chips.count != expected
        result.status = result.otherIncludesMissing ? .incomplete : .available
        return result
    }

    var message: String {
        switch status {
        case .available: return String(localized: "其他為差值估算・感測器取樣窗可能不同")
        case .sampling: return String(localized: "取樣中・正在建立晶片能量基準")
        case .incomplete: return otherIncludesMissing ? String(localized: "未分類包含未取得的晶片功耗・差值估算") : String(localized: "資料不完整・未取得的項目顯示 —")
        case .inconsistent: return String(localized: "取樣不同步・暫不計算其他功耗")
        case .stale: return String(localized: "等待新的功耗樣本")
        }
    }
}

struct SamplingGate {
    private(set) var active = false
    private(set) var generation = 0
    private var busy = false
    mutating func setActive(_ active: Bool) {
        guard self.active != active else { return }
        self.active = active
        generation += 1
        busy = false
    }
    mutating func begin() -> Int? {
        guard active, !busy else { return nil }
        busy = true
        return generation
    }
    mutating func finish(_ ticket: Int) -> Bool {
        guard active, ticket == generation else { return false }
        busy = false
        return true
    }
}
