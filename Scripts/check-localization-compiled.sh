#!/bin/bash
# 在 Mac 上用編譯器列出所有會被翻譯的字串（swiftc -emit-localized-strings），再交給 check-localization.py 比對：
#   1. 編譯器產生的中文鍵要一字不差地在英文翻譯表裡（格式符號依插值型別產生，%lld 寫成 %@ 會被抓到）
#   2. check-localization.py 認為會翻譯的中文字面值，編譯器也要真的列為要翻譯
#      （元件另有收 String 的版本時可能被選到那個版本，英文介面就會顯示中文）
# 輸出一個原始檔一份、以檔名命名：只編 App 本身（--product），同名的 CPUPowerHelper/main.swift 不會蓋掉 App 的 main.swift
# 用法：Scripts/check-localization-compiled.sh
set -euo pipefail
cd "$(dirname "$0")/.."

# 增量編譯時沒改的檔不會重寫輸出，所以輸出放在專用的編譯資料夾裡、不要刪；
# 已刪除的原始檔留下的舊輸出，check-localization.py 會略過
SCRATCH=".build/l10n-keys"
OUT="$PWD/$SCRATCH/stringsdata"
mkdir -p "$OUT"
swift build --scratch-path "$SCRATCH" --product macbookBatteryMonitor \
    -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$OUT"
if [[ -z "$(find "$OUT" -name '*.stringsdata' -print -quit)" ]]; then
    echo "編譯器沒有在 $OUT 寫出任何 .stringsdata（這版編譯器可能不支援 -emit-localized-strings）：" >&2
    ls -R "$OUT" >&2 || true
fi
python3 Scripts/check-localization.py --check-compiled "$OUT"
