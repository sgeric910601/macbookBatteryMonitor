import Foundation

/// system_profiler 才有的系統健康度（「最大容量」）和狀況
struct SystemHealth: Codable, Equatable {
    var maxCapacityPercent: Int?
    var condition: String?
    var cycleCount: Int?

    var conditionText: String? {
        guard let condition else { return nil }
        switch condition {
        case "Good": return String(localized: "良好")
        case "Normal": return String(localized: "正常")
        case "Fair": return String(localized: "尚可")
        case "Poor": return String(localized: "不佳")
        case "Service Recommended": return String(localized: "建議維修")
        case "Check Battery": return String(localized: "請檢查電池")
        case "Replace Soon": return String(localized: "即將需要更換")
        case "Replace Now": return String(localized: "需要更換")
        default: return condition
        }
    }
}

enum SystemProfiler {
    static func readSync() -> SystemHealth? {
        guard let output = Shell.runSync("/usr/sbin/system_profiler", ["SPPowerDataType", "-json"], timeout: 15) else { return nil }
        return parse(output)
    }

    /// system_profiler SPPowerDataType -json 的輸出；沒有電池或格式不符時是 nil
    static func parse(_ output: String) -> SystemHealth? {
        guard let data = output.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["SPPowerDataType"] as? [[String: Any]],
              let battery = items.first(where: { $0["_name"] as? String == "spbattery_information" }),
              let health = battery["sppower_battery_health_info"] as? [String: Any] else { return nil }
        let maxCapacity = (health["sppower_battery_health_maximum_capacity"] as? String)
            .flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) }
        return SystemHealth(
            maxCapacityPercent: maxCapacity,
            condition: health["sppower_battery_health"] as? String,
            cycleCount: health["sppower_battery_cycle_count"] as? Int
        )
    }

    static func read() async -> SystemHealth? {
        await Task.detached(priority: .utility) { readSync() }.value
    }
}

/// 從 pmset 的電源紀錄找出這次拔掉電源的時間（App 第一次執行、還沒有自己的紀錄時用）
enum PowerLog {
    static func lastUnpluggedDateSync() -> Date? {
        guard let output = Shell.runSync("/bin/sh", ["-c", "/usr/bin/pmset -g log | /usr/bin/grep -E 'Using (AC|Batt)'"]) else { return nil }
        return lastUnpluggedDate(in: output)
    }

    /// 最後一筆「Using AC」的下一筆就是拔掉電源的時間；最後還插著電時是 nil
    static func lastUnpluggedDate(in output: String) -> Date? {
        let lines = output.split(separator: "\n")
        guard let lastAC = lines.lastIndex(where: { $0.contains("Using AC") }) else { return nil }
        let next = lines.index(after: lastAC)
        guard next < lines.endIndex else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter.date(from: String(lines[next].prefix(25)))
    }

    /// pmset 紀錄裡的「Using Batt(Charge: 87)」，用來回填歷史電量
    static func chargeHistorySync() -> [HistorySample] {
        guard let output = Shell.runSync("/bin/sh", ["-c", "/usr/bin/pmset -g log | /usr/bin/grep -E 'Using (AC|Batt)\\(Charge'"]) else { return [] }
        return chargeHistory(in: output)
    }

    static func chargeHistory(in output: String) -> [HistorySample] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        let pattern = #/Using (AC|Batt)\(Charge: ?(\d+)\)/#
        return output.split(separator: "\n").compactMap { line in
            guard let date = formatter.date(from: String(line.prefix(25))),
                  let match = line.firstMatch(of: pattern),
                  let pct = Int(match.2) else { return nil }
            let plugged = match.1 == "AC"
            return HistorySample(t: date, pct: pct, watts: nil, plugged: plugged, charging: plugged && pct < 100)
        }
    }

    static func chargeHistory() async -> [HistorySample] {
        await Task.detached(priority: .utility) { chargeHistorySync() }.value
    }

    static func lastUnpluggedDate() async -> Date? {
        await Task.detached(priority: .utility) { lastUnpluggedDateSync() }.value
    }
}
