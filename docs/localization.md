# 介面語言（翻譯）寫法

App 的介面跟著 macOS 的系統語言：**中文系統（繁體、簡體、香港、台灣、粵語）一律顯示繁體中文，其他語言一律顯示英文**。

## 機制

- 程式裡照舊直接寫繁體中文。這段中文同時是翻譯表的「鍵」，所以中文介面不需要任何翻譯檔。
- 英文翻譯只有一份：`Resources/Localization/en.lproj/Localizable.strings`（一般字串）與 `Localizable.stringsdict`（要分單複數的字串）。
- `Resources/Info.plist` 的開發語言是英文：系統語言沒有對應翻譯（法文、日文…）時落到英文。
- `Scripts/install-localizations.sh`（`build.sh` 呼叫）把英文表放進 App，並為中文資料夾產生「鍵＝值」的表，另外寫各語言的 App 名稱與權限說明。
- 使用者語言順序裡第一個「有支援」的語言勝出，例如「日文、繁中」會得到繁中。這是 macOS 的標準行為。
- 簡體中文系統的介面是繁中，但日期、時間由系統依簡體格式化（例：周四／週四）。
- 測試時不用改整台 Mac 的語言：「系統設定 → 一般 → 語言與地區 → 應用程式」可以只改這個 App 的語言。

## 寫法規則

1. **SwiftUI 會自動翻譯的位置直接寫中文字面值**，只要在英文表加一條：
   `Text("剩餘時間")`、`Button("取消")`、`Label("…", systemImage:)`、`Toggle("…", isOn:)`、`.help("…")`、`.accessibilityLabel("…")` 等。
   三元運算兩邊都是字面值也可以：`Text(flag ? "開啟" : "關閉")`。
2. **字串先變成 `String` 再顯示的，要用 `String(localized: "中文")`**：
   存在變數或 `String` 參數裡的文字、AppKit 的選單／提示框／工具提示、通知、模型裡列舉的 `title`。
   `Text(變數)`、`Text(cond ? "字面值" : 變數)`、`"字串" + "字串"` 都**不會**翻譯。
3. **插值只放 `String` 和整數**：浮點數、列舉、`Error`、Optional 先轉成字串再插值
   （浮點數會變成 6 位小數；其他型別在 `String(localized:)` 裡無法編譯）。
4. **不要照中文語序拼接**：`"啟用" + title`、`text + "（約 3 天）"` 要改成一整句的格式字串，
   英文需要時用 `%1$@`、`%2$@` 調換順序。
5. **只拿來顯示的私有元件**，參數型別用 `LocalizedStringKey`，呼叫處的字面值就會自動翻譯；
   並把元件登記到 `Scripts/check-localization.py` 的 `PROJECT_LOCALIZING_CALLS`。
   還要收已經是顯示用文字的 `String` 時，那個版本加標籤（例如 `InfoRow(verbatim: name, …)`），
   **不要只靠 `@_disfavoredOverload` 分開兩個沒有標籤的版本**：其他參數是 `x ?? "—"`、三元運算這類運算式時，
   編譯器會選到收 `String` 的版本，字面值就不會翻譯。
6. **一詞多義**：同一個中文在不同地方要不同的英文時（例如「關閉」是 Off 還是 Close），
   用語意鍵 `String(localized: "menu.close", defaultValue: "關閉")`，英文表寫 `"menu.close" = "Close";`。
   中文系統會顯示 `defaultValue`。
7. **原始值是中文、又被當成身分或存起來的列舉**，原始值不要改（會讓存好的設定失效），另外加顯示用的名稱。
8. **開發者看的文字不翻**：`print`、`Logger`、記錄檔、`--dump-*` 診斷輸出。
   程式內部拿來比對的中文（例如用視窗標題找視窗）在那一行加上 `// l10n-ignore: 原因`。

## 英文表怎麼寫

- 一行一條：`"中文" = "English";`，可以用 `/* 說明 */` 分段。
- 鍵要和程式產生的完全一樣：字串有插值時，`String` 寫成 `%@`、整數寫成 `%lld`，字面的 `%` 寫成 `%%`；
  沒有插值的字串，`%` 照原樣寫一個。
  例：`Text("充到 \(limit)%")`（`limit` 是 `Int`）→ `"充到 %lld%%" = "To %lld%%";`
