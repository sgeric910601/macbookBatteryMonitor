import Foundation

struct NetworkStatusTests {
    private func addr(_ name: String, _ address: String) -> NetworkStatus.Address { .init(interface: name, address: address) }

    /// VPN：utun、ipsec、ppp 等通道介面上有可用的位址才算；系統自己的 utun（只有 fe80 本機連結位址）不算
    func testDetectsVPN() {
        XCTAssertEqual(NetworkStatus.vpnInterfaces([addr("en0", "192.168.1.20"), addr("utun3", "10.8.0.2")]), ["utun3"])
        XCTAssertEqual(NetworkStatus.vpnInterfaces([addr("ipsec0", "172.16.0.5"), addr("ppp0", "10.0.0.9")]), ["ipsec0", "ppp0"])
        XCTAssertEqual(NetworkStatus.vpnInterfaces([addr("utun0", "fe80::1%utun0"), addr("utun1", "fe80::abcd%utun1")]), [])
        XCTAssertEqual(NetworkStatus.vpnInterfaces([addr("utun4", "fd00:1234::2")]), ["utun4"])
        XCTAssertEqual(NetworkStatus.vpnInterfaces([addr("en0", "10.8.0.2"), addr("bridge0", "10.0.0.1")]), [])
        // 同一個介面有好幾個位址只列一次
        XCTAssertEqual(NetworkStatus.vpnInterfaces([addr("utun3", "10.8.0.2"), addr("utun3", "fd00::2")]), ["utun3"])
    }

    /// 面板上的說明：低數據模式、按流量計費、沒有網路
    func testSummary() {
        let saving = NetworkStatus.notes(available: true, constrained: true, expensive: true)
        XCTAssertEqual(saving.map(\.text), ["低數據模式：系統會減少背景網路用量", "按流量計費（例如手機熱點）：系統會減少背景下載"])
        XCTAssertEqual(saving.map(\.isWarning), [false, false])
        XCTAssertEqual(NetworkStatus.notes(available: true, constrained: false, expensive: false), [])
        let offline = NetworkStatus.notes(available: false, constrained: false, expensive: false)
        XCTAssertEqual(offline.map(\.text), ["系統判斷目前沒有可用的網路"])
        XCTAssertEqual(offline.map(\.isWarning), [true])
    }

    /// 系統 VPN 設定的名稱優先，它用掉的通道介面不重複列；沒登記的通道照樣列出介面名稱
    func testNamedVPNConnections() {
        let tailscale = NetworkStatus.VPNService(name: "Tailscale", interface: "utun4", connectedAt: 100)
        XCTAssertEqual(NetworkStatus.connections(services: [tailscale], tunnels: ["utun4", "utun7"]),
                       [.init(name: "Tailscale", connectedAt: 100), .init(name: "utun7", connectedAt: nil)])
        XCTAssertEqual(NetworkStatus.connections(services: [], tunnels: ["utun3"]), [.init(name: "utun3", connectedAt: nil)])
        // 讀不到介面名稱時，名稱和通道都列（寧可多列也不漏）
        let unknown = NetworkStatus.VPNService(name: "Work", interface: nil, connectedAt: nil)
        XCTAssertEqual(NetworkStatus.connections(services: [unknown], tunnels: ["ipsec0"]).map(\.name), ["Work", "ipsec0"])
        XCTAssertEqual(NetworkStatus.connections(services: [], tunnels: []), [])
    }

    func testVPNDuration() {
        XCTAssertEqual(NetworkStatus.duration(-5), "0 分鐘")
        XCTAssertEqual(NetworkStatus.duration(59 * 60), "59 分鐘")
        XCTAssertEqual(NetworkStatus.duration(2 * 3600), "2 小時")
        XCTAssertEqual(NetworkStatus.duration(74_710), "20 小時 45 分")
        XCTAssertEqual(NetworkStatus.duration(27 * 3600 + 120), "1 天 3 小時")
        XCTAssertEqual(NetworkStatus.duration(48 * 3600), "2 天")
        XCTAssertEqual(NetworkStatus.duration(.infinity), "—")
        XCTAssertEqual(NetworkStatus.duration(.nan), "—")
        XCTAssertEqual(NetworkStatus.duration(-1e300), "—")
    }
}
