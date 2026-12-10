import AppKit
import Charts
import SwiftUI

/// 系統監控模組的面板。只裝 Command Line Tools 時不能用 @State，畫面只讀取各模組的資料
struct MonitorPanel: View {
    let kind: MonitorKind
    let cpu: CPUMonitor
    let memory: MemoryMonitor
    let disk: DiskMonitor
    let network: NetworkMonitor
    var memoryDiskMerged = false
    /// 只看 GPU（不加底色時選單列的 GPU 圖示）
    var gpuOnly = false
    /// GPU 有自己的圖示和面板：CPU 面板不再顯示 GPU
    var separateGPU = false
    /// 設定裡打開了網路測速才顯示測速卡片
    var showsSpeedTest = false
    var onSettings: () -> Void

    /// 磁碟頁目前顯示的外接磁碟，記憶體與磁碟合併的面板也算（本機磁碟或沒有磁碟頁時是 nil）
    @State private var ejectTarget: ExternalVolume?
    private let ejector = DiskEjector.shared

    var body: some View {
        VStack(spacing: 10) {
            // 內容比螢幕高時改成可捲動；太高的 popover 會被系統挪到圖示旁邊，不再置中在圖示下方
            HeightCap(maxHeight: Self.maxContentHeight) {
                ScrollView(.vertical) {
                    VStack(spacing: 10) {
                        switch kind {
                        case .cpu where gpuOnly: GPUPanel(cpu: cpu)
                        case .cpu: CPUPanel(cpu: cpu, showsGPU: !separateGPU)
                        case .memory:
                            MemoryPanel(memory: memory)
                            if memoryDiskMerged { DiskPanel(disk: disk) }
                        case .disk: DiskPanel(disk: disk)
                        case .network: NetworkPanel(network: network, showsSpeedTest: showsSpeedTest)
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            footer
        }
        .onPreferenceChange(DiskEjectTargetKey.self) { ejectTarget = $0 }
        .padding(Self.padding)
        // 磁碟切換列放在最上面：上方內距縮小，讓它貼近面板頂端
        .padding(.top, showsDiskPager ? -8 : 0)
        .frame(width: Self.width)
    }

    static let width: CGFloat = 340
    static let padding: CGFloat = 14
    /// 面板內容的寬度（扣掉左右內距）
    static let contentWidth = width - padding * 2

    private var showsDiskPager: Bool { kind == .disk && !disk.externalVolumes.isEmpty }

    /// 面板內容區的高度上限：可用螢幕高度扣掉箭頭、內距與頁尾
    private static var maxContentHeight: CGFloat {
        let screen = NSScreen.main ?? NSScreen.screens.first
        return max(320, (screen?.visibleFrame.height ?? 800) - 120)
    }

    private var updated: Date? {
        switch kind {
        case .cpu: return cpu.updated
        case .memory: return memory.updated
        case .disk: return disk.updated
        case .network: return network.updated
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let volume = ejectTarget, !DiskEjectStatus.fitsInPage(volume.id, disk: disk),
               ejector.ejecting == volume.id || ejector.errors[volume.id] != nil {
                DiskEjectStatus(id: volume.id)
            } else if let updated {
                Text("\(AppSettings.shared.updateText)・\(updated.formatted(date: .omitted, time: .standard))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if let volume = ejectTarget, ExternalDisk.canEject(volume.mountPoint) {
                Button { ejector.eject(volume, among: disk.externalVolumes) } label: {
                    Image(systemName: "eject")
                }
                .buttonStyle(.borderless)
                .disabled(ejector.ejecting != nil)
                // 系統以整顆實體磁碟為單位退出：同一顆磁碟的其他分割區也會一起退出
                .help(ejector.ejecting == volume.id ? String(localized: "正在退出…")
                      : String(localized: "退出「\(volume.name)」（同一顆磁碟的其他分割區也會一起退出）"))
                .accessibilityLabel("退出\(volume.name)")
            }
            Button(action: onSettings) {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("設定")
            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .help("結束\(AppEdition.appName)")
        }
    }
}

/// 子視圖的理想高度超過上限時，只佔上限高度（子視圖是 ScrollView，會自己捲動）
private struct HeightCap: Layout {
    var maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let ideal = child.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: ideal.width, height: min(ideal.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

// MARK: - 共用元件

private struct PanelHeader: View {
    let symbol: String
    let title: String
    let value: String
    let detail: String
    var tint: Color = .primary
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(.secondary)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(value)
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
    }
}

private struct InfoRow: View {
    let label: Text
    let value: String
    var tint: Color? = nil

    /// 字面值標籤：SwiftUI 直接翻譯
    init(_ label: LocalizedStringKey, _ value: String, tint: Color? = nil) {
        self.label = Text(label)
        self.value = value
        self.tint = tint
    }

    /// 已經是顯示用文字的標籤（例如記憶體分類名稱），照原樣顯示。
    /// 一定要寫 verbatim: 標籤：沒有標籤的多載在數值是 `x ?? "—"` 這類運算式時會被選中，字面值標籤就不會翻譯
    init(verbatim label: String, _ value: String, tint: Color? = nil) {
        self.label = Text(verbatim: label)
        self.value = value
        self.tint = tint
    }

    var body: some View {
        HStack {
            if let tint {
                Circle().fill(tint).frame(width: 7, height: 7)
            }
            label.foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.callout)
    }
}

/// 最近 2 分鐘的兩條線；percent 時 y 軸固定 0～100%
private struct MonitorChart: View {
    let points: [MonitorPoint]
    let a: (name: String, color: Color)
    let b: (name: String, color: Color)?
    var percent = false
    /// 上方已經有帶顏色圓點的數值列時不必重複圖例
    var showsLegend = true

    var body: some View {
        // 「最近 2 分鐘」與 Y 軸最上方的刻度都靠右，間距要夠才不會擠在一起
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                if showsLegend {
                    legend(a.name, a.color)
                    if let b { legend(b.name, b.color) }
                }
                Spacer()
                Text("最近 2 分鐘")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            if points.count < 2 {
                Text("收集中…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 70)
            } else {
                chart
                    .frame(height: 70)
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(points) { p in
                AreaMark(x: .value("時間", p.t), y: .value(a.name, p.a), series: .value("線", a.name))
                    .foregroundStyle(a.color.opacity(0.18))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("時間", p.t), y: .value(a.name, p.a), series: .value("線", a.name))
                    .foregroundStyle(a.color)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .interpolationMethod(.monotone)
            }
            if let b {
                ForEach(points) { p in
                    LineMark(x: .value("時間", p.t), y: .value(b.name, p.b), series: .value("線", b.name))
                        .foregroundStyle(b.color)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.monotone)
                }
            }
        }
        .chartXAxis(.hidden)
        .chartYScale(domain: 0...axisMax)
        .chartYAxis {
            // 固定三條刻度：0、一半、上限（上限往上取整數，最高的資料不會超出格線）
            AxisMarks(position: .trailing, values: axisTicks) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(percent ? ByteFormat.percent(v) : ByteFormat.axisRate(v))
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private var axisMax: Double {
        percent ? 1 : ByteFormat.niceAxisMax(points.map { max($0.a, $0.b) }.max() ?? 0)
    }

    private var axisTicks: [Double] {
        let top = axisMax
        return [0, top / 2, top]
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(name)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

/// 使用量最高的 App；同一個 App 的子程序已合併
private struct TopList: View {
    let title: String
    let processes: [TopProcess]
    let loaded: Bool
    let valueText: (Double) -> String

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                CardTitle(title, systemImage: "list.number")
                if !loaded {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, minHeight: 60)
                } else if processes.isEmpty {
                    Text("目前沒有明顯的使用量")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(processes) { p in
                        HStack(spacing: 8) {
                            icon(for: p)
                                .frame(width: 16, height: 16)
                            Text(p.name)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text(valueText(p.value))
                                .monospacedDigit()
                        }
                        .font(.callout)
                        .contextMenu {
                            // 「Port 管理與結束程式」啟用時，App 可以從這裡正常結束
                            if let path = p.appPath, AppSettings.shared.isInstalled(.portManager) {
                                Button("結束「\(p.name)」…") { PortManager.confirmQuit(appPath: path, name: p.name) }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func icon(for p: TopProcess) -> some View {
        if let path = p.appPath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                .resizable()
        } else {
            Image(systemName: "gearshape.fill")
                .resizable()
                .scaledToFit()
                .padding(2)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - CPU／GPU

private struct CPUPanel: View {
    let cpu: CPUMonitor
    var showsGPU = true

    var body: some View {
        VStack(spacing: 10) {
            PanelHeader(symbol: "cpu", title: "CPU",
                        value: cpu.usage.map { ByteFormat.percent($0.total) } ?? "—",
                        detail: cpu.usage.map { String(localized: "使用者 \(ByteFormat.percent($0.user))・系統 \(ByteFormat.percent($0.system))") }
                            ?? String(localized: "計算中…"))
            Card {
                MonitorChart(points: cpu.history.points, a: ("CPU", .green), b: showsGPU ? ("GPU", .orange) : nil, percent: true)
            }
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    CardTitle(String(localized: "各核心"), systemImage: "square.grid.3x3")
                    let e = cpu.layout.efficiency
                    if cpu.cores.count > e, e > 0 {
                        CoreBars(title: String(localized: "效能核心"), cores: Array(cpu.cores[e...]), color: .green)
                        CoreBars(title: String(localized: "節能核心"), cores: Array(cpu.cores[..<e]), color: .mint)
                    } else {
                        CoreBars(title: String(localized: "核心"), cores: cpu.cores, color: .green)
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    if showsGPU {
                        InfoRow("GPU 使用率", cpu.gpu.map(ByteFormat.percent) ?? "—")
                        InfoRow("GPU 記憶體", cpu.gpuMemory.map(ByteFormat.memory) ?? "—")
                    }
                    InfoRow("平均負載（1／5／15 分）", cpu.load.isEmpty ? "—" : cpu.load.map { String(format: "%.2f", $0) }.joined(separator: Separator.slash))
                }
            }
            if !cpu.fans.isEmpty || !cpu.temperatures.isEmpty {
                ThermalCard(fans: cpu.fans, temperatures: cpu.temperatures)
            }
            TopList(title: String(localized: "CPU 使用率最高的 App"), processes: cpu.topProcesses, loaded: cpu.topLoaded) {
                String(format: "%.1f%%", $0)
            }
        }
    }
}

/// 只看 GPU（不加底色時選單列的 GPU 圖示）：GPU 的歷史、詳細資料、溫度
private struct GPUPanel: View {
    let cpu: CPUMonitor

    var body: some View {
        VStack(spacing: 10) {
            PanelHeader(symbol: "cpu.fill", title: "GPU",
                        value: cpu.gpu.map(ByteFormat.percent) ?? "—",
                        detail: ChipInfo.shortName)
            Card {
                // 歷史紀錄裡第二條是 GPU：只畫 GPU 這條
                MonitorChart(points: cpu.history.points.map { MonitorPoint(id: $0.id, t: $0.t, a: $0.b, b: 0) },
                             a: ("GPU", .orange), b: nil, percent: true)
            }
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    InfoRow("晶片", ChipInfo.shortName)
                    if let cores = GPUReader.coreCount { InfoRow("GPU 核心", "\(cores)") }
                    InfoRow("使用率", cpu.gpu.map(ByteFormat.percent) ?? "—")
                    if cpu.gpuRenderer != nil { InfoRow("Renderer 使用率", cpu.gpuRenderer.map(ByteFormat.percent) ?? "—") }
                    if cpu.gpuTiler != nil { InfoRow("Tiler 使用率", cpu.gpuTiler.map(ByteFormat.percent) ?? "—") }
                    InfoRow("GPU 記憶體", cpu.gpuMemory.map(ByteFormat.memory) ?? "—")
                }
            }
            if !cpu.fans.isEmpty || !cpu.temperatures.isEmpty {
                ThermalCard(fans: cpu.fans, temperatures: cpu.temperatures)
            }
        }
    }
}

/// 風扇轉速與溫度；機型沒有風扇或沒有感測器的部分整塊不顯示
private struct ThermalCard: View {
    let fans: [FanReading]
    let temperatures: TemperatureSummary

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                CardTitle(fans.isEmpty ? String(localized: "溫度") : String(localized: "風扇與溫度"), systemImage: "thermometer.medium")
                if !temperatures.isEmpty {
                    if temperatures.coreSensorsAsleep {
                        InfoRow("CPU／GPU", String(localized: "核心休眠中，暫無讀值"))
                    }
                    temperatureRow("CPU", temperatures.cpu)
                    temperatureRow("GPU", temperatures.gpu)
                    temperatureRow("SoC 晶片", temperatures.soc)
                    temperatureRow("電池", temperatures.battery)
                    temperatureRow("儲存裝置", temperatures.storage)
                }
                ForEach(fans) { fan in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(fan.name).foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Int(fan.rpm.rounded())) RPM・\(ByteFormat.percent(fan.fraction))").monospacedDigit()
                        }
                        ProgressView(value: fan.fraction).tint(.cyan)
                    }
                }
            }
            .font(.callout)
        }
    }

    @ViewBuilder
    private func temperatureRow(_ title: LocalizedStringKey, _ stat: TemperatureSummary.Stat?) -> some View {
        if let stat {
            InfoRow(title, abs(stat.average - stat.maximum) < 0.05
                    ? String(format: "%.1f°C", stat.average)
                    : String(format: String(localized: "%.1f°C（最高 %.1f°C）"), stat.average, stat.maximum))
        }
    }
}

private struct CoreBars: View {
    let title: String
    let cores: [CPUUsage]
    let color: Color

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(cores.enumerated()), id: \.offset) { _, core in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.08))
                        RoundedRectangle(cornerRadius: 2).fill(color.gradient)
                            .frame(height: max(2, 30 * core.total))
                    }
                    .frame(width: 14, height: 30)
                    .help(ByteFormat.percent(core.total))
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - 記憶體

private struct MemoryPanel: View {
    let memory: MemoryMonitor

    var body: some View {
        VStack(spacing: 10) {
            if let m = memory.usage {
                PanelHeader(symbol: "memorychip", title: String(localized: "記憶體"),
                            value: ByteFormat.percent(m.usedFraction),
                            detail: String(localized: "已使用 \(ByteFormat.memory(m.used)) / \(ByteFormat.memory(m.total))"),
                            tint: tint(m.pressure))
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        CompositionBar(segments: segments(m), total: m.total)
                        ForEach(segments(m), id: \.name) { s in
                            InfoRow(verbatim: s.name, ByteFormat.memory(s.bytes), tint: s.color)
                        }
                    }
                }
                Card {
                    MonitorChart(points: memory.history.points, a: (String(localized: "已使用"), .blue), b: nil, percent: true)
                }
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        InfoRow("記憶體壓力", m.pressure.title)
                        InfoRow("Swap 已使用", m.swapTotal > 0 ? "\(ByteFormat.memory(m.swapUsed)) / \(ByteFormat.memory(m.swapTotal))" : String(localized: "未使用"))
                    }
                }
            } else {
                PanelHeader(symbol: "memorychip", title: String(localized: "記憶體"), value: "—", detail: String(localized: "讀取中…"))
            }
            TopList(title: String(localized: "使用記憶體最多的 App"), processes: memory.topProcesses, loaded: memory.topLoaded) {
                ByteFormat.memory(UInt64($0))
            }
        }
    }

