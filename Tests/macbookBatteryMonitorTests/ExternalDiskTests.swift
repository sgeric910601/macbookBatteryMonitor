import Foundation

final class ExternalDiskTests {
    private func traits(_ mount: String, node: String = "/dev/disk4s1", internal isInternal: Bool = false,
                        proto: String? = "USB", removable: Bool = false) -> ExternalMountTraits {
        ExternalMountTraits(mountPoint: mount, deviceNode: node, isInternal: isInternal, protocolName: proto, isRemovable: removable)
    }

    /// 退出按鈕只對 /Volumes 底下一層的掛載點動作
    func testOnlyVolumesCanBeEjected() {
        XCTAssertTrue(ExternalDisk.canEject("/Volumes/Backup"))
        XCTAssertTrue(ExternalDisk.canEject("/Volumes/My Disk"))
        XCTAssertTrue(!ExternalDisk.canEject("/"))
        XCTAssertTrue(!ExternalDisk.canEject("/Volumes/"))
        XCTAssertTrue(!ExternalDisk.canEject("/Volumes/.."))
        XCTAssertTrue(!ExternalDisk.canEject("/Volumes/a/b"))
        XCTAssertTrue(!ExternalDisk.canEject("/System/Volumes/Data"))
    }

    /// 使用中（實測 macOS 回報 OSStatus -47）才叫使用者關檔案；其他錯誤（例如已經拔掉的 -36）附系統說明
    func testEjectFailureMessage() {
        let busy = "無法退出：磁碟可能使用中，請先關閉相關的檔案或 App"
        XCTAssertTrue(ExternalDisk.ejectFailureMessage(NSError(domain: NSOSStatusErrorDomain, code: -47)) == busy)
        XCTAssertTrue(ExternalDisk.ejectFailureMessage(NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))) == busy)
        let gone = NSError(domain: NSOSStatusErrorDomain, code: -36)
        XCTAssertTrue(ExternalDisk.ejectFailureMessage(gone) == "無法退出：\(gone.localizedDescription)")
    }

    /// 分割區的裝置名稱換成整顆磁碟；本身就是整顆磁碟或格式不對時是 nil
    func testWholeDisk() {
        XCTAssertEqual(ExternalDisk.wholeDisk("/dev/disk11s2"), "/dev/disk11")
        XCTAssertEqual(ExternalDisk.wholeDisk("/dev/disk4s10"), "/dev/disk4")
        XCTAssertNil(ExternalDisk.wholeDisk("/dev/disk11"))
        XCTAssertNil(ExternalDisk.wholeDisk("disk11s2"))
        XCTAssertNil(ExternalDisk.wholeDisk(""))
    }

    /// 按下 A、系統先卸載 A 再因 B 使用中失敗：說明改掛在 B；A 還在就掛在 A；都不在（拔掉）就不掛
    func testFailureTargets() {
        let a = "/Volumes/A", b = "/Volumes/B", c = "/Volumes/C"
        let before = [a: "1:1", b: "2:1", c: "3:1"]
        XCTAssertEqual(ExternalDisk.failureTargets(a, siblings: [b, c], before: before, after: before), [a])
        XCTAssertEqual(ExternalDisk.failureTargets(a, siblings: [b, c], before: before, after: [b: "2:1"]), [b])
        XCTAssertEqual(ExternalDisk.failureTargets(a, siblings: [b, c], before: before, after: [:]), [])
        // 同一路徑換成別的檔案系統：不算還在
        XCTAssertEqual(ExternalDisk.failureTargets(a, siblings: [b], before: before, after: [a: "9:9", b: "8:8"]), [])
        XCTAssertEqual(ExternalDisk.failureTargets(a, siblings: [], before: [:], after: [:]), [])
    }

    /// 只有真的掛載點才有 ID：一般資料夾、不存在的路徑都是 nil
    func testMountedIDOnlyForMountPoints() {
        XCTAssertTrue(ExternalDisk.mountedID("/") != nil)
        XCTAssertTrue(ExternalDisk.mountedID("/") == ExternalDisk.mountedID("/"))
        XCTAssertTrue(ExternalDisk.mountedID(NSTemporaryDirectory()) == nil)
        XCTAssertTrue(ExternalDisk.mountedID("/Volumes/NoSuchVolume-\(UUID().uuidString)") == nil)
    }

    func testExternalDriveIsListed() {
        XCTAssertTrue(ExternalDisk.isExternal(traits("/Volumes/Backup")))
        XCTAssertTrue(ExternalDisk.isExternal(traits("/Volumes/SD", proto: "Secure Digital")))
        XCTAssertTrue(ExternalDisk.isExternal(traits("/Volumes/SSD", proto: nil)))
        // 內建 SD 讀卡機：裝置是內建，媒體可拔出
        XCTAssertTrue(ExternalDisk.isExternal(traits("/Volumes/Card", internal: true, proto: "Secure Digital", removable: true)))
        // 可拔出但是磁碟映像檔或虛擬介面，仍要排除
        XCTAssertTrue(!ExternalDisk.isExternal(traits("/Volumes/Installer", internal: true, proto: "Disk Image", removable: true)))
        XCTAssertTrue(!ExternalDisk.isExternal(traits("/Volumes/Virtual", internal: true, proto: "Virtual Interface", removable: true)))
    }

    func testInternalSystemDiskImageAndNetworkAreExcluded() {
        XCTAssertTrue(!ExternalDisk.isExternal(traits("/", node: "/dev/disk3s1s1", internal: true, proto: "Apple Fabric")))
        XCTAssertTrue(!ExternalDisk.isExternal(traits("/System/Volumes/Data", node: "/dev/disk3s5", internal: true)))
        XCTAssertTrue(!ExternalDisk.isExternal(traits("/Volumes/Internal2", internal: true)))
        XCTAssertTrue(!ExternalDisk.isExternal(traits("/Volumes/Installer", proto: "Disk Image")))
        XCTAssertTrue(!ExternalDisk.isExternal(traits("/Volumes/share", node: "//user@server/share")))
        XCTAssertTrue(!ExternalDisk.isExternal(traits("/Volumes/NFS", node: "server:/export")))
    }

    func testUsedSpaceNeverUnderflows() {
        XCTAssertEqual(ExternalVolume(mountPoint: "/Volumes/A", name: "A", total: 100, available: 30).used, 70)
        XCTAssertEqual(ExternalVolume(mountPoint: "/Volumes/A", name: "A", total: 100, available: 130).used, 0)
    }

    func testDeviceNodeValidationAndHealthParsing() {
        XCTAssertTrue(ExternalDisk.isValidDeviceNode("/dev/disk5"))
        XCTAssertTrue(ExternalDisk.isValidDeviceNode("/dev/disk5s2"))
        XCTAssertTrue(ExternalDisk.isValidDeviceNode("/dev/disk12s1s3"))
        XCTAssertTrue(!ExternalDisk.isValidDeviceNode("/dev/disk"))
        XCTAssertTrue(!ExternalDisk.isValidDeviceNode("/dev/disk5s"))
        XCTAssertTrue(!ExternalDisk.isValidDeviceNode("/dev/disk5; rm -rf /"))
        XCTAssertTrue(!ExternalDisk.isValidDeviceNode("//server/share"))
        XCTAssertTrue(!ExternalDisk.isValidDeviceNode("/dev/rdisk5"))
        XCTAssertEqual(DiskHealth.parse("Verified"), .verified)
        XCTAssertEqual(DiskHealth.parse("Failing"), .failing)
        XCTAssertEqual(DiskHealth.parse("About to Fail"), .failing)
        XCTAssertEqual(DiskHealth.parse("Not Supported"), .unsupported)
        XCTAssertEqual(DiskHealth.parse(nil), .unsupported)
    }

    func testLifetimeParsing() {
        var log = [UInt8](repeating: 0, count: 512)
        log[3] = 100; log[4] = 99; log[5] = 3
        // 讀取 287,021,377 單位、寫入 212,659,173 單位（每單位 512,000 位元組）
        func put(_ value: UInt64, at offset: Int) { for i in 0..<8 { log[offset + i] = UInt8((value >> (8 * UInt64(i))) & 0xFF) } }
        put(287_021_377, at: 32)
        put(212_659_173, at: 48)
        put(2306, at: 128)
        let lifetime = DiskLifetime.parse(log)
        XCTAssertEqual(lifetime?.healthPercent, 97)
        XCTAssertEqual(lifetime?.bytesRead, 287_021_377 * 512_000)
        XCTAssertEqual(lifetime?.bytesWritten, 212_659_173 * 512_000)
        XCTAssertEqual(lifetime?.powerOnHours, 2306)
        XCTAssertEqual(lifetime?.isFailing, false)
        // 用超過設計壽命：健康度停在 0%
        log[5] = 140
        XCTAssertEqual(DiskLifetime.parse(log)?.healthPercent, 0)
        // 嚴重警告或備用區塊低於門檻都算異常
        log[5] = 3; log[0] = 0x04
        XCTAssertEqual(DiskLifetime.parse(log)?.isFailing, true)
        log[0] = 0; log[3] = 5; log[4] = 10
        XCTAssertEqual(DiskLifetime.parse(log)?.isFailing, true)
        // 128 位元計數器的高位不是 0，或乘上單位會溢位：用最大值，不會崩潰
        log[56] = 1
        XCTAssertEqual(DiskLifetime.parse(log)?.bytesWritten, .max)
        put(.max / 1000, at: 32)
        XCTAssertEqual(DiskLifetime.parse(log)?.bytesRead, .max)
        XCTAssertNil(DiskLifetime.parse([UInt8](repeating: 0, count: 100)))
    }

    func testNonASCIIDigitsAndLabelSanitizing() {
        XCTAssertTrue(!ExternalDisk.isValidDeviceNode("/dev/disk\u{0665}"))
        XCTAssertTrue(!ExternalDisk.isValidDeviceNode("/dev/disk5s\u{00B2}"))
        XCTAssertTrue(!ExternalDisk.isValidDeviceNode("/dev/disk" + String(repeating: "x", count: 3)))
        XCTAssertEqual(ExternalDisk.displayName("Photo\u{202E}_1T\u{0007}"), "Photo_1T")
        XCTAssertEqual(ExternalDisk.displayName("\u{202E}\u{0000}"), "外接磁碟")
        XCTAssertEqual(ExternalDisk.displayName(String(repeating: "a", count: 200)).count, 64)
    }
}
