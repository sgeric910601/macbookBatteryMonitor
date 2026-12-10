import os
import AppKit
import CryptoKit
import Foundation
import Observation

/// 一鍵更新：從 GitHub Releases 下載新版，驗證後換掉目前的 App 並重新開啟。
/// Beta 測試版只有使用者按「檢查更新」時才會找，不會自動通知，安裝前另外確認（見 UpdateCard）
@MainActor
@Observable
final class Updater {
    nonisolated static let log = Logger(subsystem: "macbookBatteryMonitor", category: "update")
    enum State: Equatable {
        case idle
        case checking
        case upToDate
        /// 按「安裝 Beta 版…」時沒有比目前版本（與最新正式版）新的 Beta
        case noBeta
        case available(ReleaseInfo)
        case downloading(ReleaseInfo)
        case installing
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date?

    /// 最近的 Release 清單（包含 Beta）；正式版只看 releases/latest 會漏掉 Beta
    static let releasesAPI = URL(string: "https://api.github.com/repos\(UpdateLogic.repoPath)/releases?per_page=20")!
    static let releasesPage = URL(string: "https://github.com\(UpdateLogic.repoPath)/releases/latest")!
    /// 自動檢查的間隔
    static let checkInterval: TimeInterval = 24 * 3600
    private static let lastCheckKey = "lastUpdateCheck"
    /// 上次發過通知（或手動檢查時已經看到）的新版本
    private static let notifiedKey = "lastNotifiedUpdate"

    /// 自動檢查發現新版本時呼叫，每個版本只呼叫一次；手動檢查時使用者已經看到，不呼叫
    @ObservationIgnored var onNewRelease: ((ReleaseInfo) -> Void)?

    /// 執行中的版本（Beta 會帶序號）
    let current = AppVersion.current()
    /// 畫面上顯示的目前版本：1.7.1、1.8.0 beta 1
    var currentVersion: String { current.text }

    var available: ReleaseInfo? {
        switch state {
        case .available(let release), .downloading(let release): return release
        default: return nil
        }
    }

    /// 只有正式打包的 App 才能安裝（開發用的執行檔沒有 .app 可以換）
    var canInstall: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier == "com.kuan.batterymonitor"
    }

    init() {
        lastChecked = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
    }

    /// 自動檢查：距離上次超過一天才查；查不到不顯示錯誤
    func checkIfDue() {
        guard state == .idle || state == .upToDate || state == .noBeta else { return }
        if let lastChecked, Date().timeIntervalSince(lastChecked) < Self.checkInterval { return }
        Task { await check(userInitiated: false) }
    }