    private struct Segment {
        let name: String
        let bytes: UInt64
        let color: Color
    }

    private func segments(_ m: MemoryUsage) -> [Segment] {
        [
            Segment(name: String(localized: "App 記憶體"), bytes: m.app, color: .blue),
            Segment(name: String(localized: "系統保留"), bytes: m.wired, color: .orange),
            Segment(name: String(localized: "已壓縮"), bytes: m.compressed, color: .purple),
            Segment(name: String(localized: "檔案快取"), bytes: m.cached, color: .gray),
            Segment(name: String(localized: "可用"), bytes: m.free, color: Color.primary.opacity(0.12)),
        ]
    }

    private func tint(_ pressure: MemoryPressure) -> Color {
        switch pressure {
        case .normal: return .primary
        case .warning: return .orange
        case .critical: return .red
        }
    }

    private struct CompositionBar: View {
        let segments: [Segment]
        let total: UInt64

        var body: some View {
            GeometryReader { geo in
                HStack(spacing: 1) {
                    ForEach(segments, id: \.name) { s in
                        Rectangle()
                            .fill(s.color)
                            .frame(width: total > 0 ? max(0, geo.size.width * CGFloat(Double(s.bytes) / Double(total)) - 1) : 0)
                    }
                }
            }
            .frame(height: 10)
            .clipShape(RoundedRectangle(cornerRadius: 3))
        }
    }
}

