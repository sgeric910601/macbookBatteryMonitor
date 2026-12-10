#!/bin/bash
# 把介面語言的檔案放進 App 包（build.sh 呼叫）：Scripts/install-localizations.sh <App 路徑>
#
# 規則見 docs/localization.md：介面跟著系統語言，中文系統一律繁體中文，其他語言一律英文
# （Info.plist 的開發語言是英文，沒有對應資料夾的語言就落到英文）。
# 程式裡的字串本身就是繁中原文、也是翻譯表的鍵，所以只維護英文表 Resources/Localization/en.lproj。
# 中文資料夾放由英文表的中文鍵產生的「鍵＝值」表（語意鍵只有英數，不放，改顯示程式裡的 defaultValue），
# 外加空的單複數表：系統對 .strings、.stringsdict 分開找檔案，中文資料夾缺檔就可能拿到英文的單複數表。
set -euo pipefail
cd "$(dirname "$0")/.."

APP="${1:?用法：Scripts/install-localizations.sh <App 路徑>}"
RES="$APP/Contents/Resources"
L10N="Resources/Localization"
EN_STRINGS="$L10N/en.lproj/Localizable.strings"
ZH_LANGS=(zh-Hant zh_TW zh-HK zh-Hans yue-Hant yue-Hans)

mkdir -p "$RES/en.lproj"
cp "$EN_STRINGS" "$L10N/en.lproj/Localizable.stringsdict" "$RES/en.lproj/"
for lang in "${ZH_LANGS[@]}"; do
    dir="$RES/${lang}.lproj"
    mkdir -p "$dir"
    { grep -E '^"' "$EN_STRINGS" || true; } \
        | { grep -vE '^"[A-Za-z0-9._-]+" = ' || true; } \
        | sed -E 's/^("([^"\\]|\\.)*") = .*;$/\1 = \1;/' > "$dir/Localizable.strings"
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' \
        '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
        '<plist version="1.0">' '<dict/>' '</plist>' > "$dir/Localizable.stringsdict"
done

# App 名稱與兩段權限說明，每個語言資料夾都要有（英文取 Info.plist 的基底值）
BT_ZH="「電池與系統監控」需要使用藍牙，才能讀取已連線的藍牙滑鼠、鍵盤等設備回報的電量。App 不會配對、連線或控制這些設備。"
AE_ZH="「電池與系統監控」需要透過 System Events 讀取、新增與移除「登入時打開」的項目。App 不會控制其他程式的內容。"
BT_EN="$(plutil -extract NSBluetoothAlwaysUsageDescription raw -o - Resources/Info.plist)"
AE_EN="$(plutil -extract NSAppleEventsUsageDescription raw -o - Resources/Info.plist)"
INFO_STRINGS=(
    "en|Battery & System Monitor|$BT_EN|$AE_EN"
    "zh-Hant|電池與系統監控|$BT_ZH|$AE_ZH"
    "zh_TW|電池與系統監控|$BT_ZH|$AE_ZH"
    "zh-HK|電池與系統監控|$BT_ZH|$AE_ZH"
    "yue-Hant|電池與系統監控|$BT_ZH|$AE_ZH"
    # 簡體系統的介面也是繁中；Finder 裡的 App 名稱維持簡體
    "zh-Hans|电池与系统监控|$BT_ZH|$AE_ZH"
    "yue-Hans|电池与系统监控|$BT_ZH|$AE_ZH"
)
for entry in "${INFO_STRINGS[@]}"; do
    IFS='|' read -r lang name bluetooth events <<< "$entry"
    mkdir -p "$RES/${lang}.lproj"
    printf '"CFBundleDisplayName" = "%s";\n"CFBundleName" = "%s";\n"NSBluetoothAlwaysUsageDescription" = "%s";\n"NSAppleEventsUsageDescription" = "%s";\n' \
        "$name" "$name" "$bluetooth" "$events" > "$RES/${lang}.lproj/InfoPlist.strings"
done

# 每個語言檔都要讀得進來，壞掉就停：系統讀不進翻譯表時會整份當作不存在
for file in "$RES"/*.lproj/*; do
    plutil -lint -s "$file" || { echo "語言檔格式錯誤：$file" >&2; exit 1; }
done
