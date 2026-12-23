import SwiftUI

/// 設定 → 電源顯示：電力流向細項與詳細資訊欄位要不要顯示（接在選單列卡片下面）
struct DisplayItemsView: View {
    let settings: AppSettings
    /// 主面板有充電上限滑桿（充電上限不列在詳細資訊）
    var limitSlider = false
    /// 桌上型 Mac 的面板沒有詳細資訊欄位，不列出來
    var showsDetailFields = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    CardTitle(String(localized: "電力流向細項"), systemImage: "arrow.triangle.branch")
                    checkboxes(FlowItem.systemLevel)
                    Text("晶片運算展開後").font(.caption).foregroundStyle(.secondary)
                    checkboxes(FlowItem.chipLevel)
                        .disabled(!settings.isVisible(.chip))
                    Text(settings.isVisible(.chip)
                         ? "這台 Mac 讀不到的項目會自動隱藏。"
                         : "隱藏晶片運算後無法展開 CPU、GPU、ANE。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if showsDetailFields {
                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        CardTitle(String(localized: "詳細資訊欄位"), systemImage: "list.bullet.rectangle")
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                            let fields = DetailField.available(limitSlider: limitSlider)
                            ForEach(Array(stride(from: 0, to: fields.count, by: 2)), id: \.self) { index in
                                GridRow {
                                    checkbox(fields[index])
                                    if index + 1 < fields.count { checkbox(fields[index + 1]) }
                                }
                            }
                        }
                        Toggle("顯示充電器規格", isOn: Binding(
                            get: { settings.showChargerSpecifications },
                            set: { settings.showChargerSpecifications = $0 }))
                        Text("顯示在詳細資訊欄位下方；未連接充電器時自動隱藏。")
                            .font(.caption).foregroundStyle(.secondary)
                        if limitSlider {
                            Text("充電上限顯示在主面板的滑桿上，這裡不再重複。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("全部顯示") {
                    settings.hiddenFlowItems = []
                    settings.hiddenDetailFields = []
                }
                .disabled(settings.hiddenFlowItems.isEmpty && settings.hiddenDetailFields.isEmpty)
            }
        }
    }

    private func checkboxes(_ items: [FlowItem]) -> some View {
        HStack(spacing: 16) {
            ForEach(items) { item in
                Toggle(item.title, isOn: Binding(get: { settings.isVisible(item) }, set: { settings.setVisible(item, $0) }))
                    .toggleStyle(SettingsCheckboxStyle())
            }
        }
    }

    private func checkbox(_ field: DetailField) -> some View {
        Toggle(field.settingsTitle, isOn: Binding(get: { settings.isVisible(field) }, set: { settings.setVisible(field, $0) }))
            .toggleStyle(SettingsCheckboxStyle())
    }
}