// MARK: - 磁碟

private struct DiskPanel: View {
    let disk: DiskMonitor
    /// 目前顯示哪一顆：nil 是本機磁碟，其他是外接磁碟的掛載點；拔掉的磁碟會退回本機
    @State private var selected: String?
    /// 三角形被點的次數，用來觸發彈跳動畫
    @State private var leftTaps = 0
    @State private var rightTaps = 0
    /// 每頁的水平位置（key 是掛載點，本機是空字串）：切換時新頁先放到進場那側，再和舊頁一起滑動
    @State private var offsets: [String: CGFloat] = [:]
    @State private var swipe = DiskSwipeMonitor()
    private let ejector = DiskEjector.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let pages: [String?] = [nil] + disk.externalVolumes.map(\.id)
        let index = pages.firstIndex(of: selected) ?? 0
        VStack(spacing: 10) {
            // 切換列和磁碟標題貼近一點（VStack 間距 10 扣掉 4）
            if pages.count > 1 { pager(pages, index: index).padding(.bottom, -4) }
            // 每顆一頁疊在一起、切換只改水平位置：高度取最高的那頁，切換時不插入或移除畫面，面板（popover）不會跟著縮放上下跳；
            // 位置由方向決定，最後一顆往右會從右邊接回第一顆（1 2 3 1 2 3），不會倒退滑回去
            let width = MonitorPanel.contentWidth
            ZStack(alignment: .top) {
                ForEach(Array(pages.enumerated()), id: \.element) { i, page in
                    section(page, isCurrent: i == index)
                        .frame(width: width)
                        .offset(x: offsets[page ?? ""] ?? (i == index ? 0 : width))
                        .allowsHitTesting(i == index)
                        .accessibilityHidden(i != index)
                }
            }
            .frame(width: width)
            .clipped()
            // 退出的過程與失敗原因放在外接磁碟頁底部的空位（本機磁碟多一列通電時間，外接磁碟頁比較矮），不增加面板高度；
            // 沒有這個空位時（見 DiskEjectStatus.fitsInPage）改由頁尾顯示
            .overlay(alignment: .bottomLeading) {
                if let id = selected, DiskEjectStatus.fitsInPage(id, disk: disk) {
                    DiskEjectStatus(id: id)
                }
            }
        }
        .background(DiskSwipeAnchor(monitor: swipe))
        // 目前顯示的外接磁碟交給頁尾，頁尾才知道要不要顯示退出按鈕
        .preference(key: DiskEjectTargetKey.self,
                    value: selected.flatMap { id in disk.externalVolumes.first { $0.id == id } })
        .onAppear { swipe.start() }
        .onDisappear { swipe.stop() }
        .onChange(of: pages, initial: true) { _, pages in
            // 目前那顆被拔掉：退回本機磁碟，位置重來（之後再接上不會又跳回去）
            if !pages.contains(selected) {
                selected = nil
                offsets = [:]
            }
            // 已經拔掉的磁碟不留退出失敗的說明，之後掛在同一路徑的磁碟才不會看到舊訊息
            ejector.forgetErrors(except: Set(pages.compactMap { $0 }))
            swipe.onSwipe = { delta in
                if delta < 0 { leftTaps += 1 } else { rightTaps += 1 }
                step(pages, by: delta)
            }
        }
        // 說明掛到別頁時（按下的分割區已被卸載，改掛在同一顆磁碟還在的分割區上）切過去，使用者才看得到原因
        .onChange(of: ejector.errors) { old, new in
            // 依頁面順序找，切到哪頁才固定；目前這頁也有新說明就留在原地
            let fresh = pages.compactMap { $0 }.filter { new[$0] != nil && old[$0] == nil }
            guard let id = fresh.first, !fresh.contains(where: { $0 == selected }),
                  let target = pages.firstIndex(of: id) else { return }
            select(pages, to: target, forward: target > index)
        }
    }

    /// 往前或往後一顆（循環）。目前的頁面在按下時才讀，連點時不會用到舊的位置
    private func step(_ pages: [String?], by delta: Int) {
        let index = pages.firstIndex(of: selected) ?? 0
        select(pages, to: (index + delta + pages.count) % pages.count, forward: delta > 0)
    }

    @ViewBuilder
    private func section(_ id: String?, isCurrent: Bool) -> some View {
        if let id, let volume = disk.externalVolumes.first(where: { $0.id == id }) {
            let usage = disk.externalStats[volume.id] ?? ExternalDiskStats()
            DiskSection(symbol: "externaldrive", name: volume.name, total: volume.total, available: volume.available,
                        fileSystem: volume.fileSystem, connection: volume.connection, health: usage.health,
                        lifetime: usage.lifetime, readRate: usage.readRate, writeRate: usage.writeRate, history: usage.history,
                        totalRead: usage.totalRead, totalWritten: usage.totalWritten, totalsTitle: String(localized: "接上以來"),
                        isCurrent: isCurrent)
        } else {
            let v = disk.volume
            DiskSection(symbol: "internaldrive", name: v?.name ?? String(localized: "磁碟"), total: v?.total, available: v?.available,
                        fileSystem: v?.fileSystem ?? "", connection: v?.connection ?? "", health: disk.volumeHealth,
                        lifetime: disk.volumeLifetime, readRate: disk.readRate, writeRate: disk.writeRate, history: disk.history,
                        totalRead: disk.totalRead, totalWritten: disk.totalWritten, totalsTitle: String(localized: "開機以來"),
                        isCurrent: isCurrent)
        }
    }

    /// forward：新頁從右邊進來、舊頁往左出去；反之相反
    private func select(_ pages: [String?], to target: Int, forward: Bool) {
        let index = pages.firstIndex(of: selected) ?? 0
        guard target != index, pages.indices.contains(target) else { return }
        let width = MonitorPanel.contentWidth
        let old = pages[index] ?? "", new = pages[target] ?? ""
        // 目前的頁面立刻換掉（連點時下一次從這裡算）；新頁先不帶動畫放到進場那側，下一輪再一起滑動
        var place = Transaction()
        place.disablesAnimations = true
        withTransaction(place) {
            // 舊頁先固定在原位：沒定過位置的頁面一變成「非目前」會套用預設的右側位置，往左滑時會橫掃過畫面
            offsets[old] = offsets[old] ?? 0
            selected = pages[target]
            offsets[new] = forward ? width : -width
        }
        DispatchQueue.main.async {
            // 減少動態效果：直接換頁，不滑動
            withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85)) {
                offsets[new] = 0
                offsets[old] = forward ? -width : width
            }
        }
    }

    /// 多顆磁碟時一次只顯示一顆：◀ ● ○ ○ ▶，三角形與圓點都能點，三角形循環切換
    private func pager(_ pages: [String?], index: Int) -> some View {
        HStack(spacing: 4) {
            Button {
                leftTaps += 1
                // 循環：第一顆再往左是最後一顆
                step(pages, by: -1)
            } label: {
                Image(systemName: "arrowtriangle.left.fill").symbolEffect(.bounce, value: reduceMotion ? 0 : leftTaps)
                    .frame(width: 20).contentShape(Rectangle())
            }
            .accessibilityLabel("上一顆磁碟")
            ForEach(Array(pages.enumerated()), id: \.element) { i, _ in
                Button { select(pages, to: i, forward: i > (pages.firstIndex(of: selected) ?? 0)) } label: {
                    Image(systemName: i == index ? "circle.fill" : "circle")
                        .font(.system(size: 7))
                        .scaleEffect(i == index ? 1.25 : 1)
                        .contentTransition(.symbolEffect(.replace))
                        // 圓點只有 7 點：可點範圍放大到 16 點寬（不加高，切換列才不會把下面的內容往下推）
                        .frame(width: 16).contentShape(Rectangle())
                }
                .accessibilityLabel(name(of: pages[i]))
                .accessibilityAddTraits(i == index ? .isSelected : [])
            }
            Button {
                rightTaps += 1
                // 循環：最後一顆再往右回到第一顆
                step(pages, by: 1)
            } label: {
                Image(systemName: "arrowtriangle.right.fill").symbolEffect(.bounce, value: reduceMotion ? 0 : rightTaps)
                    .frame(width: 20).contentShape(Rectangle())
            }
            .accessibilityLabel("下一顆磁碟")
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .font(.caption)
        .frame(maxWidth: .infinity)
    }

    private func name(of id: String?) -> String {
        guard let id else { return disk.volume?.name ?? String(localized: "本機磁碟") }
        return disk.externalVolumes.first { $0.id == id }?.name ?? id
    }
}

