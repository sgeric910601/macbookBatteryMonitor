import AppKit
import Observation
import SwiftUI

/// 只裝 Command Line Tools 時 @State 不一定可用：目前的頁面放在控制器持有的物件裡
@MainActor
@Observable
final class SettingsV2State {
    var page: SettingsV2Page = .general
    /// 展開中的「進階」區塊
    var expanded: Set<String> = []
    /// 「權限與登入項目」頁的登入項目區塊
    static let startupItemsID = "system.startupItems"
    /// 打開後要捲到的卡片（例如 updateCardID）；捲完清掉
    var scrollTarget: String?
    static let updateCardID = "general.update"
}

struct SettingsV2WindowView: View {
    let store: BatteryStore
    let settings: AppSettings
    let ui: PanelState
    let state: SettingsV2State
    let startupItems: StartupItemsManager

    private var hasBattery: Bool { store.snapshot != nil }
    private var groups: [(title: String, pages: [SettingsV2Page])] {
        SettingsV2Page.sidebar(hasBattery: hasBattery, enabledGroups: settings.enabledFeatureGroups)
    }
    /// 沒有電池時的電池頁不在側邊欄：改顯示一般
    private var current: SettingsV2Page {
        groups.flatMap(\.pages).contains(state.page) ? state.page : .general
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    // 通知可能被關掉，所以每一頁都顯示：使用者才知道按鍵與滑鼠功能為什麼沒有作用
                    if ui.inputPaused, ExtensionFeature.blockingTap.contains(where: settings.isInstalled) {
                        Card {
                            Label("無法確認「輔助使用」權限，按鍵與滑鼠相關功能已暫停。請到系統設定 → 隱私權與安全性 →「輔助使用」（macOS 27 起叫「裝置控制和資料取用」）確認已允許\(AppEdition.appName)；權限恢復後會自動恢復，或重新開啟 App。",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    content
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 22)
                .frame(maxWidth: 600, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // 從「有新版本」打開時捲到更新卡片：記住的視窗高度可能放不下前兩張卡片
            .onChange(of: state.scrollTarget, initial: true) { _, target in
                guard let target else { return }
                DispatchQueue.main.async {
                    withAnimation { proxy.scrollTo(target, anchor: .top) }
                    state.scrollTarget = nil
                }
            }
            }
            .id(current)
            .environment(\.settingsV2Tint, current.tint)
            .toggleStyle(V2ToggleStyle(tint: current.tint))
            .buttonStyle(V2ButtonStyle(tint: current.tint))
            .tint(current.tint)
        }
        .frame(minWidth: 700, idealWidth: 800, minHeight: 480, idealHeight: 640)
        // 每次換頁都重讀：通知是否被關、登入項目狀態可能在系統設定裡改過
        .onAppear(perform: refreshSystemState)
        .onChange(of: current) { refreshSystemState() }
    }

    private func refreshSystemState() {
        Notifier.shared.checkBlocked { ui.notificationsBlocked = $0 }
        ui.loginStatus = LoginItem.status
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(groups, id: \.title) { group in
                        Text(group.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.top, group.title == groups.first?.title ? 4 : 14)
                            .padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.pages) { page in
                            SettingsV2SidebarRow(page: page, selected: page == current) { state.page = page }
                        }
                    }
                }
                .padding(10)
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(AppEdition.appName).font(.caption.weight(.semibold))
                    Text("版本 \(store.updater.currentVersion)").font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                Button { NSApp.terminate(nil) } label: {
                    Image(systemName: "power").font(.system(size: 11, weight: .bold))
                }
                .buttonStyle(V2ButtonStyle(tint: .red))
                .help("結束\(AppEdition.appName)")
                .accessibilityLabel("結束\(AppEdition.appName)")
            }
            .padding(12)
        }
        .frame(width: 214)
        .background(Color.primary.opacity(0.025))
    }

    private var header: some View {
        HStack(spacing: 12) {
            IconTile(symbol: current.systemImage, tint: current.tint, size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text(current.title).font(.title2.weight(.semibold))
                // 「系統」大項沒打開時這頁沒有登入項目區塊，副標題不提它
                Text(current == .system && !settings.isGroupEnabled(.system) ? String(localized: "用到的系統權限") : current.subtitle(hasBattery: hasBattery))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.bottom, 4)
    }

    @ViewBuilder private var content: some View {
        switch current {
        case .menuBar:
            SettingsV2MenuBarPage(settings: settings, hasBattery: hasBattery, state: state)
            // 桌上型的面板沒有詳細資訊欄位，只有電力流向
            DisplayItemsView(settings: settings, limitSlider: store.chargeLimit.supported, showsDetailFields: hasBattery)
        case .general:
            SettingsV2GeneralPage(settings: settings, ui: ui, updater: store.updater, hasBattery: hasBattery, state: state)
        case .monitor:
            SettingsV2MonitorPage(settings: settings, adminCPU: store.adminCPU, hasBattery: hasBattery, state: state)
        case .power:
            SettingsV2PowerPage(settings: settings, hasBattery: hasBattery)
        case .charging:
            SettingsView(chargeLimit: store.chargeLimit, hasBattery: hasBattery, planActive: store.chargingPlan.isActive)
            ChargingPlanView(store: store, settings: settings, ui: ui, embedded: true)
        case .companion:
            SettingsV2CompanionPage(settings: settings)
        case .peripherals:
            PeripheralAlertsCard(store: store.peripherals, settings: settings)
            ConnectedDevicesCard()
        case .keyboard:
            SettingsV2KeyboardPage(settings: settings, ui: ui, state: state)
        case .mouse:
            SettingsV2MousePage(settings: settings, ui: ui, state: state)
        case .windows:
            SettingsV2WindowsPage(settings: settings, ui: ui, state: state)
        case .quickMenu:
            SettingsV2QuickMenuPage(settings: settings)
        case .network:
            V2FeatureCard(feature: .portManager, subtitle: String(localized: "網路面板列出監聽中的連接埠，可以結束對應的程式"), settings: settings) {
                V2Note(String(localized: "CPU、記憶體清單也可以右鍵結束 App。"))
            }
            V2FeatureCard(feature: .speedTest, subtitle: String(localized: "網路面板多一個測速卡片，按下才測"), settings: settings) {
                V2Note(String(localized: "測一次約 20～30 秒、會用掉數百 MB 流量，連到 Apple 的測速伺服器。要在「系統監控」開著網路模組才會顯示。"))
            }
            SettingsV2XDRPage(settings: settings, ui: ui, state: state)
        case .features:
            FeatureManagerView(settings: settings)
        case .system:
            PermissionsView(settings: settings)
            if settings.isGroupEnabled(ExtensionFeature.startupItems.group) {
                Text("登入時自動執行的項目").font(.headline).padding(.top, 8)
                if settings.isInstalled(.startupItems) {
                    // 預設收合：展開時才讀取（會用 System Events 掃描），只想看權限時不觸發「自動化」
                    V2Disclosure(title: String(localized: "顯示清單"), id: SettingsV2State.startupItemsID, state: state) {
                        StartupItemsView(manager: startupItems)
                    }
                } else {
                    // 還沒啟用時不會讀取任何東西，啟用按鈕直接放在頁面上
                    StartupItemsGate(settings: settings, manager: startupItems)
                }
            }
        }
    }
}

/// 側邊欄的一列：選到時是柔和的色塊
private struct SettingsV2SidebarRow: View {
    let page: SettingsV2Page
    let selected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 9) {
                IconTile(symbol: page.systemImage, tint: page.tint, size: 26)
                Text(page.title)
                    .fontWeight(selected ? .semibold : .regular)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? page.tint.opacity(0.2) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
