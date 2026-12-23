import SwiftUI

/// 周邊設備分頁：連線中設備的電量，每個設備可以自己設定低電量通知門檻
struct PeripheralsView: View {
    let store: PeripheralStore
    let settings: AppSettings

    var body: some View {
        Card(expand: true) {
            VStack(alignment: .leading, spacing: 8) {
                if store.devices.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: "dot.radiowaves.left.and.right")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                        Text(store.updated == nil ? "讀取中…" : "沒有偵測到連線中的周邊設備")
                            .font(.callout)
                        Text("支援會回報電量的藍牙鍵盤、滑鼠、觸控板、耳機，以及同一個 Apple ID 的 iPhone")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if BLEBatteryReader.denied { BluetoothDeniedNote() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(store.devices) { row($0) }
                        }
                    }
                }
                if BLEBatteryReader.denied, !store.devices.isEmpty { BluetoothDeniedNote() }
                HStack {
                    Text(footerText)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Button {
                        store.refresh(includeAllBluetooth: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .disabled(store.loading)
                    .help("立即更新")
                }
            }
        }
        .onAppear { store.refreshIfStale() }
    }

    /// 「左／右／盒」小標籤加電量；沒有這顆電池時不顯示，低於通知門檻時紅色（充電盒不通知，所以不變紅）
    @ViewBuilder private func levelColumn(_ label: String, _ level: Int?, threshold: Int) -> some View {
        if let level {
            VStack(spacing: 0) {
                Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
                Text("\(level)%")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(threshold > 0 && level <= threshold ? Color.red : Color.primary)
            }
        }
    }

    private var footerText: String {
        guard let updated = store.updated else { return String(localized: "每 60 秒更新") }
        return String(localized: "每 60 秒更新・\(updated.formatted(date: .omitted, time: .standard))")
    }

    private func row(_ device: PeripheralBattery) -> some View {
        let threshold = settings.peripheralThreshold(for: device.id)
        let low = device.lowest.map { threshold > 0 && $0 <= threshold } ?? false
        return HStack(spacing: 10) {
            Image(systemName: device.symbol)
                .font(.system(size: 17))
                .frame(width: 24)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).lineLimit(1)
                if let model = device.modelName {
                    Text(model).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if device.detailText != nil {
                // 耳機：左耳、右耳、充電盒各一欄，不再另外只顯示一個數字
                HStack(spacing: 10) {
                    levelColumn(String(localized: "左"), device.left, threshold: threshold)
                    levelColumn(String(localized: "右"), device.right, threshold: threshold)
                    levelColumn(String(localized: "盒"), device.caseLevel, threshold: 0)
                }
                // 三欄維持完整寬度（「100%」不換行、標籤不被擠掉），空間不夠時由左邊的名稱截斷
                .fixedSize()
            } else {
                Text(device.lowest.map { "\($0)%" } ?? "—")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(low ? Color.red : Color.primary)
            }
            Menu {
                Picker("低電量通知", selection: Binding(get: { threshold }, set: { settings.setPeripheralThreshold($0, for: device.id) })) {
                    ForEach(AppSettings.peripheralThresholdChoices, id: \.self) { value in
                        Text(value == 0 ? "不通知" : "低於 \(value)% 時通知").tag(value)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: threshold == 0 ? "bell.slash" : "bell")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(threshold == 0 ? "低電量通知：關閉" : "低於 \(threshold)% 時通知")
        }
        .accessibilityElement(children: .combine)
    }
}

/// 藍牙權限被拒絕：羅技、Razer 等藍牙低功耗滑鼠與鍵盤的電量讀不到
struct BluetoothDeniedNote: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("沒有藍牙權限，讀不到部分藍牙滑鼠與鍵盤的電量。")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Button("打開系統設定的藍牙權限") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
                    NSWorkspace.shared.open(url)
                }
            }
            .font(.caption)
        }
    }
}

/// 設定視窗 → 周邊設備：連線中每個設備的低電量通知（和周邊設備分頁每個設備右邊的鈴鐺是同一個設定）
struct PeripheralAlertsCard: View {
    let store: PeripheralStore
    let settings: AppSettings

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                CardTitle(String(localized: "低電量通知"), systemImage: "bell")
                if store.devices.isEmpty {
                    Text(store.updated == nil ? "讀取中…" : "目前沒有連線中的周邊設備，連線後會列在這裡。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.devices) { device in
                        HStack(spacing: 8) {
                            Image(systemName: device.symbol)
                                .foregroundStyle(.secondary)
                                .frame(width: 22)
                                .modifier(V2ItemIcon())
                            Text(device.name).lineLimit(1)
                            Spacer(minLength: 8)
                            SettingsPicker(device.name, selection: Binding(get: { settings.peripheralThreshold(for: device.id) },
                                                                           set: { settings.setPeripheralThreshold($0, for: device.id) }),
                                           options: AppSettings.peripheralThresholdChoices.map { ($0, $0 == 0 ? String(localized: "不通知") : String(localized: "低於 \($0)% 時通知")) },
                                           hidesTitle: true)
                            .labelsHidden()
                            .frame(width: 170)
                        }
                    }
                }
                Toggle("顯示 iPhone", isOn: Binding(get: { settings.showPhones },
                                                    set: { settings.showPhones = $0; store.mergeBluetoothLE() }))
                Text("支援會回報電量的藍牙鍵盤、滑鼠、觸控板與耳機；和這台 Mac 登入同一個 Apple ID、藍牙開著的 iPhone 通常也會列出（顯示機型）。面板的「周邊設備」分頁看得到電量。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if BLEBatteryReader.denied { BluetoothDeniedNote() }
            }
        }
        .onAppear { store.refreshIfStale() }
    }
}