/// 一顆磁碟的完整資訊：標題、容量、檔案系統、健康度、讀寫速度與累計。本機與外接磁碟共用。
/// 讀得到 NVMe SMART 時，健康度改成百分比，累計讀寫改成硬碟自己記錄的出廠以來總量
private struct DiskSection: View {
    let symbol: String
    let name: String
    let total: UInt64?
    let available: UInt64?
    let fileSystem: String
    let connection: String
    let health: DiskHealth?
    let lifetime: DiskLifetime?
    let readRate: Double
    let writeRate: Double
    let history: MonitorHistory
    let totalRead: UInt64
    let totalWritten: UInt64
    let totalsTitle: String
    /// 多顆磁碟時是不是目前顯示的那頁：切過來時容量條從 0 填滿，切走時退回 0
    var isCurrent = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let used = total.flatMap { total in available.map { total > $0 ? total - $0 : 0 } }
        let fraction = total.flatMap { total in total > 0 ? used.map { Double($0) / Double(total) } : nil } ?? 0
        VStack(spacing: 10) {
            PanelHeader(symbol: symbol, title: name,
                        value: total == nil ? "—" : ByteFormat.percent(fraction),
                        detail: total.flatMap { total in available.map { String(localized: "可用 \(ByteFormat.size($0))・共 \(ByteFormat.size(total))") } }
                            ?? String(localized: "讀取中…"))
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    UsageBar(fraction: isCurrent ? fraction : 0, tint: fraction > 0.9 ? .red : fraction > 0.8 ? .orange : .blue)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.6), value: isCurrent)
                    detailRows(used: used)
                }
            }
            activityCards
        }
    }

    @ViewBuilder
    private func detailRows(used: UInt64?) -> some View {
        InfoRow("已使用", used.map(ByteFormat.size) ?? "—")
        InfoRow("可用", available.map(ByteFormat.size) ?? "—")
        InfoRow("總容量", total.map(ByteFormat.size) ?? "—")
        if !fileSystem.isEmpty { InfoRow("檔案系統", fileSystem.uppercased()) }
        if !connection.isEmpty { InfoRow("連線類型", connection) }
        if let lifetime {
            lifetimeRows(lifetime)
        } else {
            smartStatusRow
        }
    }

    @ViewBuilder
    private func lifetimeRows(_ lifetime: DiskLifetime) -> some View {
        let percent = lifetime.healthPercent
        if lifetime.isFailing {
            InfoRow("健康度", String(localized: "\(percent)%・硬碟回報異常，建議立即備份"), tint: .red)
        } else {
            InfoRow("健康度", "\(percent)%", tint: percent >= 70 ? .green : percent >= 30 ? .orange : .red)
        }
        if lifetime.mediaErrors > 0 {
            InfoRow("媒體錯誤", String(localized: "\(Int(clamping: lifetime.mediaErrors)) 次"), tint: .orange)
        }
    }

    @ViewBuilder
    private var smartStatusRow: some View {
        switch health {
        case .verified: InfoRow("健康度（SMART）", String(localized: "正常"), tint: .green)
        case .failing: InfoRow("健康度（SMART）", String(localized: "異常，建議立即備份"), tint: .red)
        case .unsupported: InfoRow("健康度（SMART）", String(localized: "此裝置不支援"))
        case .unknown: InfoRow("健康度（SMART）", String(localized: "無法讀取"))
        case nil: InfoRow("健康度（SMART）", String(localized: "讀取中…"))
        }
    }

    private var activityCards: some View {
        VStack(spacing: 10) {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    InfoRow("讀取", ByteFormat.rate(readRate), tint: .green)
                    InfoRow("寫入", ByteFormat.rate(writeRate), tint: .orange)
                    MonitorChart(points: history.points, a: (String(localized: "讀取"), .green), b: (String(localized: "寫入"), .orange), showsLegend: false)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    if let lifetime {
                        CardTitle(String(localized: "出廠以來"), systemImage: "clock.arrow.circlepath")
                        InfoRow("累計讀取", ByteFormat.size(lifetime.bytesRead))
                        InfoRow("累計寫入", ByteFormat.size(lifetime.bytesWritten))
                        InfoRow("通電時間", DiskSection.hours(lifetime.powerOnHours))
                    } else {
                        CardTitle(totalsTitle, systemImage: "clock.arrow.circlepath")
                        InfoRow("累計讀取", ByteFormat.size(totalRead))
                        InfoRow("累計寫入", ByteFormat.size(totalWritten))
                    }
                }
            }
        }
    }
}

