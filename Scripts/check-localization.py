#!/usr/bin/env python3
"""檢查介面文字的翻譯（只用 Python 標準函式庫，macOS 與 Linux 都能跑）。

用法：
  python3 Scripts/check-localization.py              # 檢查原始碼與翻譯表
  python3 Scripts/check-localization.py --missing    # 列出還沒翻的字串，方便補翻譯表
  python3 Scripts/check-localization.py --check-compiled <資料夾>
      # 比對編譯器（swiftc -emit-localized-strings）列出的字串，由 Scripts/check-localization-compiled.sh 在 Mac 上執行

規則（詳見 docs/localization.md）：
  - 介面上的中文字面值要放在會翻譯的位置（Text(、Button(、String(localized: …），
    而且 en.lproj 的翻譯表要有對應的鍵。
  - 開發者看的文字（print、Logger、記錄檔、除錯工具）不翻。
  - Scripts/localization-pending.txt 列的檔案還沒翻（設定視窗，下一個 PR 翻譯），先跳過。
  - 刻意不翻的單行加上註解 `// l10n-ignore: 原因`。
"""
from __future__ import annotations

import argparse
import json
import os
import plistlib
import re
import sys
from dataclasses import dataclass, field

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCES = os.path.join(ROOT, "Sources")
TABLE_DIR = os.path.join(ROOT, "Resources", "Localization", "en.lproj")
STRINGS_FILE = os.path.join(TABLE_DIR, "Localizable.strings")
STRINGSDICT_FILE = os.path.join(TABLE_DIR, "Localizable.stringsdict")
PENDING_FILE = os.path.join(ROOT, "Scripts", "localization-pending.txt")

# 中日韓文字與全形標點（含「・」）：英文介面不該出現
CJK = re.compile(r"[\u3000-\u303f\u30fb\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uff00-\uffef]")
# 語意鍵（一詞多義時用）：只有英數與 . _ -，中文寫在 defaultValue
SEMANTIC_KEY = re.compile(r"^[a-z][A-Za-z0-9._-]*$")
IGNORE_MARK = "l10n-ignore"
PLACEHOLDER = "\x00"
TOKEN = re.compile(r"[A-Za-z_][A-Za-z0-9_]*|\?\?|[0-9.]+|\S")
RAW_STRING_START = re.compile(r'#+"')

# 開發者看的文字：整個呼叫（含裡面的插值）都不檢查。比對「接收者.函式」的結尾
IGNORED_CALLS = re.compile(
    r"(^|\.)(print|debugPrint|NSLog|os_log|fatalError|precondition|preconditionFailure|assert|assertionFailure)$"
    r"|(^|\.)(log|logger)\.(debug|info|notice|error|fault|warning|trace|critical|log)$"
    r"|^ChargingPlanLog\.shared\.write$|(^|\.)(log|logScroll|printItemWidths)$"
)
# 只在某個檔案裡算開發用的函式（名稱太常見，不能全專案都忽略）
IGNORED_FILE_CALLS = {
    "DesktopPet.swift": {"report"},  # --selftest-pet 的輸出
    "ChargingPlanController.swift": {"clear"},  # 結束排程的原因只寫進事件紀錄
    # 事件攔截重建的原因只寫進系統記錄
    "EventTapAccess.swift": {"check", "handleLoss"},
    "InputTap.swift": {"reenable", "start"},
    "ScrollDirection.swift": {"startIfTrusted", "reenable"},
}
# 整個檔案都是開發用工具或別的行程（root 輔助程式沒有 App 的翻譯檔，它的訊息由 App 端的 CPUHelperMessage 翻譯）
IGNORED_FILES = (
    "Sources/macbookBatteryMonitor/DumpSensors.swift",
    "Sources/macbookBatteryMonitor/Monitors/MonitorDebug.swift",
    "Sources/CPUPowerHelper/",
)

