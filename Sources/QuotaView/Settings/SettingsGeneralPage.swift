import AppKit
import NotchGaugeCore
import SwiftUI

extension SettingsView {
    private var languageSelection: Binding<String> {
        .init(get: { preferences.followsSystemLanguage ? "system" : preferences.customLanguage.rawValue },
              set: { value in
                  preferences.followsSystemLanguage = value == "system"
                  if let language = AppPreferences.Language(rawValue: value) { preferences.customLanguage = language }
              })
    }
    private var systemLanguageOption: String {
        guard preferences.followsSystemLanguage else { return copy.text("跟随系统", "System") }
        let language = preferences.resolvedLanguage.nativeName
        return copy.text("跟随系统 · \(language)", "System · \(language)")
    }
    private var appearanceAndLanguageSettings: some View {
        NativeSettingsCard {
            SettingsChoiceRow(title: copy.text("外观", "Appearance"), symbol: "circle.lefthalf.filled") {
                ForEach(AppPreferences.IslandGlassAppearance.allCases) { appearance in
                    glassAppearanceOption(appearance)
                }
            }
            NativeSettingsDivider()
            NativeSettingsRow(title: copy.text("语言", "Language"),
                symbol: "globe") {
                SettingsValueMenu(title: copy.text("语言", "Language"), selection: languageSelection,
                    options: [("system", systemLanguageOption)] + AppPreferences.Language.allCases.map { ($0.rawValue, $0.nativeName) })
            }
        }
    }

    private func screenOptions(for availableScreens: [NSScreen]) -> [(String, String)] {
        var options = [("", copy.text("主屏幕", "Main display"))]
        options += availableScreens.enumerated().map { index, screen in
            (IslandScreenSelection.identifier(screen), "\(index + 1) · \(screen.localizedName)")
        }
        if !options.contains(where: { $0.0 == preferences.islandFixedScreenID }) {
            options.append((preferences.islandFixedScreenID, copy.text("所选屏幕未连接", "Selected display disconnected")))
        }
        return options
    }