/// 容量條：自己畫，填滿的動畫每次都一樣（系統進度條只在同一條數值改變時才有動畫）
private struct UsageBar: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        Capsule()
            .fill(Color.secondary.opacity(0.2))
            .overlay(alignment: .leading) {
                // 改寬度不縮放（縮放會壓扁圓角），再用整條的膠囊形裁切：填色比高度還窄時，左端仍跟著軌道的圓角
                GeometryReader { proxy in
                    Capsule().fill(tint).frame(width: proxy.size.width * max(0, min(1, fraction)))
                }
            }
            .clipShape(Capsule())
            .frame(height: 6)
            .accessibilityElement()
            .accessibilityLabel("已使用")
            .accessibilityValue(ByteFormat.percent(fraction))
    }
}

extension DiskSection {
    /// 通電時間："2,306 小時（約 96 天）"（整句翻譯，不拼接）
    static func hours(_ hours: UInt64) -> String {
        let total = hours.formatted()
        guard hours >= 48 else { return String(localized: "\(Int(hours)) 小時") }
        return String(localized: "\(total) 小時（約 \((hours / 24).formatted()) 天）")
    }
}

// MARK: - 網路

private struct NetworkPanel: View {
    let network: NetworkMonitor
    let showsSpeedTest: Bool

    var body: some View {
        VStack(spacing: 10) {
            PanelHeader(symbol: "network",
                        title: network.kind.map { String(localized: "\($0)（\(network.interface ?? "")）") } ?? String(localized: "網路"),
                        value: "↓ " + ByteFormat.rate(network.downloadRate),
                        detail: network.interface == nil ? String(localized: "未連線") : "IP \(network.address ?? "—")")
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    InfoRow("下載", ByteFormat.rate(network.downloadRate), tint: .green)
                    InfoRow("上傳", ByteFormat.rate(network.uploadRate), tint: .orange)
                    MonitorChart(points: network.history.points, a: (String(localized: "下載"), .green), b: (String(localized: "上傳"), .orange), showsLegend: false)
                }
            }
            ConnectionStatusCard(status: NetworkStatusMonitor.shared)
            if AppSettings.shared.isInstalled(.portManager) { PortsCard(manager: PortManager.shared) }
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    CardTitle(String(localized: "開機以來（目前的網路介面）"), systemImage: "clock.arrow.circlepath")
                    InfoRow("累計下載", ByteFormat.size(network.totalReceived))
                    InfoRow("累計上傳", ByteFormat.size(network.totalSent))
                }
            }
            if showsSpeedTest {
                SpeedTestCard(test: network.speedTest)
            }
        }
    }
}

