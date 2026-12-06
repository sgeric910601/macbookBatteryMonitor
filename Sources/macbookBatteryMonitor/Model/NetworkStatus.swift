/// 網路面板的連線狀態：VPN、低數據模式、按流量計費。只看本機的介面與系統的網路路徑，不連到任何外部伺服器
enum NetworkStatus {
    struct Address: Equatable {
        let interface: String
        /// 位址字串（IPv6 本機連結位址會帶 %介面）
        let address: String
    }

    /// 通道介面的名稱開頭：WireGuard、OpenVPN 等用 utun，IPSec 用 ipsec，PPTP／L2TP 用 ppp
    private static let tunnelPrefixes = ["utun", "ipsec", "ppp", "tun", "tap"]

    /// 有可用位址的通道介面。系統自己也會開 utun（iCloud 私密轉送、接續互通），只有 fe80 本機連結位址，不算 VPN
    static func vpnInterfaces(_ addresses: [Address]) -> [String] {
        var seen: [String] = []
        for entry in addresses where tunnelPrefixes.contains(where: entry.interface.hasPrefix) {
            guard !entry.address.lowercased().hasPrefix("fe80"), !seen.contains(entry.interface) else { continue }
            seen.append(entry.interface)
        }
        return seen
    }

    /// 系統 VPN 設定裡一筆已連線的項目（走 Apple VPN 框架的 App：Tailscale、WireGuard、多數商業 VPN，以及系統內建 IKEv2／L2TP）
    struct VPNService: Equatable {
        let name: String
        /// 這個 VPN 用的通道介面（例如 utun4），用來排除重複
        let interface: String?
        /// 開始連線時的開機秒數（ProcessInfo.systemUptime 同一個時鐘，睡眠不計，和系統設定 VPN 頁的「持續時間」一致）
        let connectedAt: Double?
    }

    /// 面板上的一筆 VPN：有名稱就用名稱，沒登記在系統裡的通道只有介面名稱
    struct VPNConnection: Equatable {
        let name: String
        let connectedAt: Double?
    }

    /// 先列系統 VPN 設定裡已連線的項目，再補上沒有被它們用到的通道介面（例如 Tunnelblick 自己開的 utun）
    static func connections(services: [VPNService], tunnels: [String]) -> [VPNConnection] {
        let named = services.map { VPNConnection(name: $0.name, connectedAt: $0.connectedAt) }
        let claimed = Set(services.compactMap(\.interface))
        return named + tunnels.filter { !claimed.contains($0) }.map { VPNConnection(name: $0, connectedAt: nil) }
    }

    /// 連線多久：不到 1 小時用分鐘，不到 1 天用小時＋分，再長用天＋小時
    static func duration(_ seconds: Double) -> String {
        // 系統回報的時間是外部資料：NaN、無限大或超大值轉 Int 會讓 App 崩潰
        guard seconds.isFinite, abs(seconds) < 1e12 else { return "—" }
        let minutes = max(0, Int(seconds / 60))
        if minutes < 60 { return "\(minutes) 分鐘" }
        let hours = minutes / 60
        if hours < 24 { return minutes % 60 == 0 ? "\(hours) 小時" : "\(hours) 小時 \(minutes % 60) 分" }
        return hours % 24 == 0 ? "\(hours / 24) 天" : "\(hours / 24) 天 \(hours % 24) 小時"
    }

    /// 真的有問題，畫面用警告色；其他說明只是告訴你系統正在省流量
    static let unavailableNote = "系統判斷目前沒有可用的網路"

    static func notes(available: Bool, constrained: Bool, expensive: Bool) -> [String] {
        guard available else { return [unavailableNote] }
        var notes: [String] = []
        if constrained { notes.append("低數據模式：系統會減少背景網路用量") }
        if expensive { notes.append("按流量計費（例如手機熱點）：系統會減少背景下載") }
        return notes
    }
}