# 會把字串字面值當成可翻譯文字的呼叫：函式名稱 → 允許的參數（整數＝第幾個不具名參數，字串＝參數標籤）
LOCALIZING_CALLS: dict[str, set] = {
    "Text": {0}, "Button": {0}, "Label": {0}, "Toggle": {0}, "Picker": {0}, "Menu": {0},
    "Section": {0}, "Link": {0}, "TextField": {0}, "SecureField": {0}, "LabeledContent": {0},
    "Stepper": {0}, "DatePicker": {0}, "ProgressView": {0}, "GroupBox": {0}, "DisclosureGroup": {0},
    "ContentUnavailableView": {0},
    "LocalizedStringKey": {0}, "LocalizedStringResource": {0},
    "String": {"localized", "defaultValue"},
    # 修飾器（.help(…) 這類）
    ".help": {0}, ".accessibilityLabel": {0}, ".accessibilityHint": {0}, ".accessibilityValue": {0},
    ".navigationTitle": {0}, ".alert": {0}, ".confirmationDialog": {0}, ".badge": {0},
    ".accessibilityAction": {"named"},
    # Swift Charts 的 .value("時間", …)：圖表的無障礙標籤
    ".value": {0},
}
# 專案裡收 LocalizedStringKey 的元件與函式（見 docs/localization.md）。
# 名稱常見（row、column…）的寫成「檔名:名稱」，只在那個檔案算數
PROJECT_LOCALIZING_CALLS: dict[str, set] = {
    "PanelView.swift:row": {0},
    "DetailsGridView.swift:column": {0},
    "DailyRecapView.swift:metric": {0},
    "DailyRecapView.swift:wide": {0},
    "MonitorPanels.swift:InfoRow": {0},
    "MonitorPanels.swift:temperatureRow": {0},
    "MonitorPanels.swift:note": {0},
    "HistoryChartView.swift:legendItem": {1},
}


@dataclass
class Scope:
    kind: str            # "(", "[", "{", "interp"
    callee: str = ""     # "(" 前面的名稱（含接收者，例如 Self.log.notice、.help）
    tokens: list = field(default_factory=list)


@dataclass
class Literal:
    path: str
    line: int
    text: str            # 插值換成 PLACEHOLDER 的內容（已解開跳脫字元）
    has_interp: bool
    scopes: list         # 由外到內的 Scope（不含自己）
    index: int = -1      # 在最內層 Scope.tokens 裡的位置


def unescape_swift(s: str) -> str:
    def rep(m: re.Match) -> str:
        c = m.group(1)
        if c.startswith("u{"):
            return chr(int(c[2:-1], 16))
        return {"n": "\n", "t": "\t", "r": "\r", "0": "\0", '"': '"', "'": "'", "\\": "\\"}.get(c, c)
    return re.sub(r"\\(u\{[0-9a-fA-F]+\}|.)", rep, s)