/// 監聽中的連接埠：打開面板時讀一次，可以重新整理、結束自己帳號的程式（會先確認）
private struct PortsCard: View {
    let manager: PortManager

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    CardTitle(String(localized: "監聽中的連接埠"), systemImage: "point.3.connected.trianglepath.dotted")
                    Spacer()
                    Button { manager.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless)
                        .help("重新整理")
                        .accessibilityLabel("重新整理連接埠")
                }
                if manager.listeners.isEmpty {
                    Text(manager.loading ? "讀取中…" : "沒有你的程式在監聽 TCP 連接埠").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(manager.listeners) { listener in
                    HStack(spacing: 8) {
                        Text("\(listener.port)").monospacedDigit().frame(width: 52, alignment: .leading)
                        Text(listener.command).lineLimit(1).truncationMode(.middle)
                        if listener.localOnly { Text("只限本機").font(.caption2).foregroundStyle(.secondary) }
                        Spacer(minLength: 4)
                        Button("結束") { manager.confirmTerminate(listener) }
                            .controlSize(.small)
                            .accessibilityLabel("結束 \(listener.command)（連接埠 \(listener.port)）")
                    }
                    .font(.callout)
                }
                Text("只列出你自己帳號的程式；結束前會先確認，並請程式正常結束。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { manager.refresh() }
    }
}

