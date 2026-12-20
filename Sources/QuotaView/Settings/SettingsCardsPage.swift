import AppKit
import NotchGaugeCore
import SwiftUI

extension SettingsView {
    @ViewBuilder var cardSettings: some View {
        islandStageVisual
            .environment(\.colorScheme, .dark)
            .frame(height: 210)
            .accessibilityLabel(copy.text("任务卡片预览", "Task card preview"))
        NativeSettingsCard {
            NativeSettingsRow(title: copy.text("信息密度", "Information density"),
                              symbol: "rectangle.compress.vertical") {
                Picker(copy.text("卡片预设", "Card preset"), selection: Binding<IslandCardPreset?>(
                    get: { preferences.selectedCardPreset }, set: { if let choice = $0 { preferences.applyCardPreset(choice) } }
                )) {
                    ForEach(IslandCardPreset.allCases) { choice in
                        Text(choice.title(copy)).tag(Optional(choice))
                    }
                    if preferences.selectedCardPreset == nil {
                        Text(copy.text("自定义", "Custom")).tag(nil as IslandCardPreset?)
                    }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
        DisclosureGroup(isExpanded: $cardFieldsExpanded) {
            NativeSettingsCard {
                preferenceToggle(copy.text("速率", "Output rate"), symbol: "speedometer", isOn: $preferences.cardShowsOutputRate)
                NativeSettingsDivider()
                preferenceToggle(copy.text("任务 Token", "Task tokens"), symbol: "number", isOn: $preferences.cardShowsTokens)
                NativeSettingsDivider()
                preferenceToggle(copy.text("任务耗时", "Task duration"), symbol: "timer", isOn: $preferences.cardShowsDuration)
                NativeSettingsDivider()
                preferenceToggle(copy.text("模型显示", "Model display"), symbol: "cpu", isOn: $preferences.cardShowsModel)
            }
        } label: {
            Text(copy.text("自定义字段", "Customize fields")).font(.headline)
        }
    }
}
