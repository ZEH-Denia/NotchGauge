import AppKit
import NotchGaugeCore
import SwiftUI

extension SettingsView {
    var usageSettings: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            settingsSection(copy.text("灵动岛额度", "Island quota")) {
                UsageSourceSettings(copy: copy, preferences: .shared)
            }
            settingsSection(copy.text("可选模块", "Optional modules")) {
                NativeSettingsCard {
                    preferenceToggle(copy.text("近 30 天成本估算", "30-day cost estimate"),
                        symbol: "dollarsign.circle.fill",
                        isOn: $preferences.showEstimatedCost)
                    NativeSettingsDivider()
                    preferenceToggle(copy.text("Token 活动", "Token activity"),
                        subtitle: copy.text("每日 · 每周 · 累计", "Daily · Weekly · Total"),
                        symbol: "square.grid.3x3.fill",
                        isOn: $preferences.showTokenActivity)
                }
            }
            settingsSection(copy.text("操作保护", "Action protection")) {
                NativeSettingsCard {
                    preferenceToggle(copy.text("禁用重置卡使用", "Disable reset credit use"),
                        subtitle: copy.text("停用 Codex 重置按钮，避免误操作。", "Disable the Codex reset button to prevent accidental use."),
                        symbol: "lock.fill", isOn: $preferences.resetCreditUsageDisabled)
                }
            }
        }
    }
}

private struct UsageSourceSettings: View {
    let copy: AppCopy
    @ObservedObject var preferences: IslandUsagePreferences

    var body: some View {
        NativeSettingsCard {
            let source = copy.text("额度来源", "Quota source")
            NativeSettingsRow(title: source, subtitle: sourceHint, symbol: "rectangle.stack.fill") {
                SettingsValueMenu(title: source, selection: $preferences.source,
                    options: IslandUsagePreferences.Source.allCases.map { ($0, $0.title(copy)) })
            }
            if preferences.source == .fixed {
                NativeSettingsDivider()
                let provider = copy.text("固定来源", "Fixed source")
                NativeSettingsRow(title: provider,
                    subtitle: copy.text("未接入时暂时显示 Codex。", "Falls back to Codex if unavailable."),
                    symbol: "pin.fill") {
                    SettingsValueMenu(title: provider, selection: $preferences.fixedProvider,
                        options: IslandUsagePreferences.providers.map { ($0, $0 == .dsh ? $0.displayName : $0.quotaName) })
                }
            }
            NativeSettingsDivider()
            toggle(copy.text("额度预测", "Quota forecast"),
                copy.text("今日用量按同账号、同窗口的首末读数计算。Codex 会从本机记录找回今天的首条读数。", "Daily usage compares readings for the same account and window. Codex can recover today’s first reading from local history."),
                symbol: "chart.line.uptrend.xyaxis", binding: $preferences.forecastEnabled)
            NativeSettingsDivider()
            toggle(copy.text("低额与恢复提醒", "Low quota and recovery alerts"),
                copy.text("到达阈值或恢复时在岛下提示一次，勿扰时静默。", "Show one island alert when crossing the threshold. Muted during Do Not Disturb."),
                symbol: "bell.fill", binding: $preferences.alertsEnabled)
            if preferences.alertsEnabled {
                NativeSettingsDivider()
                let threshold = copy.text("剩余额度阈值", "Remaining quota threshold")
                NativeSettingsRow(title: threshold, symbol: "gauge.with.dots.needle.0percent") {
                    SettingsValueMenu(title: threshold, selection: $preferences.threshold,
                        options: IslandUsagePreferences.thresholds.map { ($0, "\($0)%") })
                }
            }
        }
    }

    private var sourceHint: String {
        switch preferences.source {
        case .fixed: return copy.text("在用量页切换 Agent 会同步更新固定来源。", "Switching agents on the usage page updates your fixed source.")
        case .active: return copy.text("优先显示当前所选的活跃任务。", "Prefers the selected active task.")
        case .lowest: return copy.text("比较各来源仍有效的额度窗口。", "Compares current quota windows across agents.")
        case .rotate: return copy.text("每 10 秒切换一次，查看用量时暂停。", "Switches every 10 seconds. Pauses while viewing usage.")
        }
    }

    private func toggle(_ title: String, _ subtitle: String, symbol: String, binding: Binding<Bool>) -> some View {
        NativeSettingsRow(title: title, subtitle: subtitle, symbol: symbol) {
            Toggle(title, isOn: binding).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
    }
}