/// 連線狀態：VPN、低數據模式、按流量計費。面板打開時才監看，不連到外部伺服器
private struct ConnectionStatusCard: View {
    let status: NetworkStatusMonitor

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                CardTitle(String(localized: "連線狀態"), systemImage: "lock.shield")
                // 連線時間每分鐘更新一次
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    InfoRow("VPN", vpnText, tint: status.vpnConnections.isEmpty ? nil : .green)
                }
                ForEach(status.notes, id: \.self) { note in
                    Label(note.text, systemImage: note.isWarning ? "exclamationmark.triangle.fill" : "info.circle")
                        .font(.caption)
                        .foregroundStyle(note.isWarning ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                }
            }
        }
        .onAppear { status.start() }
        .onDisappear { status.stop() }
    }

    /// 例如「已連線（Tailscale · 20 小時 45 分）」；沒登記在系統裡的通道只顯示介面名稱
    private var vpnText: String {
        guard !status.vpnConnections.isEmpty else { return String(localized: "沒有連線") }
        let now = ProcessInfo.processInfo.systemUptime
        let items = status.vpnConnections.map { vpn in
            vpn.connectedAt.map { "\(vpn.name) · \(NetworkStatus.duration(now - $0))" } ?? vpn.name
        }
        return String(localized: "已連線（\(items.joined(separator: Separator.list))）")
    }
}

private struct SpeedTestCard: View {
    let test: NetworkSpeedTest

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    CardTitle(String(localized: "網路測速"), systemImage: "speedometer")
                    Spacer()
                    if test.isRunning {
                        ProgressView().controlSize(.small)
                        Button("停止") { test.cancel() }
                            .controlSize(.small)
                    } else {
                        Button(test.result == nil ? "開始測速" : "重新測速") { test.start() }
                            .controlSize(.small)
                    }
                }
                if test.isRunning {
                    InfoRow("下載（即時）", SpeedTestResult.bitRate(test.liveDownload * 8), tint: .green)
                    InfoRow("上傳（即時）", SpeedTestResult.bitRate(test.liveUpload * 8), tint: .orange)
                    note("即時數字是整個網路介面的流量，包含其他程式；正式結果以測完為準")
                } else if let result = test.result {
                    InfoRow("下載", result.download.map(SpeedTestResult.bitRate) ?? "—", tint: .green)
                    InfoRow("上傳", result.upload.map(SpeedTestResult.bitRate) ?? "—", tint: .orange)
                    InfoRow("回應能力", result.responsiveness.map { String(format: "%.0f RPM", $0) } ?? "—")
                        .help("網路忙碌時每分鐘能完成的往返次數，越高越不容易卡頓")
                    InfoRow("閒置延遲", result.idleLatency.map { String(format: "%.0f ms", $0) } ?? "—")
                    if let missing = result.missingPart {
                        note(missing == .download
                             ? "這次沒有測到下載速度（通常是測速伺服器的連線逾時），可以再測一次"
                             : "這次沒有測到上傳速度（通常是測速伺服器的連線逾時），可以再測一次", color: .orange)
                    }
                    note("\(result.date.formatted(date: .omitted, time: .shortened)) 測試・Apple 測速伺服器")
                }
                if case .failed(let message) = test.phase {
                    note(verbatim: message, color: .red)
                } else if !test.isRunning, test.result == nil {
                    note("約需 20～30 秒，會用掉數百 MB 流量，使用行動網路時請留意")
                }
            }
        }
    }

    /// 字面值說明：SwiftUI 直接翻譯
    private func note(_ text: LocalizedStringKey, color: Color = .secondary) -> some View {
        noteText(Text(text), color: color)
    }

    /// 已經是顯示用文字的說明（例如錯誤訊息），照原樣顯示；和 InfoRow 一樣要寫 verbatim: 標籤
    private func note(verbatim text: String, color: Color = .secondary) -> some View {
        noteText(Text(verbatim: text), color: color)
    }

    private func noteText(_ text: Text, color: Color) -> some View {
        text
            .font(.caption)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 面板開著、指標在磁碟面板上時，觸控板雙指（或 Magic Mouse 單指）左右滑動切換磁碟。只看本 App 視窗的捲動事件，不攔截（上下捲動照常）
@MainActor
private final class DiskSwipeMonitor {
    weak var view: NSView?
    var onSwipe: ((Int) -> Void)?
    private var token: Any?
    private var swipe = PageSwipe()

    func start() {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handle(event)
            return event
        }
    }

    func stop() {
        if let token { NSEvent.removeMonitor(token) }
        token = nil
        // closure 抓著 DiskPanel，DiskPanel 又抓著這個物件：關面板時斷開
        onSwipe = nil
    }

    private func handle(_ event: NSEvent) {
        // 只處理手指還在觸控板（或 Magic Mouse 表面）上的階段；慣性捲動與一般滑鼠滾輪（沒有階段）不算
        guard event.momentumPhase.isEmpty, event.hasPreciseScrollingDeltas else { return }
        // 手勢結束不管指標在哪都歸零，下一次手勢才會重新算
        if !event.phase.intersection([.ended, .cancelled]).isEmpty {
            _ = swipe.handle(.ended, dx: 0, dy: 0)
            return
        }
        // visibleRect：面板內容太高被外層捲動裁掉時，指標在頁尾上不算
        guard let view, let window = view.window, event.window === window,
              view.visibleRect.contains(view.convert(event.locationInWindow, from: nil)) else { return }
        let phase: PageSwipe.Phase
        if event.phase.contains(.began) { phase = .began }
        else if event.phase.contains(.changed) { phase = .changed }
        else { return }
        if let step = swipe.handle(phase, dx: event.scrollingDeltaX, dy: event.scrollingDeltaY) {
            onSwipe?(step)
        }
    }
}