    /// beta：使用者按「安裝 Beta 版…」，只找比目前版本與最新正式版都新的 Beta，有更新的正式版也不改列正式版
    func check(userInitiated: Bool, beta: Bool = false) async {
        switch state {
        case .checking, .downloading, .installing: return
        default: break
        }
        state = .checking
        var request = URLRequest(url: Self.releasesAPI, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("macbookBatteryMonitor/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            lastChecked = Date()
            UserDefaults.standard.set(lastChecked, forKey: Self.lastCheckKey)
            // 只看有校驗檔與更新簽章的 Release：沒簽過的（例如有人自己上傳的）不提示、也不安裝
            let releases = UpdateLogic.releases(json: data, edition: AppEdition.current.rawValue).filter(\.isSigned)
            guard !releases.isEmpty else {
                state = userInitiated ? .failed(String(localized: "找不到新版的下載檔")) : .idle
                return
            }
            let found = UpdateLogic.choose(releases, current: current)
            if beta, userInitiated {
                if let release = found.beta { state = .available(release) } else { state = .noBeta }
                return
            }
            // Beta 只在手動檢查時列出，也不發通知
            if let beta = found.beta, found.stable == nil, userInitiated {
                state = .available(beta)
                return
            }
            guard let release = found.stable else {
                state = .upToDate
                return
            }
            state = .available(release)
            let defaults = UserDefaults.standard
            if UpdateLogic.shouldNotify(release.version, lastNotified: defaults.string(forKey: Self.notifiedKey)) {
                defaults.set(release.tag, forKey: Self.notifiedKey)
                if !userInitiated { onNewRelease?(release) }
            }
        } catch {
            state = userInitiated ? .failed(String(localized: "無法連線到 GitHub，請稍後再試")) : .idle
        }
    }

    /// 下載、驗證、安裝；成功時 App 會結束並由安裝程序重新開啟新版
    func install() async {
        guard let release = available, canInstall else { return }
        // 從 DMG 打開、或被 macOS 搬到暫存位置執行時，更新「應用程式」（或被搬走之前的位置）裡的那一份，裝好後從那裡打開
        let target = AppLocation.problem().map(AppLocation.preferredURL) ?? Bundle.main.bundleURL
        let folder = target.deletingLastPathComponent()
        let exists = FileManager.default.fileExists(atPath: target.path)
        guard FileManager.default.isWritableFile(atPath: folder.path),
              !exists || (AppLocation.isOurApp(target) && FileManager.default.isWritableFile(atPath: target.path)) else {
            state = .failed(String(localized: "App 所在位置沒有寫入權限，請到 GitHub 手動下載"))
            return
        }
        state = .downloading(release)
        Self.removeStaleWorkFolders()
        do {
            let staged = try await Self.download(release)
            state = .installing
            try Self.launchInstaller(staged: staged, target: target)
            // 讓畫面先顯示「安裝中」再結束
            try? await Task.sleep(nanoseconds: 300_000_000)
            NSApp.terminate(nil)
        } catch let error as UpdateError {
            state = .failed(error.message)
        } catch let error as URLError {
            // 網路錯誤（離線、逾時）的說明對使用者有用
            state = .failed(String(localized: "下載失敗：\(error.localizedDescription)"))
        } catch {
            // 其他錯誤（檔案讀寫）的說明可能帶出本機路徑：畫面只顯示固定文字，細節寫進 log
            Self.log.error("更新失敗：\(String(describing: error), privacy: .private)")
            state = .failed(String(localized: "下載失敗，請稍後再試，或到 GitHub 手動下載"))
        }
    }

    struct UpdateError: Error { let message: String }

    /// 暫存資料夾的前綴：$TMPDIR 是同一個使用者所有非沙盒 App 共用的，要用自己的前綴，清理時才不會刪到別人的
    nonisolated private static let workPrefix = "macbookBatteryMonitor-update-"

    /// 之前中斷的更新（例如下載到一半 App 被結束）留下的暫存資料夾
    nonisolated private static func removeStaleWorkFolders() {
        let temp = FileManager.default.temporaryDirectory
        for name in (try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? [] where name.hasPrefix(workPrefix) {
            try? FileManager.default.removeItem(at: temp.appendingPathComponent(name))
        }
    }

    /// 下載 DMG（或舊版 Release 的 zip）、比對 SHA-256、取出 App 並驗證內容，回傳準備好的新版 App 位置；失敗時清掉暫存資料夾
    nonisolated private static func download(_ release: ReleaseInfo) async throws -> URL {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent(workPrefix + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        do {
            return try await downloadAndVerify(release, into: work)
        } catch {
            try? FileManager.default.removeItem(at: work)
            throw error
        }
    }

    /// 先確認 SHA256SUMS.txt 是發布者的金鑰簽的，再用它核對下載檔；缺校驗檔或簽章、簽章不對都不安裝
    nonisolated private static func downloadAndVerify(_ release: ReleaseInfo, into work: URL) async throws -> URL {
        guard let checksumURL = release.checksumURL, let signatureURL = release.signatureURL else {
            throw UpdateError(message: String(localized: "這個版本沒有更新簽章，不能一鍵更新"))
        }
        let sums = try await fetchSmall(checksumURL)
        let signature = try await fetchSmall(signatureURL)
        guard UpdateLogic.isSignatureValid(String(decoding: signature, as: UTF8.self), for: sums) else {
            throw UpdateError(message: String(localized: "更新簽章驗證失敗，已取消更新"))
        }
        guard let expected = UpdateLogic.checksum(in: String(decoding: sums, as: UTF8.self), for: release.assetName) else {
            throw UpdateError(message: String(localized: "校驗檔裡找不到這個下載檔"))
        }

        // Release 標示的大小超過上限就不下載
        guard release.assetSize < UpdateLogic.maxDownloadBytes else { throw UpdateError(message: String(localized: "下載的檔案大小異常")) }
        var request = URLRequest(url: release.assetURL, timeoutInterval: 120)
        request.setValue("macbookBatteryMonitor", forHTTPHeaderField: "User-Agent")
        let (temp, response) = try await URLSession.shared.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let final = response.url, UpdateLogic.isTrusted(final) else {
            throw UpdateError(message: String(localized: "下載失敗：伺服器回應異常"))
        }
        let file = work.appendingPathComponent(release.assetName)
        try FileManager.default.moveItem(at: temp, to: file)
        // 先看檔案大小再算校驗碼，分段讀取，不把整個檔案讀進記憶體
        // shortcut: 下載本身沒有中途中止，大檔會先寫到暫存資料夾；要完全擋住得改成串流下載
        let size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0
        guard size > 0, size < UpdateLogic.maxDownloadBytes else { throw UpdateError(message: String(localized: "下載的檔案大小異常")) }
        let actual = try sha256(of: file)
        guard actual == expected else { throw UpdateError(message: String(localized: "下載的檔案校驗不符，已取消更新")) }
        return try unpack(file, release: release, into: work)
    }

    /// 每次讀 1 MB 算 SHA-256
    nonisolated private static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 下載校驗檔、簽章這種小檔案：一定要是 GitHub 的網址、回應 200、不超過 64 KB
    nonisolated private static func fetchSmall(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("macbookBatteryMonitor", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let final = response.url, UpdateLogic.isTrusted(final),
              data.count < 65_536 else { throw UpdateError(message: String(localized: "下載校驗檔失敗：伺服器回應異常")) }
        return data
    }

    /// 從下載的 DMG 或 zip 取出 App，確認識別碼、版本號、簽章與簽章的憑證；開發用的 `--selftest-dmg` 也走這裡
    nonisolated static func unpack(_ file: URL, release: ReleaseInfo, into work: URL) throws -> URL {
        let unpacked = work.appendingPathComponent("unpacked")
        if release.assetName.hasSuffix(".dmg") {
            try copyApp(fromDMG: file, into: unpacked)
        } else {
            guard run("/usr/bin/ditto", ["-x", "-k", file.path, unpacked.path]) == 0 else { throw UpdateError(message: String(localized: "解壓縮失敗")) }
        }
        let app = unpacked.appendingPathComponent("macbookBatteryMonitor.app")
        // v1.7.1 起只有一個 App，系統監控是設定裡的開關，不再比對版本別
        // 版本號與 Beta 序號都要和 Release 的 tag 一致（正式版的 App 不能帶 Beta 序號）
        guard let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any],
              info["CFBundleIdentifier"] as? String == "com.kuan.batterymonitor",
              (info["CFBundleShortVersionString"] as? String).flatMap(UpdateLogic.version) == release.version,
              AppVersion.current(info: info).beta == release.beta else {
            throw UpdateError(message: String(localized: "下載的 App 與這個 App 或版本號不符"))
        }
        guard run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path]) == 0 else {
            throw UpdateError(message: String(localized: "新版 App 的簽章驗證失敗"))
        }
        // 簽章完好之外，還要是這個 App 的憑證簽的
        guard run("/usr/bin/codesign", ["--verify", "-R", "=" + UpdateLogic.codeRequirement, app.path]) == 0 else {
            throw UpdateError(message: String(localized: "新版 App 不是用這個 App 的憑證簽的，已取消更新"))
        }
        return app
    }

    /// 把 DMG 唯讀掛載在暫存資料夾裡（不出現在 Finder 與桌面），拷貝出 App 後卸載
    nonisolated private static func copyApp(fromDMG dmg: URL, into folder: URL) throws {
        let mount = dmg.deletingLastPathComponent().appendingPathComponent("mount-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: mount) }
        guard let detach = attach(dmg, at: mount) else { throw UpdateError(message: String(localized: "打不開下載的 DMG")) }
        defer { _ = run(detach.tool, detach.arguments) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = mount.appendingPathComponent("macbookBatteryMonitor.app")
        guard run("/usr/bin/ditto", [source.path, folder.appendingPathComponent("macbookBatteryMonitor.app").path]) == 0 else {
            throw UpdateError(message: String(localized: "DMG 裡找不到 App"))
        }
    }

    /// 把 DMG 唯讀掛載在 mount（不出現在 Finder 與桌面），回傳卸載用的指令；兩種方式都掛不上時回傳 nil。
    /// 先用 `diskutil image attach`（macOS 27 起 hdiutil 的這種掛載方式標為不建議使用，以後可能拿掉）；
    /// 更舊的系統可能沒有這個指令；macOS 13 有，但只認單槓的 -readOnly 寫法（實測 13.7.6 對雙槓回報用法錯誤、什麼都不掛）。
    /// 這些情況結束碼都不是 0，改用原本的 hdiutil（v1.7.2 起一直用它，在舊系統上實測過）
    nonisolated private static func attach(_ dmg: URL, at mount: URL) -> (tool: String, arguments: [String])? {
        if run("/usr/sbin/diskutil", ["image", "attach", "--readOnly", "--nobrowse", "--mountPoint", mount.path, dmg.path]) == 0 {
            return ("/usr/sbin/diskutil", ["eject", "force", mount.path])
        }
        // 保險起見確認掛載點還在，再交給 hdiutil
        try? FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        if run("/usr/bin/hdiutil", ["attach", dmg.path, "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", mount.path]) == 0 {
            return ("/usr/bin/hdiutil", ["detach", mount.path, "-force"])
        }
        return nil
    }

    /// 寫一個小腳本：等這個 App 結束後換上新版（換不過去就放回原本的版本）並重新開啟。
    /// 目標還不存在時（從 DMG 打開、「應用程式」裡還沒有）直接放進去
    nonisolated private static func launchInstaller(staged: URL, target: URL) throws {
        let script = staged.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("install.sh")
        try """
        #!/bin/sh
        pid="$1"; target="$2"; staged="$3"
        i=0
        while kill -0 "$pid" 2>/dev/null && [ $i -lt 100 ]; do /bin/sleep 0.1; i=$((i + 1)); done
        backup="${target%.app}.previous.app"
        /bin/rm -rf "$backup"
        if { [ ! -e "$target" ] || /bin/mv "$target" "$backup"; } && /bin/mv "$staged" "$target"; then
          /bin/rm -rf "$backup"
        elif [ ! -d "$target" ] && [ -d "$backup" ]; then
          /bin/mv "$backup" "$target"
        fi
        /usr/bin/xattr -dr com.apple.quarantine "$target" 2>/dev/null
        /usr/bin/open "$target"
        /bin/rm -rf "$(/usr/bin/dirname "$0")"
        """.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path, String(ProcessInfo.processInfo.processIdentifier), target.path, staged.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    /// 開發用快照：直接設定狀態，檢查各狀態的版面
    func loadPreview(_ state: State) { self.state = state }

    nonisolated private static func run(_ path: String, _ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return -1 }
        process.waitUntilExit()
        return process.terminationStatus
    }
}