class SwiftScanner:
    """粗略但夠用的 Swift 掃描器：找出字串字面值、它所在的呼叫與前後的記號。"""

    def __init__(self, path: str, src: str):
        self.path, self.src, self.n = path, src, len(src)
        self.literals: list[Literal] = []
        self.stack: list[Scope] = [Scope("{")]
        self.line_starts = [0] + [i + 1 for i, c in enumerate(src) if c == "\n"]

    def line_of(self, pos: int) -> int:
        lo, hi = 0, len(self.line_starts) - 1
        while lo < hi:
            mid = (lo + hi + 1) // 2
            if self.line_starts[mid] <= pos:
                lo = mid
            else:
                hi = mid - 1
        return lo + 1

    def emit(self, tok) -> None:
        self.stack[-1].tokens.append(tok)

    def scan(self) -> list[Literal]:
        self.scan_code(0, stop_at_close=False)
        return self.literals

    def callee_before(self) -> str:
        toks = self.stack[-1].tokens
        parts: list[str] = []
        i = len(toks) - 1
        while i >= 0 and isinstance(toks[i], str):
            t = toks[i]
            if re.match(r"^[A-Za-z_][A-Za-z0-9_]*$", t):
                parts.insert(0, t)
                if i > 0 and toks[i - 1] == ".":
                    parts.insert(0, ".")
                    i -= 2
                    continue
            break
        name = "".join(parts)
        return name

    def scan_code(self, i: int, stop_at_close: bool) -> int:
        depth = 0
        src, n = self.src, self.n
        while i < n:
            c = src[i]
            if c.isspace():  # 含全形空白、不換行空白
                i += 1
            elif src.startswith("//", i):
                j = src.find("\n", i)
                i = n if j < 0 else j
            elif src.startswith("/*", i):
                j = src.find("*/", i + 2)
                i = n if j < 0 else j + 2
            elif c == '"' or (c == "#" and RAW_STRING_START.match(src, i)):
                i = self.scan_string(i)
            elif c in "([{":
                callee = self.callee_before() if c == "(" else ""
                self.emit(c)
                self.stack.append(Scope(c, callee))
                depth += 1
                i += 1
            elif c in ")]}":
                if depth == 0 and stop_at_close:
                    return i + 1
                if len(self.stack) > 1:
                    self.stack.pop()
                depth = max(0, depth - 1)
                self.emit(c)
                i += 1
            else:
                m = TOKEN.match(src, i)
                token = m.group(0) if m else c
                self.emit(token)
                i += len(token)
        return i

    def scan_string(self, i: int) -> int:
        start = i
        hashes = 0
        while self.src[i] == "#":
            hashes += 1
            i += 1
        multi = self.src.startswith('"""', i)
        quote = '"""' if multi else '"'
        i += len(quote)
        close = quote + "#" * hashes
        interp_open = "\\" + "#" * hashes + "("
        parts: list[str] = []
        has_interp = False
        buf = ""
        lit = Literal(self.path, self.line_of(start), "", False, list(self.stack))
        self.emit(lit)
        lit.index = len(self.stack[-1].tokens) - 1
        while i < self.n:
            if self.src.startswith(close, i):
                i += len(close)
                break
            if self.src.startswith(interp_open, i):
                parts.append(buf)
                buf = ""
                has_interp = True
                self.stack.append(Scope("interp"))
                i = self.scan_code(i + len(interp_open), stop_at_close=True)
                self.stack.pop()
                parts.append(PLACEHOLDER)
                continue
            if hashes == 0 and self.src[i] == "\\":
                buf += self.src[i:i + 2]
                i += 2
                continue
            if not multi and self.src[i] == "\n":
                break
            buf += self.src[i]
            i += 1
        parts.append(buf)
        text = "".join(p if p == PLACEHOLDER else (p if hashes else unescape_swift(p)) for p in parts)
        if multi:
            text = dedent_multiline(text)
        lit.text, lit.has_interp = text, has_interp
        self.literals.append(lit)
        return i


def dedent_multiline(text: str) -> str:
    lines = text.split("\n")
    if lines and lines[0].strip() == "":
        lines = lines[1:]
    indent = len(lines[-1]) - len(lines[-1].lstrip()) if lines else 0
    if lines and lines[-1].strip() == "":
        lines = lines[:-1]
    return "\n".join(l[indent:] for l in lines)


# ---------- 翻譯表 ----------

SPEC = re.compile(r"%(?:(\d+)\$)?(?:#@[A-Za-z0-9_]+@|[-+ 0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|L|z|t|j)?[@dDiuUxXoOfFeEgGcCsSpaA])")
STRINGS_LINE = re.compile(r'^"((?:[^"\\]|\\.)*)" = "((?:[^"\\]|\\.)*)";$')