/// 把磁碟面板的 NSView 交給 DiskSwipeMonitor，用來判斷指標是不是在面板上
private struct DiskSwipeAnchor: NSViewRepresentable {
    let monitor: DiskSwipeMonitor
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        monitor.view = view
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) { monitor.view = nsView }
}

/// 外接磁碟的退出：和 Finder 一樣不強制，有程式在用時失敗並記下原因。頁尾的按鈕和磁碟頁共用這份狀態
@MainActor
@Observable
final class DiskEjector {
    static let shared = DiskEjector()
    /// 正在退出的掛載點
    private(set) var ejecting: String?
    /// 退出失敗的原因（key 是掛載點）
    private(set) var errors: [String: String] = [:]

    func forgetErrors(except mountPoints: Set<String>) {
        if errors.keys.contains(where: { !mountPoints.contains($0) }) {
            errors = errors.filter { mountPoints.contains($0.key) }
        }
    }

    /// volumes：目前所有外接磁碟，用來找同一顆磁碟的其他分割區
    func eject(_ volume: ExternalVolume, among volumes: [ExternalVolume]) {
        guard ejecting == nil, ExternalDisk.canEject(volume.mountPoint) else { return }
        ejecting = volume.id
        let url = URL(fileURLWithPath: volume.mountPoint, isDirectory: true)
        let whole = ExternalDisk.wholeDisk(volume.deviceNode)
        let siblings = volumes.filter { $0.id != volume.id && whole != nil && ExternalDisk.wholeDisk($0.deviceNode) == whole }
            .map(\.mountPoint)
        // 整顆磁碟的舊說明一起清掉：再次失敗時說明才算新出現，面板才會切過去
        for point in [volume.mountPoint] + siblings { errors[point] = nil }
        // 退出要等磁碟寫完、可能要好幾秒：放到背景，不卡住面板（statfs 遇到卡住的磁碟也可能等很久，一起放到背景）
        DispatchQueue.global(qos: .userInitiated).async {
            let points = [volume.mountPoint] + siblings
            let ids = { points.reduce(into: [String: String]()) { $0[$1] = ExternalDisk.mountedID($1) } }
            let before = ids()
            var targets: [String] = []
            var message: String?
            do {
                try NSWorkspace.shared.unmountAndEjectDevice(at: url)
            } catch {
                // 退出途中被拔掉（或掛載點已換成別的檔案系統）就不留說明，免得出現在之後插上的磁碟上
                targets = ExternalDisk.failureTargets(volume.mountPoint, siblings: siblings, before: before, after: ids())
                if !targets.isEmpty { message = ExternalDisk.ejectFailureMessage(error) }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.ejecting = nil
                    self.errors[volume.id] = nil
                    for target in targets { self.errors[target] = message }
                    // 說明只顯示在那顆磁碟的頁面，VoiceOver 使用者可能沒停在那裡，所以另外唸出來
                    if let message {
                        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
                    }
                }
            }
        }
    }
}

/// 退出中顯示「正在退出…」，失敗時顯示原因；只佔一行，完整內容在提示與 VoiceOver
private struct DiskEjectStatus: View {
    let id: String
    private let ejector = DiskEjector.shared

    /// 外接磁碟頁底部有空位：本機磁碟有通電時間這一列、這顆外接磁碟沒有，外接頁才比本機頁矮一列
    static func fitsInPage(_ id: String, disk: DiskMonitor) -> Bool {
        disk.volumeLifetime != nil && disk.externalStats[id]?.lifetime == nil
    }

    var body: some View {
        Group {
            if ejector.ejecting == id {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("正在退出…")
                }
                .foregroundStyle(.secondary)
            } else if let error = ejector.errors[id] {
                Text(error)
                    .foregroundStyle(.orange)
                    .truncationMode(.tail)
                    .help(error)
            }
        }
        .font(.caption2)
        .lineLimit(1)
    }
}

/// 磁碟面板目前顯示的外接磁碟，交給頁尾的退出按鈕
private struct DiskEjectTargetKey: PreferenceKey {
    static let defaultValue: ExternalVolume? = nil
    static func reduce(value: inout ExternalVolume?, nextValue: () -> ExternalVolume?) { value = value ?? nextValue() }
}
