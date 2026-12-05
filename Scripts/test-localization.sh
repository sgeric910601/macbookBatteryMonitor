#!/bin/bash
# 在 Mac 上檢查打包好的 App 的介面語言（CI 在 build.sh 之後執行）：
#   Scripts/test-localization.sh [App 路徑] [輸出資料夾]
#   1. 用各種系統語言（-AppleLanguages）執行 --selftest-l10n：其他語言要拿到英文、中文系統一律繁中
#   2. 用英文畫面板截圖（--snapshot）並開 -NSShowNonLocalizedStrings，查不到翻譯的中文字串交給
#      check-localization.py 檢查（抓格式符號對不上，例如程式產生 %lld、翻譯表寫 %@）
#   3. 再用繁中畫一次截圖，兩組截圖留在輸出資料夾給人看版面
set -euo pipefail
cd "$(dirname "$0")/.."

APP="${1:-build/macbookBatteryMonitor.app}"
OUT="${2:-build/l10n}"
BIN="$APP/Contents/MacOS/macbookBatteryMonitor"
SNAPSHOT_TIMEOUT=300
rm -rf "$OUT"
mkdir -p "$OUT"
failures=0

fail() { echo "❌ $*" >&2; failures=$((failures + 1)); }

# 取出 --selftest-l10n 某一行的值
value() { grep -m1 "^l10n-$1=" <<< "$2" | cut -d= -f2- || true; }

expect() {  # expect <語言設定> <名稱> <實際值> <預期值…>
    local langs="$1" name="$2" actual="$3"
    shift 3
    for wanted in "$@"; do
        [[ "$actual" == "$wanted" ]] && return 0
    done
    fail "($langs) $name 是「$actual」，預期「$*」"
}

check_language() {  # check_language <語言設定> en|zh
    local langs="$1" kind="$2" output
    output="$("$BIN" --selftest-l10n -AppleLanguages "($langs)" 2>/dev/null)" || fail "($langs) --selftest-l10n 執行失敗"
    if [[ $kind == en ]]; then
        expect "$langs" language "$(value language "$output")" en
        expect "$langs" name "$(value name "$output")" "Battery & System Monitor"
        expect "$langs" sample "$(value sample "$output")" "Calculating…"
        expect "$langs" format "$(value format "$output")" "Updated at 12:00"
        expect "$langs" plural "$(value plural "$output")" "2 times"
        expect "$langs" plural1 "$(value plural1 "$output")" "1 time"
        expect "$langs" percent "$(value percent "$output")" "Below 10%"
        expect "$langs" duration "$(value duration "$output")" "2 h 5 min"
        expect "$langs" percentMiddle "$(value percentMiddle "$output")" \
            "CPU usage has stayed above 90% for the past 5 minutes. Open the CPU panel to see which app is responsible."
        expect "$langs" semantic "$(value semantic "$output")" " · "
        [[ "$(value bluetooth "$output")" == "Battery & System Monitor uses Bluetooth"* ]] || fail "($langs) 藍牙權限說明不是英文"
    else
        expect "$langs" language "$(value language "$output")" zh-Hant zh_TW zh-HK zh-Hans yue-Hant yue-Hans
        expect "$langs" name "$(value name "$output")" "電池與系統監控" "电池与系统监控"
        expect "$langs" sample "$(value sample "$output")" "計算中…"
        expect "$langs" format "$(value format "$output")" "更新於 12:00"
        expect "$langs" plural "$(value plural "$output")" "2 次"
        expect "$langs" plural1 "$(value plural1 "$output")" "1 次"
        expect "$langs" percent "$(value percent "$output")" "已低於 10%"
        expect "$langs" duration "$(value duration "$output")" "2 小時 5 分"
        expect "$langs" percentMiddle "$(value percentMiddle "$output")" "過去 5 分鐘 CPU 使用率都在 90% 以上。打開 CPU 面板可以看是哪個 App。"
        expect "$langs" semantic "$(value semantic "$output")" "・"
        [[ "$(value bluetooth "$output")" == "「電池與系統監控」需要使用藍牙"* ]] || fail "($langs) 藍牙權限說明不是繁中"
    fi
    echo "($langs) → $(value language "$output")：$(value sample "$output")／$(value plural "$output")"
}

for langs in en en-GB fr ja de "fr, de"; do check_language "$langs" en; done
for langs in zh-Hant zh-Hant-TW zh-Hant-HK zh-Hans zh-Hans-CN zh-HK zh-MO zh-SG yue-Hant yue-Hans "ja, zh-Hant"; do
    check_language "$langs" zh
done

# 有時間上限地執行（macOS 沒有 timeout 指令）
run_limited() {  # run_limited <秒數> <記錄檔> <指令…>
    local limit="$1" log="$2"
    shift 2
    "$@" >> "$log" 2>&1 &
    local pid=$! waited=0
    while kill -0 "$pid" 2>/dev/null; do
        if (( waited >= limit )); then
            kill "$pid" 2>/dev/null || true
            fail "$* 超過 $limit 秒沒有結束"
            return 0
        fi
        sleep 1
        waited=$((waited + 1))
    done
    wait "$pid" || fail "$* 結束碼不是 0"
}

# 查不到翻譯的記錄：CFLOG_FORCE_STDERR 讓系統的記錄也寫到標準錯誤
LOG="$OUT/missing-en.log"
: > "$LOG"
started="$(date '+%Y-%m-%d %H:%M:%S')"
export CFLOG_FORCE_STDERR=YES
run_limited 60 "$LOG" "$BIN" --selftest-l10n -AppleLanguages "(en)" -NSShowNonLocalizedStrings YES
run_limited "$SNAPSHOT_TIMEOUT" "$LOG" "$BIN" --snapshot "$OUT/snapshots-en" -AppleLanguages "(en)" -NSShowNonLocalizedStrings YES
if ! grep -q "l10n-canary-swiftui" "$LOG"; then
    # 標準錯誤沒收到時，改從系統記錄撈這段時間的訊息
    log show --start "$started" --style compact --predicate 'process == "macbookBatteryMonitor"' >> "$LOG" 2>/dev/null || true
fi
unset CFLOG_FORCE_STDERR
python3 Scripts/check-localization.py --check-log "$LOG" || fail "英文截圖有查不到的翻譯（記錄：$LOG）"

run_limited "$SNAPSHOT_TIMEOUT" "$OUT/snapshot-zh.log" "$BIN" --snapshot "$OUT/snapshots-zh-Hant" -AppleLanguages "(zh-Hant)"

if (( failures > 0 )); then
    echo "介面語言檢查失敗：$failures 項" >&2
    exit 1
fi
echo "✅ 介面語言檢查通過；截圖在 $OUT"
