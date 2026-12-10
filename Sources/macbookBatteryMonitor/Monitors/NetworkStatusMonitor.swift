import Foundation
import Network
import Observation
import SystemConfiguration

/// 網路面板的連線狀態（判斷在 NetworkStatus）。面板打開時才開始監看系統的網路路徑，關掉就停，不連到外部伺服器
@MainActor
@Observable
final class NetworkStatusMonitor {
    static let shared = NetworkStatusMonitor()

    private(set) var vpnConnections: [NetworkStatus.VPNConnection] = []
    private(set) var notes: [NetworkStatus.Note] = []
    @ObservationIgnored private var monitor: NWPathMonitor?
    /// VPN 連上、斷線不一定會改變網路路徑：面板開著時每 30 秒重讀一次
    @ObservationIgnored private var timer: DispatchSourceTimer?
    @ObservationIgnored private let queue = DispatchQueue(label: "com.kuan.batterymonitor.networkStatus", qos: .utility)
    /// 正在顯示的卡片數：面板關掉又馬上打開時，舊卡片晚到的 onDisappear 不會把新卡片的監看停掉
    @ObservationIgnored private var viewers = 0

    func start() {
        viewers += 1
        guard monitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { Self.refresh(path: $0) }
        monitor.start(queue: queue)
        self.monitor = monitor
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(5))
        timer.setEventHandler { [monitor] in Self.refresh(path: monitor.currentPath) }
        timer.resume()
        self.timer = timer
    }

    /// 在背景佇列讀取（SystemConfiguration 是對系統服務的同步呼叫），算完再回主執行緒更新畫面
    nonisolated private static func refresh(path: NWPath) {
        let notes = NetworkStatus.notes(available: path.status == .satisfied, constrained: path.isConstrained, expensive: path.isExpensive)
        let vpn = NetworkStatus.connections(services: vpnServices(), tunnels: NetworkStatus.vpnInterfaces(addresses()))
        DispatchQueue.main.async {
            MainActor.assumeIsolated { NetworkStatusMonitor.shared.update(notes: notes, vpn: vpn) }
        }
    }

    func stop() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        monitor?.cancel()
        monitor = nil
        timer?.cancel()
        timer = nil
    }

    private func update(notes: [NetworkStatus.Note], vpn: [NetworkStatus.VPNConnection]) {
        // 面板已經關掉時，晚到的結果不用再寫入
        guard monitor != nil else { return }
        if self.notes != notes { self.notes = notes }
        if vpnConnections != vpn { vpnConnections = vpn }
    }

    /// 系統 VPN 設定裡已連線的項目。只讀本機的網路設定與連線狀態（SystemConfiguration 公開 API），不需要權限
    nonisolated static func vpnServices() -> [NetworkStatus.VPNService] {
        guard let prefs = SCPreferencesCreate(nil, "com.kuan.batterymonitor.vpn" as CFString, nil),
              let set = SCNetworkSetCopyCurrent(prefs),
              let services = SCNetworkSetCopyServices(set) as? [SCNetworkService] else { return [] }
        return services.compactMap { service in
            guard SCNetworkServiceGetEnabled(service), isVPN(SCNetworkServiceGetInterface(service)),
                  let id = SCNetworkServiceGetServiceID(service),
                  let connection = SCNetworkConnectionCreateWithServiceID(nil, id, nil, nil),
                  SCNetworkConnectionGetStatus(connection) == .connected else { return nil }
            let status = SCNetworkConnectionCopyExtendedStatus(connection) as? [String: Any]
            let interface = (status?["IPv4"] as? [String: Any])?["InterfaceName"] as? String
                ?? (status?["IPv6"] as? [String: Any])?["InterfaceName"] as? String
            // App 的 VPN 與 IKEv2 放在 "VPN"；L2TP／PPTP、Cisco IPSec 照 API 慣例放在 "PPP"／"IPSec"（這兩類沒有實機確認）
            let connectedAt = ["VPN", "PPP", "IPSec"].lazy
                .compactMap { ((status?[$0] as? [String: Any])?["ConnectTime"] as? NSNumber)?.doubleValue }.first
            return NetworkStatus.VPNService(name: SCNetworkServiceGetName(service) as String? ?? "VPN",
                                            interface: interface,
                                            connectedAt: connectedAt.flatMap { $0 > 0 ? $0 : nil })
        }
    }

    /// VPN 類的服務：App 的 VPN 與 IKEv2（VPN）、Cisco IPSec，以及跑在 L2TP／PPTP 上的 PPP（排除撥接、PPPoE）
    nonisolated private static func isVPN(_ interface: SCNetworkInterface?) -> Bool {
        guard let interface, let type = SCNetworkInterfaceGetInterfaceType(interface) as String? else { return false }
        if type == "VPN" || type == (kSCNetworkInterfaceTypeIPSec as String) { return true }
        guard type == (kSCNetworkInterfaceTypePPP as String),
              let carrier = SCNetworkInterfaceGetInterface(interface).flatMap({ SCNetworkInterfaceGetInterfaceType($0) as String? })
        else { return false }
        return carrier == (kSCNetworkInterfaceTypeL2TP as String) || carrier == "PPTP"
    }

    /// 每個介面的 IPv4／IPv6 位址
    nonisolated static func addresses() -> [NetworkStatus.Address] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var result: [NetworkStatus.Address] = []
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let sockaddr = entry.ifa_addr, [AF_INET, AF_INET6].contains(Int32(sockaddr.pointee.sa_family)) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sockaddr, socklen_t(sockaddr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            result.append(.init(interface: String(cString: entry.ifa_name), address: String(cString: host)))
        }
        return result
    }
}