- 英文要分單複數的（`1 time`／`2 times`）放 `Localizable.stringsdict`，同一個鍵不要兩邊都放。
  時間單位盡量用縮寫（`min`、`h`、`s`）避開單複數。
- 英文用 macOS 的大小寫習慣：選單項目、按鈕、視窗與卡片標題、提示框與通知標題用每字首大寫（Title Case），
  標籤、說明、狀態文字、工具提示用句首大寫。同一個中文兩種用法都有時，用語意鍵分開（例：`card.chargeLimit`）。
- 設定路徑用 →（例：System Settings → Battery），和 README.en.md 一致。
- **格式符號的型別要在 Mac 上才查得到**：`check-localization.py` 比對時把 `%@`、`%lld` 都當成佔位，
  程式產生 `%lld`、表裡寫成 `%@` 時，Linux 上不會發現；Mac 上的 `Scripts/check-localization-compiled.sh`
  用編譯器列出的鍵逐字比對才會抓到（GitHub 的自動編譯會跑）。它也會抓「檢查腳本以為會翻譯、編譯器卻沒列出來」的字面值
  （多半是選到收 `String` 的多載）。`localization-pending.txt` 的檔案一樣先跳過，只檢查明寫的 `String(localized:)`。
  中文字面值不要放在 `#if` 裡只有部分編譯器會編的區塊：沒被編譯的那一邊會被當成沒翻譯（真的需要時加 `// l10n-ignore:`）。

## 用語

以 `README.en.md` 的用詞為準：

| 中文 | 英文 |
|---|---|
| 智慧充電 | Smart charging |
| 充電夥伴 | Charging companion |
| 桌面寵物 | Desktop pet |
| 擴充功能 | Extension features |
| 貓咪快捷選單 | Cat quick menu |
| 充電上限 | Charge limit |
| 保養上限 | Care limit |
| 周邊設備 | Peripherals |
| 防止休眠 | Keep awake |
| 系統監控 | System monitors |
| 一鍵更新 | One-click update |
| 變壓器 | Power adapter |

## 檢查

```bash
python3 Scripts/check-localization.py            # 原始碼與英文表（Linux、macOS 都能跑）
python3 Scripts/check-localization.py --missing  # 列出還沒翻的字串（插值型別要自己確認）
Scripts/check-localization-compiled.sh           # 在 Mac 上：用編譯器列出的字串逐字比對英文表（格式符號、選錯多載）
Scripts/test-power.sh                            # 含翻譯表的單元測試
Scripts/test-localization.sh                     # 在 Mac 上、build.sh 之後：各種系統語言的實際結果與英文、繁中截圖
```

自動測試會跑上面全部。`Scripts/localization-pending.txt` 列的檔案還沒翻譯（設定視窗，下一個 PR 翻譯），檢查先跳過它們；
其他檔案，包括之後新增的檔案，寫死中文介面文字或缺翻譯都會失敗。

## 和原本不同的地方

- 詳細資訊的充電器名稱讀不到時，原本寫死英文 "Third-Party Charger"，現在中文介面顯示「第三方充電器」。

## 還沒做的

- 設定視窗（新版設定視窗 #60、功能大項 #64 已合併，下一個 PR 翻譯）與 `localization-pending.txt` 裡的其他檔案。
  到時一併把 `StartupItemsManager`、`StartupItemsView` 用視窗標題「設定」找視窗的寫法改成視窗識別碼，
  並把 `README.en.md` 裡引用的中文介面名稱改成英文；`PanelState.swift` 的 `BottomTab.title(desktop:)` 已沒有人用，到時一起拿掉。
- root 輔助程式（CPUPowerHelper）沒有 App 的翻譯檔，回傳的錯誤訊息是中文原文，目前由 `Data/CPUHelperMessage.swift` 在 App 端對照翻譯
  （輔助程式改訊息時兩邊要一起改）。下次改輔助程式時改成錯誤代碼，再拿掉這個對照。
- DMG 安裝畫面的背景圖與磁碟名稱、更新卡片裡的發行說明維持中文。