def unescape_strings(s: str) -> str:
    def rep(m: re.Match) -> str:
        c = m.group(1)
        if c.startswith("U"):
            return chr(int(c[1:], 16))
        return {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\"}.get(c, c)
    return re.sub(r"\\(U[0-9a-fA-F]{4}|.)", rep, s)


def spec_types(fmt: str) -> list[str] | None:
    """依參數順序列出格式符號型別；位置混用或有缺號時回傳 None"""
    fmt = fmt.replace("%%", "")
    found = [(m.group(1), normalize_type(m.group(0))) for m in SPEC.finditer(fmt)]
    if not found:
        return []
    if all(pos is None for pos, _ in found):
        return [t for _, t in found]
    if any(pos is None for pos, _ in found):
        return None
    by_pos: dict[int, str] = {}
    for pos, t in found:
        if by_pos.get(int(pos), t) != t:
            return None
        by_pos[int(pos)] = t
    if sorted(by_pos) != list(range(1, len(by_pos) + 1)):
        return None
    return [by_pos[k] for k in sorted(by_pos)]


def normalize_type(spec: str) -> str:
    spec = re.sub(r"^%(\d+\$)?", "%", spec)
    if "#@" in spec:
        return "plural"
    return re.sub(r"^%[-+ 0#]*\d*(\.\d+)?", "%", spec)


def compare_form(key: str) -> str:
    """把鍵轉成和原始碼字面值比對用的形式：格式符號換成 PLACEHOLDER，%% 換回 %"""
    if not SPEC.search(key.replace("%%", "")):
        return key
    return SPEC.sub(PLACEHOLDER, key.replace("%%", "\x01")).replace("\x01", "%")


@dataclass
class Table:
    entries: dict[str, str]          # 鍵 → 英文
    plural_keys: set[str]
    errors: list[str]


def load_table() -> Table:
    errors: list[str] = []
    entries: dict[str, str] = {}
    rel = os.path.relpath(STRINGS_FILE, ROOT)
    if os.path.exists(STRINGS_FILE):
        with open(STRINGS_FILE, encoding="utf-8") as f:
            for no, raw in enumerate(f, 1):
                line = raw.rstrip("\n")
                if not line.strip() or re.match(r"^/\*.*\*/$", line.strip()):
                    continue
                m = STRINGS_LINE.match(line)
                if not m:
                    errors.append(f"{rel}:{no}: 格式不對，要一行一條：\"中文\" = \"English\";")
                    continue
                key, value = unescape_strings(m.group(1)), unescape_strings(m.group(2))
                if key in entries:
                    errors.append(f"{rel}:{no}: 重複的鍵：{key!r}")
                entries[key] = value
                errors += check_entry(rel, no, key, value)
    plural_keys = load_plurals(errors)
    for key in plural_keys & set(entries):
        errors.append(f"{rel}: {key!r} 同時在 .strings 和 .stringsdict，只能放一邊")
    return Table(entries, plural_keys, errors)


def check_entry(rel: str, no: int, key: str, value: str) -> list[str]:
    errors = []
    if not CJK.search(key) and not SEMANTIC_KEY.match(key):
        errors.append(f"{rel}:{no}: 鍵 {key!r} 不是中文也不是語意鍵（沒有中文的字串不用翻）")
    if CJK.search(value):
        errors.append(f"{rel}:{no}: 英文翻譯裡有中文：{value!r}")
    if not value.strip():
        errors.append(f"{rel}:{no}: 英文翻譯是空的：{key!r}")
    # 鍵沒有格式符號時不是格式字串，值裡的 % 照原樣顯示，不用比對
    kt = spec_types(key)
    vt = spec_types(value) if kt != [] else []
    if kt is None or vt is None or kt != vt:
        errors.append(f"{rel}:{no}: 格式符號對不上：{key!r} → {value!r}")
    if not SPEC.search(key.replace("%%", "")) and "%%" in key:
        errors.append(f"{rel}:{no}: 沒有插值的字串，鍵裡的 % 不用寫成 %%：{key!r}")
    return errors


def load_plurals(errors: list[str]) -> set[str]:
    if not os.path.exists(STRINGSDICT_FILE):
        return set()
    rel = os.path.relpath(STRINGSDICT_FILE, ROOT)
    try:
        with open(STRINGSDICT_FILE, "rb") as f:
            data = plistlib.load(f)
    except Exception as exc:  # noqa: BLE001 — 任何解析錯誤都要回報
        errors.append(f"{rel}: 讀不進來：{exc}")
        return set()
    for key, entry in data.items():
        fmt = entry.get("NSStringLocalizedFormatKey", "") if isinstance(entry, dict) else ""
        names = re.findall(r"%(?:\d+\$)?#@([A-Za-z0-9_]+)@", fmt)
        if not names:
            errors.append(f"{rel}: {key!r} 缺少 NSStringLocalizedFormatKey 或 %#@變數@")
            continue
        for name in names:
            var = entry.get(name)
            if not isinstance(var, dict) or var.get("NSStringFormatSpecTypeKey") != "NSStringPluralRuleType":
                errors.append(f"{rel}: {key!r} 的變數 {name} 結構不對")
                continue
            if "one" not in var or "other" not in var:
                errors.append(f"{rel}: {key!r} 的變數 {name} 要有 one 和 other")
            for form, text in var.items():
                if form.startswith("NS"):
                    continue
                if CJK.search(str(text)):
                    errors.append(f"{rel}: {key!r} 的 {form} 有中文")
    return set(data)


# ---------- 原始碼 ----------

def load_pending() -> set[str]:
    if not os.path.exists(PENDING_FILE):
        return set()
    with open(PENDING_FILE, encoding="utf-8") as f:
        return {l.strip() for l in f if l.strip() and not l.lstrip().startswith("#")}


def swift_files() -> list[str]:
    out = []
    for dirpath, _, files in os.walk(SOURCES):
        out += [os.path.join(dirpath, f) for f in files if f.endswith(".swift")]
    return sorted(out)


def scan_all() -> tuple[list[Literal], dict[str, list[str]]]:
    literals: list[Literal] = []
    lines: dict[str, list[str]] = {}
    for path in swift_files():
        rel = os.path.relpath(path, ROOT)
        with open(path, encoding="utf-8") as f:
            src = f.read()
        lines[rel] = src.split("\n")
        literals += SwiftScanner(rel, src).scan()
    return literals, lines


def line_ignored(path: str, line: int, lines: dict[str, list[str]]) -> bool:
    """整個檔不翻，或那一行（或正上方的註解行）有 l10n-ignore 標記"""
    if path.startswith(IGNORED_FILES) or path in IGNORED_FILES:
        return True
    file_lines = lines.get(path, [])
    here = file_lines[line - 1] if 0 < line <= len(file_lines) else ""
    above = file_lines[line - 2].strip() if 1 < line <= len(file_lines) + 1 else ""
    return IGNORE_MARK in here or (above.startswith("//") and IGNORE_MARK in above)


def is_ignored(lit: Literal, lines: dict[str, list[str]]) -> bool:
    if any(s.kind == "(" and IGNORED_CALLS.search(s.callee) for s in lit.scopes):
        return True
    file_calls = IGNORED_FILE_CALLS.get(os.path.basename(lit.path), set())
    if any(s.kind == "(" and callee_name(s.callee).lstrip(".") in file_calls for s in lit.scopes):
        return True
    return line_ignored(lit.path, lit.line, lines)


def argument_tokens(scope: Scope, index: int) -> tuple[int, str | None, list]:
    """回傳（第幾個參數、參數標籤、這個參數的記號）"""
    toks = scope.tokens
    start = index
    while start > 0 and toks[start - 1] != ",":
        start -= 1
    end = index
    while end + 1 < len(toks) and toks[end + 1] != ",":
        end += 1
    position = sum(1 for t in toks[:start] if t == ",")
    label = None
    if start + 1 <= end and toks[start + 1] == ":" and isinstance(toks[start], str):
        label, start = toks[start], start + 2
    return position, label, toks[start:end + 1]


def is_ternary_mark(tokens: list, i: int) -> bool:
    return tokens[i] == "?" and not (i + 1 < len(tokens) and tokens[i + 1] == ".")


def is_pure_literal(tokens: list) -> bool:
    """參數只有字面值，或三元運算的每一支都是字面值（例：flag ? "開" : "關"）。
    混了 String 變數或 + 串接時型別會變成 String，SwiftUI 就不會翻譯"""
    if len(tokens) == 1:
        return isinstance(tokens[0], Literal)
    marks = [i for i in range(len(tokens)) if is_ternary_mark(tokens, i)]
    if not marks:
        return False
    q, depth = marks[0], 0
    for i in range(q + 1, len(tokens)):
        if is_ternary_mark(tokens, i):
            depth += 1
        elif tokens[i] == ":":
            if depth == 0:
                return is_pure_literal(tokens[q + 1:i]) and is_pure_literal(tokens[i + 1:])
            depth -= 1
    return False


def callee_name(callee: str) -> str:
    return callee if callee.startswith(".") else callee.split(".")[-1]


def is_localized(lit: Literal) -> bool:
    scope = lit.scopes[-1]
    if scope.kind != "(":
        return False
    name = callee_name(scope.callee)
    file_key = f"{os.path.basename(lit.path)}:{name}"
    allowed = LOCALIZING_CALLS.get(name) or PROJECT_LOCALIZING_CALLS.get(file_key) or PROJECT_LOCALIZING_CALLS.get(name)
    if not allowed:
        return False
    position, label, tokens = argument_tokens(scope, lit.index)
    if not is_pure_literal(tokens):
        return False
    return (label in allowed) if label is not None else (position in allowed)


def is_explicit(lit: Literal) -> bool:
    """明寫 String(localized: …) 的字面值（待翻檔案裡也要有翻譯）"""
    scope = lit.scopes[-1]
    return scope.kind == "(" and callee_name(scope.callee) == "String" and label_of(lit) == "localized"


def semantic_key_for(lit: Literal) -> str | None:
    """String(localized: "state.off", defaultValue: "關閉") 的 defaultValue 對應的語意鍵"""
    scope = lit.scopes[-1]
    toks = scope.tokens
    for j, t in enumerate(toks[:-2]):
        if t == "localized" and toks[j + 1] == ":" and isinstance(toks[j + 2], Literal):
            text = toks[j + 2].text
            return text if SEMANTIC_KEY.match(text) else None
    return None


def label_of(lit: Literal) -> str | None:
    return argument_tokens(lit.scopes[-1], lit.index)[1] if lit.scopes[-1].kind == "(" else None


def show(text: str) -> str:
    return text.replace(PLACEHOLDER, "\\(…)").replace("\n", "\\n")


def table_has(table: Table, lit: Literal) -> bool:
    """有插值的字面值比對「格式符號換成佔位」後的鍵；沒有插值的字面值，執行時的鍵就是原文（% 不會變成 %%）"""
    keys = set(table.entries) | table.plural_keys
    if not lit.has_interp:
        return lit.text in keys
    return lit.text in {compare_form(k) for k in keys}


def check_sources(table: Table, literals: list[Literal], lines, pending: set[str]) -> list[str]:
    errors: list[str] = []
    for lit in literals:
        if not CJK.search(lit.text) or is_ignored(lit, lines):
            continue
        if lit.path in pending and not is_explicit(lit):
            continue
        where = f"{lit.path}:{lit.line}"
        if not is_localized(lit):
            errors.append(f"{where}: 寫死的中文介面文字，要放進 Text(…) 或 String(localized: …)：\"{show(lit.text)}\"")
            continue
        if label_of(lit) == "defaultValue" and lit.scopes[-1].callee.endswith("String"):
            key = semantic_key_for(lit)
            if key is None:
                errors.append(f"{where}: defaultValue 要搭配語意鍵 localized: \"xxx.yyy\"")
            elif key not in table.entries:
                errors.append(f"{where}: 翻譯表缺少語意鍵 {key!r}")
            continue
        if not table_has(table, lit):
            errors.append(f"{where}: 翻譯表缺少：\"{show(lit.text)}\"")
    return errors


def check_unused(table: Table, literals: list[Literal]) -> list[str]:
    used = {lit.text for lit in literals}
    used_raw = {lit.text for lit in literals if not lit.has_interp}
    rel = os.path.relpath(STRINGS_FILE, ROOT)
    errors = []
    for key in sorted(set(table.entries) | table.plural_keys):
        if SEMANTIC_KEY.match(key):
            if key not in used:
                errors.append(f"{rel}: 沒有程式用到的語意鍵：{key!r}")
        elif key not in used_raw and compare_form(key) not in used:
            errors.append(f"{rel}: 沒有程式用到的條目（可能改字或格式符號不對）：{key!r}")
    return errors


# ---------- 編譯器列出的字串（Scripts/check-localization-compiled.sh） ----------

# 這個字串一定要出現在編譯器輸出裡，否則代表沒有加 -emit-localized-strings，檢查等於沒做
COMPILED_PROBE = ("Sources/macbookBatteryMonitor/LocalizationSelfTest.swift", "計算中…")


@dataclass(frozen=True)
class CompiledKey:
    path: str            # 相對於專案根目錄
    line: int
    key: str             # 執行時查表用的鍵；格式符號由編譯器依插值的型別產生（%@、%lld、%.1f…）


def load_compiled(directory: str) -> tuple[list[CompiledKey], set[str], list[str]]:
    """讀 swiftc -emit-localized-strings 寫出的 .stringsdata（每個原始檔一份 JSON）"""
    keys: list[CompiledKey] = []
    covered: set[str] = set()
    errors: list[str] = []
    root = os.path.realpath(ROOT)
    for dirpath, _, files in os.walk(directory):
        for name in sorted(files):
            if not name.endswith(".stringsdata"):
                continue
            path = os.path.join(dirpath, name)
            try:
                with open(path, encoding="utf-8") as f:
                    data = json.load(f)
            except (OSError, ValueError) as e:
                errors.append(f"{path}: 讀不進來：{e}")
                continue
            if not isinstance(data, dict) or data.get("version") != 1:
                errors.append(f"{path}: 不認得的格式（version 不是 1），要更新這個檢查")
                continue
            source = os.path.realpath(str(data.get("source", "")))
            if not source.startswith(root + os.sep) or not os.path.exists(source):
                continue  # 別的專案，或已刪除的檔案留下的舊結果
            rel = os.path.relpath(source, root)
            try:
                entries = (data.get("tables") or {}).get("Localizable") or []
                found = [CompiledKey(rel, int(e["location"]["startingLine"]), str(e["key"])) for e in entries]
            except (AttributeError, KeyError, TypeError, ValueError):
                errors.append(f"{path}: 看不懂的內容，要更新這個檢查")
                continue
            covered.add(rel)
            keys += found
    return keys, covered, errors


def literal_lines(lit: Literal, lines: dict[str, list[str]]) -> range:
    """字面值在原始碼裡佔的行：單行字面值就是那一行；三個引號的多行字面值從開頭的 \"\"\" 到結尾"""
    file_lines = lines.get(lit.path, [])
    here = file_lines[lit.line - 1] if 0 < lit.line <= len(file_lines) else ""
    if '"""' not in here:
        return range(lit.line, lit.line + 1)
    return range(lit.line, lit.line + lit.text.count("\n") + 3)


def key_matches(lit: Literal, key: str) -> bool:
    """執行時的鍵是不是這個字面值產生的：有插值的比對格式符號換成佔位的形式，沒有插值的就是原文"""
    return compare_form(key) == lit.text if lit.has_interp else key == lit.text


def check_compiled(directory: str, table: Table, literals: list[Literal], lines, pending: set[str]) -> list[str]:
    keys, covered, errors = load_compiled(directory)
    if not any((k.path, k.key) == COMPILED_PROBE for k in keys):
        probe = (f"{directory}: 編譯器輸出裡沒有 {COMPILED_PROBE[0]} 的「{COMPILED_PROBE[1]}」，"
                 "這項檢查無效（編譯時要加 -emit-localized-strings）")
        return errors + [probe]
    table_keys = set(table.entries) | table.plural_keys
    compiled_at: dict[tuple[str, int], list[str]] = {}
    for k in keys:
        compiled_at.setdefault((k.path, k.line), []).append(k.key)
    literals_at: dict[tuple[str, int], list[Literal]] = {}
    for lit in literals:
        literals_at.setdefault((lit.path, lit.line), []).append(lit)

    # 1. 編譯器產生的中文鍵要一字不差地在英文表裡（格式符號的型別也要對，例如 %lld 不能寫成 %@）
    for k in keys:
        if not CJK.search(k.key) or k.key in table_keys or line_ignored(k.path, k.line, lines):
            continue
        owner = next((lit for lit in literals_at.get((k.path, k.line), []) if key_matches(lit, k.key)), None)
        if owner is not None and is_ignored(owner, lines):
            continue
        if k.path in pending and not (owner is not None and is_explicit(owner)):
            continue
        errors.append(f"{k.path}:{k.line}: 翻譯表缺少編譯器產生的鍵（格式符號要一模一樣）：{k.key!r}")

    # 2. 這個腳本認為會翻譯的中文字面值，編譯器也要真的列為要翻譯：
    #    同名的元件另有收 String 的版本時，可能被選到那個版本，英文介面就會顯示中文
    missing_files: set[str] = set()
    for lit in literals:
        if not CJK.search(lit.text) or is_ignored(lit, lines) or not is_localized(lit):
            continue
        if (lit.path in pending and not is_explicit(lit)) or label_of(lit) == "defaultValue":
            continue
        if lit.path not in covered:
            if lit.path not in missing_files:
                missing_files.add(lit.path)
                errors.append(f"{lit.path}: 編譯器輸出裡沒有這個檔（檔名和別的檔重複時會互相蓋掉）")
            continue
        if not any(key_matches(lit, key) for no in literal_lines(lit, lines) for key in compiled_at.get((lit.path, no), [])):
            errors.append(f"{lit.path}:{lit.line}: 編譯器沒有把這段文字列為要翻譯"
                          f"（多半是選到收 String 的版本），英文介面會顯示中文：\"{show(lit.text)}\"")
    return errors


def print_missing(table: Table, literals: list[Literal], lines, pending: set[str]) -> None:
    seen: set[str] = set()
    for lit in literals:
        if not CJK.search(lit.text) or is_ignored(lit, lines) or (lit.path in pending and not is_explicit(lit)):
            continue
        if table_has(table, lit) or lit.text in seen or label_of(lit) == "defaultValue":
            continue
        seen.add(lit.text)
        key = lit.text.replace("%", "%%") if lit.has_interp else lit.text
        key = key.replace(PLACEHOLDER, "%@").replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
        print(f'/* {lit.path}:{lit.line}（插值型別請自己確認） */\n"{key}" = "";')


def main() -> int:
    parser = argparse.ArgumentParser(description="檢查介面文字的翻譯")
    parser.add_argument("--missing", action="store_true", help="列出還沒翻的字串")
    parser.add_argument("--check-compiled", metavar="DIR",
                        help="比對編譯器列出的字串（.stringsdata），見 Scripts/check-localization-compiled.sh")
    args = parser.parse_args()
    table = load_table()
    literals, lines = scan_all()
    pending = load_pending()
    if args.missing:
        print_missing(table, literals, lines, pending)
        return 0
    if args.check_compiled:
        errors = check_compiled(args.check_compiled, table, literals, lines, pending)
    else:
        errors = table.errors + check_sources(table, literals, lines, pending) + check_unused(table, literals)
    for e in errors:
        print(e)
    if errors:
        print(f"\n介面文字檢查失敗：{len(errors)} 個問題（規則見 docs/localization.md）")
        return 1
    print(f"介面文字檢查通過：翻譯表 {len(table.entries) + len(table.plural_keys)} 條")
    return 0


if __name__ == "__main__":
    sys.exit(main())
