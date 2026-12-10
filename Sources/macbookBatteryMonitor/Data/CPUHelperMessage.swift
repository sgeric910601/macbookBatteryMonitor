import Foundation

/// root 輔助程式（CPUPowerHelper）沒有 App 的翻譯檔，透過 XPC 回傳的錯誤訊息是繁中原文。
/// 顯示前在 App 端換成目前的介面語言；對不上的（例如之後才新增的訊息）照原樣顯示。
/// 這裡的原文要和 Sources/CPUPowerHelper/main.swift 一致；之後輔助程式改用錯誤代碼時一起拿掉（見 docs/localization.md）
enum CPUHelperMessage {
    static func localized(_ message: String) -> String {
        switch message {
        case "服務已停用":  // l10n-ignore: 比對輔助程式送來的原文
            return String(localized: "服務已停用")
        case "系統 CPU 取樣意外停止，請重新啟用功能。":  // l10n-ignore: 比對輔助程式送來的原文
            return String(localized: "系統 CPU 取樣意外停止，請重新啟用功能。")
        case "無法啟動系統 CPU 取樣。":  // l10n-ignore: 比對輔助程式送來的原文
            return String(localized: "無法啟動系統 CPU 取樣。")
        case "喚醒時間超出允許範圍":  // l10n-ignore: 比對輔助程式送來的原文
            return String(localized: "喚醒時間超出允許範圍")
        default:
            break
        }
        if let detail = remainder(of: message, prefix: "服務移除失敗：", suffix: "") {  // l10n-ignore: 比對輔助程式送來的原文
            return String(localized: "服務移除失敗：\(detail)")
        }
        if let code = remainder(of: message, prefix: "macOS 沒有接受喚醒排程（", suffix: "）") {  // l10n-ignore: 比對輔助程式送來的原文
            return String(localized: "macOS 沒有接受喚醒排程（\(code)）")
        }
        return message
    }

    /// 去掉前後固定文字後剩下的部分（系統錯誤說明或代碼）；不符合時是 nil
    private static func remainder(of message: String, prefix: String, suffix: String) -> String? {
        guard message.hasPrefix(prefix), message.hasSuffix(suffix), message.count >= prefix.count + suffix.count else { return nil }
        return String(message.dropFirst(prefix.count).dropLast(suffix.count))
    }
}
