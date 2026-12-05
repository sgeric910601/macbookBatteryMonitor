import Foundation

/// 數值與文字之間的分隔符號：中文用全形，英文用半形。
/// 同一個符號在不同語言要不同的寫法，所以用語意鍵（見 docs/localization.md），中文系統顯示 defaultValue
enum Separator {
    /// 「85%・充電中」
    static var dot: String { String(localized: "separator.dot", defaultValue: "・") }
    /// 「2.35／2.10／1.98」
    static var slash: String { String(localized: "separator.slash", defaultValue: "／") }
    /// 「utun3、utun4」
    static var list: String { String(localized: "separator.list", defaultValue: "、") }
    /// 「Safari，已縮到最小」
    static var comma: String { String(localized: "separator.comma", defaultValue: "，") }
}
