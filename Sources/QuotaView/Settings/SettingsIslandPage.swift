import AppKit
import ApplicationServices
import NotchGaugeCore
import SwiftUI

extension SettingsView {
    // This illustration responds only to preferences, never live tasks or timers.
    var islandStageVisual: some View {
        let geometry = activityRuntime.liveIsland.board.state.geometry
        return SettingsIslandPreview(preferences: preferences,
            expandedWidth: geometry.expandedWidth(preferred: preferences.codexIslandExpandedWidth),
            maximumExpandedWidth: geometry.maximumExpandedWidth)
    }

    private var islandWidthRange: ClosedRange<Double> {
        let geometry = activityRuntime.liveIsland.board.state.geometry
        let upper = min(AppPreferences.IslandExpandedWidth.range.upperBound, Double(geometry.maximumExpandedWidth))
        return min(upper, Double(geometry.minimumExpandedWidth))...upper
    }
    private var islandWidthSelection: Binding<Double> {
        Binding(get: { min(islandWidthRange.upperBound, max(islandWidthRange.lowerBound, preferences.codexIslandExpandedWidth)) },
                set: { preferences.codexIslandExpandedWidth = AppPreferences.IslandExpandedWidth.normalized($0) })
    }
    var islandSettings: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            settingsSection(copy.text("布局与显示", "Layout and display")) {
                NativeSettingsCard {
                    islandWidthSettings
                    NativeSettingsDivider()
                    expansionSpeedSettings
                    NativeSettingsDivider()
                    preferenceToggle(copy.text("悬停展开", "Open on hover"),
                        subtitle: preferences.islandOpenOnHover ? nil : copy.text("关闭后，点击灵动岛即可展开。", "When off, click the island to open it."),
                        symbol: "cursorarrow",
                        isOn: $preferences.islandOpenOnHover)
                }
            }
            islandMaterialSettings
            expandedSectionOrderSettings
            DisclosureGroup(isExpanded: $advancedIslandSettings) {
                NativeSettingsCard {
                    preferenceToggle(copy.text("收起态同步显示文字", "Show compact text together"),
                        subtitle: copy.text("任务进行中显示，完成后按设定时间隐藏。", "Show during tasks and hide after the selected time."),
                        symbol: "text.aligncenter",
                        isOn: $preferences.islandShowsCompactText)
                    NativeSettingsDivider()
                    completionDurationSettings
                    NativeSettingsDivider()
                    preferenceToggle(copy.text("悬浮用量胶囊", "Floating usage capsule"),
                        symbol: "chart.pie.fill",
                        isOn: $preferences.islandFloatingUsageEnabled)
                    NativeSettingsDivider()
                    preferenceToggle(copy.text("仅音乐 App", "Music apps only"),
                        subtitle: copy.text("关闭后允许所有系统媒体来源。", "Turn off to allow all system media sources."),
                        symbol: "music.note",
                        isOn: $preferences.islandMusicAppsOnly)
                    NativeSettingsDivider()
                    preferenceToggle(copy.text("系统调节提示", "System adjustment feedback"),
                        subtitle: copy.text("在灵动岛内显示音量、屏幕亮度和键盘背光的调节进度。", "Show volume, display brightness, and keyboard backlight changes in the island."),
                        symbol: "slider.horizontal.3",
                        isOn: $preferences.islandSystemLevelFeedbackEnabled)
                    if preferences.islandSystemLevelFeedbackEnabled {
                        NativeSettingsDivider()
                        preferenceToggle(copy.text("替换系统调节提示", "Replace system adjustment feedback"),
                            subtitle: copy.text("灵动岛可见时，音量、静音、屏幕亮度和键盘背光键使用岛内提示。", "Use island feedback for volume, mute, display brightness, and keyboard backlight keys when the island is visible."),
                            symbol: "keyboard",
                            isOn: $preferences.islandReplacesSystemAdjustmentHUD)
                        if preferences.islandReplacesSystemAdjustmentHUD && !AXIsProcessTrusted() {
                            NativeSettingsDivider()
                            NativeSettingsRow(title: copy.text("辅助功能", "Accessibility"),
                                subtitle: copy.text("授权后可替换系统调节提示。", "Allow access to replace system adjustment feedback."),
                                symbol: "accessibility") {
                                Button(copy.text("请求授权", "Request permission")) {
                                    Task { await openAccessibilitySettings(requestAccess: true) }
                                }
                            }
                        }
                    }
                }
            } label: {
                Text(copy.text("高级设置", "Advanced Settings"))
                    .font(SettingsLayoutMetrics.titleFont)
            }
            .padding(.horizontal, SettingsLayoutMetrics.cardInset)
            .settingsAnchor(copy.text("高级设置", "Advanced Settings"))
        }
    }

    private var expandedSectionOrderSettings: some View {
        settingsSection(copy.text("展开区块顺序", "Expanded section order")) {
            SettingsReorderCard(savedOrder: { preferences.islandExpandedSectionOrder }, move: preferences.moveIslandSection,
                hint: copy.text("拖动以调整展开区块顺序", "Drag to reorder expanded sections"),
                title: { expandedSectionRow($0).title }) { section in
                let row = expandedSectionRow(section)
                HStack(spacing: SettingsLayoutMetrics.iconGap) {
                    SettingsDetailIcon(symbol: row.symbol)
                    Text(row.title).font(SettingsLayoutMetrics.titleFont)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func expandedSectionRow(_ section: IslandExpandedSection) -> (title: String, symbol: String) {
        switch section {
        case .media: (copy.text("媒体", "Media"), "music.note")
        case .tasks: (copy.text("AI 任务", "AI tasks"), "list.bullet")
        case .menuBar: (copy.text("菜单栏快捷键", "Menu bar shortcuts"), "macwindow")
        }
    }

    private var completionDurationSettings: some View {
        let title = copy.text("完成后保留时间", "Keep completed tasks for")
        let range = AppPreferences.CodexActivityTiming.hiddenDelayAfterCompactRange
        return NativeSettingsRow(title: title, symbol: "timer") {
            SettingsValueMenu(title: title, selection: $preferences.codexActivityHiddenDelayAfterCompact,
                options: stride(from: range.lowerBound, through: range.upperBound, by: AppPreferences.CodexActivityTiming.step)
                    .map { ($0, copy.text("\($0) 秒", "\($0) s")) })
        }
    }

    private var expansionSpeedSettings: some View {
        let title = copy.text("展开速度", "Expansion speed")
        return NativeSettingsRow(title: title,
            subtitle: copy.text("灵动岛与用量页共用此速度。", "Applies to the island and the usage page."),
            symbol: "speedometer") {
            SettingsValueMenu(title: title, selection: $preferences.islandExpansionSpeed,
                options: AppPreferences.IslandExpansionSpeed.allCases.map { ($0, $0.title(copy)) })
        }
    }

    private var islandWidthSettings: some View {
        NativeSettingsRow(title: copy.text("灵动岛宽度", "Island width"),
            subtitle: copy.text("收起与展开宽度联动。", "Compact and expanded widths scale together."),
            symbol: "arrow.left.and.right") {
            HStack(spacing: 12) {
                Slider(value: islandWidthSelection, in: islandWidthRange, step: 8)
                    .controlSize(.small).frame(minWidth: 80, idealWidth: 110, maxWidth: 150)
                    .disabled(islandWidthRange.lowerBound == islandWidthRange.upperBound)
                    .accessibilityLabel(copy.text("灵动岛宽度", "Island width"))
                    .accessibilityValue("\(Int(islandWidthSelection.wrappedValue)) pt")
                Text("\(Int(islandWidthSelection.wrappedValue)) pt")
                    .font(.callout.monospacedDigit()).frame(width: 52, alignment: .trailing)
            }
        }
    }

    private var islandMaterialSettings: some View {
        settingsSection(copy.text("外观", "Appearance")) {
            NativeSettingsCard {
                islandMaterialOption(.liquidGlass,
                    title: copy.text("液态玻璃", "Liquid Glass"),
                    subtitle: copy.text("通透材质、自然高光与深色玻璃卡片。", "Translucent surfaces, natural highlights and dark glass cards."),
                    symbol: "drop.fill")
                NativeSettingsDivider()
                islandMaterialOption(.classic,
                    title: copy.text("经典纯色", "Classic solid"),
                    subtitle: copy.text("使用纯色背景与卡片。", "Use solid backgrounds and cards."),
                    symbol: "rectangle.fill")
                NativeSettingsDivider()
                islandMaterialOption(.minimal,
                    title: copy.text("极简", "Minimal"),
                    subtitle: copy.text("黑色背景，隐藏持续特效，保留状态提示。", "Black surfaces with steady status indicators and no continuous effects."),
                    symbol: "minus.rectangle")
                if preferences.islandMaterial == .liquidGlass {
                    NativeSettingsDivider()
                    NativeSettingsRow(title: copy.text("玻璃程度", "Glass amount"), subtitle: copy.text("向右调高通透度，向左加深底色。", "Move right for clearer glass or left for a darker tint."), symbol: "slider.horizontal.3") {
                        HStack(spacing: 8) {
                            Text(copy.text("偏暗", "Darker"))
                            Slider(value: $preferences.islandGlassDegree, in: 0.2...0.8)
                                .accessibilityLabel(copy.text("玻璃程度", "Glass amount"))
                                .accessibilityValue(Text(((preferences.islandGlassDegree - 0.2) / 0.6).formatted(.percent.precision(.fractionLength(0)))))
                            Text(copy.text("通透", "Clear"))
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(width: SettingsLayoutMetrics.choiceWidth)
                    }
                }
                if preferences.islandMaterial != .minimal {
                    NativeSettingsDivider()
                    DisclosureGroup(isExpanded: $effectChoicesExpanded) {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(AppPreferences.CodexActivityProgressEffect.allCases) { effect in
                                let selected = preferences.codexActivityProgressEffect == effect
                                Button { preferences.codexActivityProgressEffect = effect } label: {
                                    Text(copy.named(effect.displayName.simplifiedChinese, effect.displayName.english))
                                }
                                .buttonStyle(SettingsEffectOptionStyle(effect: effect, selected: selected))
                                .accessibilityLabel(copy.named(effect.displayName.simplifiedChinese, effect.displayName.english))
                                .accessibilityValue(selected ? copy.text("已选择", "Selected") : copy.text("未选择", "Not selected"))
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }
                        .frame(width: SettingsLayoutMetrics.choiceWidth)
                    } label: {
                        let name = preferences.codexActivityProgressEffect.displayName
                        HStack {
                            Text(copy.text("任务特效", "Task effects"))
                            Spacer()
                            Text(copy.named(name.simplifiedChinese, name.english)).foregroundStyle(.secondary)
                        }
                    }
                    .padding(12)
                    .settingsAnchor(copy.text("任务特效", "Task effects"))
                    .help(copy.text("展开预览并选择任务特效。", "Expand to preview and select a task effect."))
                }
            }
            if #unavailable(macOS 26.0) {
                NativeSettingsNote(text: copy.text("原生液态玻璃需要 macOS 26 或更新版本；当前系统使用半透明材质。", "Native Liquid Glass requires macOS 26 or later; this system uses translucent material."))
            }
        }
    }

    private func islandMaterialOption(_ mode: AppPreferences.IslandMaterial, title: String,
                                      subtitle: String, symbol: String) -> some View {
        let selected = preferences.islandMaterial == mode
        return Button { preferences.islandMaterial = mode } label: {
            NativeSettingsRow(title: title, subtitle: subtitle, symbol: symbol) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityHint(subtitle)
        .accessibilityValue(selected ? copy.text("已选择", "Selected") : copy.text("未选择", "Not selected"))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}