    func generalSettings(availableScreens: [NSScreen]) -> some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            appearanceAndLanguageSettings
            settingsSection(copy.text("灵动岛显示位置", "Island display")) {
                NativeSettingsCard { islandScreenSettings(for: availableScreens) }
                if availableScreens.count < 2 {
                    NativeSettingsNote(text: copy.text("连接多台显示器后，屏幕跟随会自动生效。", "Display following takes effect when multiple displays are connected."))
                }
            }
            settingsSection(copy.text("交互与隐私", "Behavior and privacy")) {
                NativeSettingsCard {
                    preferenceToggle(copy.text("隐私模式", "Privacy mode"),
                        subtitle: copy.text("隐藏任务内容和账户数据。", "Hide task contents and account data."),
                        symbol: "eye.slash.fill",
                        isOn: $preferences.codexIslandPrivacy)
                        .disabled(preferences.islandScene == .presentation)
                }
            }
            IslandAttentionSettings(preferences: preferences)
        }
    }

    private func islandScreenSettings(for availableScreens: [NSScreen]) -> some View {
        Group {
            NativeSettingsRow(title: copy.text("跟随活动窗口", "Follow active window"),
                symbol: "display.2") {
                Toggle("", isOn: $preferences.islandFollowsFocus).labelsHidden()
                    .toggleStyle(.switch).controlSize(.mini)
                    .accessibilityLabel(copy.text("焦点屏幕跟随", "Follow focused display"))
            }
            NativeSettingsDivider()
            NativeSettingsRow(title: copy.text("跟随鼠标所在屏幕", "Follow pointer display"),
                symbol: "cursorarrow.motionlines") {
                Toggle("", isOn: $preferences.islandFollowsPointer).labelsHidden()
                    .toggleStyle(.switch).controlSize(.mini)
                    .accessibilityLabel(copy.text("跟随鼠标所在屏幕", "Follow pointer display"))
            }
            if !preferences.islandFollowsFocus && !preferences.islandFollowsPointer {
                NativeSettingsDivider()
                NativeSettingsRow(title: copy.text("固定屏幕", "Fixed display"),
                    subtitle: copy.text("断开时暂回主屏，重新连接后恢复。", "Falls back to the main display until reconnected."),
                    symbol: "display") {
                    SettingsValueMenu(title: copy.text("固定屏幕", "Fixed display"),
                        selection: $preferences.islandFixedScreenID, options: screenOptions(for: availableScreens))
                }
            }
        }
    }

    private func glassAppearanceOption(_ appearance: AppPreferences.IslandGlassAppearance) -> some View {
        let selected = preferences.islandGlassAppearance == appearance
        return Button { preferences.islandGlassAppearance = appearance } label: {
            VStack(spacing: 5) {
                SettingsGlassAppearanceThumbnail(appearance: appearance)
                    .frame(height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(selected ? Color.accentColor : .clear, lineWidth: 2)
                    }
                Text(appearance.title(copy)).font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
            }.frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(appearance.title(copy))
        .accessibilityValue(selected ? copy.text("已选择", "Selected") : copy.text("未选择", "Not selected"))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct IslandAttentionSettings: View {
    @ObservedObject var preferences: AppPreferences
    @ObservedObject private var attention = IslandAttentionController.shared
    private var copy: AppCopy { preferences.copy }

    var body: some View {
        settingsSection(copy.text("任务提醒", "Task alerts")) {
            NativeSettingsCard {
                toggle(copy.text("自动弹出", "Automatic popups"), symbol: "macwindow.badge.plus",
                       isOn: $preferences.codexActivityAutomaticPopupEnabled)
                if preferences.codexActivityAutomaticPopupEnabled {
                    NativeSettingsDivider()
                    popupOptions
                }
                NativeSettingsDivider()
                quietPeriod
            }
        }
        settingsSection(copy.text("全局快捷键", "Global shortcuts")) {
            NativeSettingsCard {
                ForEach(IslandShortcutAction.allCases, id: \.self) { action in
                    if action != .toggle { NativeSettingsDivider() }
                    shortcutRow(action)
                }
            }
            if preferences.codexIslandPrivacy {
                NativeSettingsNote(text: copy.text("隐私模式下暂停全局快捷键。", "Global shortcuts are paused in privacy mode."))
            }
        }
    }

    private func toggle(_ title: String, symbol: String, isOn: Binding<Bool>, subtitle: String? = nil) -> some View {
        NativeSettingsRow(title: title, subtitle: subtitle, symbol: symbol) {
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.mini)
        }
    }

    @ViewBuilder private var popupOptions: some View {
        toggle(copy.text("仅待确认时弹出", "Only for pending requests"), symbol: "bell.badge",
               isOn: attention.focusOnly ? .constant(true) : $attention.requestsOnly,
               subtitle: attention.focusOnly ? copy.text("专注场景已启用此选项。", "Enabled by the Focus scene.") : nil)
            .disabled(attention.focusOnly)
        if !attention.requestsOnly && !attention.focusOnly {
            ForEach(IslandPopupEvent.allCases, id: \.self) { event in
                NativeSettingsDivider()
                let icon = event == .newTask ? "plus.circle" : (event == .completion ? "checkmark.circle" : "questionmark.circle")
                toggle(event.title(copy: copy), symbol: icon, isOn: membership(event, in: $attention.popups))
            }
            if !attention.popups.isDisjoint(with: [.newTask, .completion]) {
                NativeSettingsDivider()
                NativeSettingsRow(title: copy.text("停留时间", "Stay open for"),
                    subtitle: copy.text("适用于新任务和完成提醒。", "For new tasks and completions."), symbol: "timer") {
                    SettingsValueMenu(title: copy.text("停留时间", "Popup duration"),
                        selection: $preferences.codexActivityAutomaticPopupDuration,
                        options: AppPreferences.CodexActivityAutomaticPopupTiming.durationRange.map {
                            ($0, copy.text("\($0) 秒", "\($0) s"))
                        })
                }
            }
        }
    }

    private var quietPeriod: some View {
        NativeSettingsRow(title: copy.text("临时勿扰", "Do Not Disturb"), subtitle: quietStatus, symbol: "moon") {
            Menu {
                ForEach(IslandQuietPeriod.allCases, id: \.self) { period in
                    Button(period.title(copy: copy)) { attention.snooze(period) }
                }
                if attention.quietUntil != nil {
                    Divider()
                    Button(copy.text("取消勿扰", "End Do Not Disturb")) { attention.cancelSnooze() }
                }
            } label: {
                Text(attention.quietUntil == nil ? copy.text("选择时长", "Choose duration") : copy.text("更改", "Change"))
            }
            .controlSize(.small)
        }
    }

    private var quietStatus: String {
        guard let until = attention.quietUntil else {
            return copy.text("暂停自动弹出和用量提醒，待确认任务仍可查看。",
                             "Pause popups and usage alerts. Pending tasks remain available.")
        }
        let date = until.formatted(.dateTime.month().day().hour().minute()
            .locale(Locale(identifier: copy.language.localeIdentifier)))
        return copy.text("将在 \(date) 恢复提醒。", "Alerts resume on \(date).")
    }

    private func shortcutRow(_ action: IslandShortcutAction) -> some View {
        let title = action.title(copy: copy)
        let failed = attention.failedShortcuts.contains(action)
        return NativeSettingsRow(title: title, subtitle: failed
            ? copy.text("快捷键被占用或无法注册。", "Shortcut in use or unavailable.") : nil, symbol: "keyboard") {
            HStack(spacing: 10) {
                if failed {
                    Button(copy.text("重试", "Retry")) { attention.updateShortcuts() }.controlSize(.small)
                }
                Text(action.shortcut).monospacedDigit().foregroundStyle(.secondary)
                Toggle(title, isOn: membership(action, in: $attention.shortcuts))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                    .accessibilityHint(action.shortcut)
            }
        }
    }

    private func membership<T: Hashable>(_ value: T, in selection: Binding<Set<T>>) -> Binding<Bool> {
        .init(get: { selection.wrappedValue.contains(value) }, set: { enabled in
            if enabled { selection.wrappedValue.insert(value) }
            else { selection.wrappedValue.remove(value) }
        })
    }
}
