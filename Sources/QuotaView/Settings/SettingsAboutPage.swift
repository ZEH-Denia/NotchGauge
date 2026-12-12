import AppKit
import NotchGaugeCore
import SwiftUI

extension SettingsView {
    @MainActor
    private static let aboutAppIcon: NSImage = {
        #if SWIFT_PACKAGE
        let resources = Bundle.module
        #else
        let resources = Bundle.main
        #endif
        if let url = resources.url(forResource: "NotchGaugeAppIcon", withExtension: "png"),
           let image = NSImage(contentsOf: url) { return image }
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) { return image }
        return NSApplication.shared.applicationIconImage
    }()

    private static let upstreamRepositoryURL = URL(string: "https://github.com/Duoasa/QuotaView")!

    // About uses the page's solid background and the running version.
    private var aboutIdentity: some View {
        VStack(spacing: 18) {
            Image(nsImage: Self.aboutAppIcon)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: 96, height: 96)
                .accessibilityLabel(copy.text("NotchGauge 应用图标", "NotchGauge app icon"))
            Text("NotchGauge")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.primary)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 4) {
                Text(copy.text("AI 任务与用量灵动岛", "AI activity and usage in the notch"))
                Text(versionLabel)
                    .monospacedDigit()
                    .textSelection(.enabled)
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            if let buildDateLabel {
                Text(buildDateLabel)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            if let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String,
               !copyright.isEmpty {
                Text(copyright)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    var aboutSettings: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            aboutIdentity
            settingsSection(copy.text("软件更新", "Software updates")) {
                NativeSettingsCard {
                    if updateController.availability == .available {
                        updatePreferences
                        NativeSettingsDivider()
                        HStack {
                            Spacer(minLength: 0)
                            Button(copy.text("检查更新…", "Check for Updates…")) { updateController.checkForUpdates() }
                                .nativeSettingsActionStyle().disabled(!updateController.canCheckForUpdates).help(updateCheckHelpText)
                        }.settingsRowInsets()
                    } else {
                        NativeSettingsRow(title: copy.text("当前构建", "Current build"), subtitle: updateStatusText,
                            symbol: "hammer.fill") {}
                    }
                }
            }
            NativeSettingsCard {
                NativeSettingsRow(title: copy.text("更新与公告", "Updates & announcements"),
                    symbol: "list.bullet.clipboard.fill") {
                    Button(copy.text("查看", "View")) {
                        BrandAnnouncementController.shared.showPreview(copy: copy)
                    }.nativeSettingsActionStyle()
                }
            }
            NativeSettingsCard {
                NativeSettingsRow(
                    title: copy.text("基于 QuotaView 二次开发", "Based on QuotaView"),
                    subtitle: "Duoasa / QuotaView · GPL-3.0-only",
                    symbol: "chevron.left.forwardslash.chevron.right"
                ) {
                    Link(destination: Self.upstreamRepositoryURL) {
                        Label(copy.text("访问", "Visit"), systemImage: "arrow.up.right")
                    }
                    .nativeSettingsActionStyle()
                    .accessibilityLabel(copy.text("访问 QuotaView 上游仓库", "Visit the upstream QuotaView repository"))
                }
            }
        }
    }

    @ViewBuilder
    private var updatePreferences: some View {
        let frequency = updateController.schedule.frequency
        let frequencyTitle = copy.text("检查频率", "Check frequency")
        NativeSettingsRow(title: frequencyTitle, symbol: "clock.arrow.circlepath") {
            SettingsValueMenu(title: frequencyTitle, selection: $updateController.schedule.frequency,
                options: [(.manual, copy.text("仅手动", "Manual only")),
                          (.launch, copy.text("每次启动时", "At launch")),
                          (.daily, copy.text("每天", "Daily")),
                          (.weekly, copy.text("每周", "Weekly"))])
        }
        if frequency == .weekly {
            NativeSettingsDivider()
            let weekdayTitle = copy.text("检查日", "Day of the week")
            NativeSettingsRow(title: weekdayTitle, symbol: "calendar") {
                SettingsValueMenu(title: weekdayTitle, selection: $updateController.schedule.weekday,
                                  options: updateWeekdays)
            }
        }
        if frequency == .daily || frequency == .weekly {
            NativeSettingsDivider()
            let timeTitle = copy.text("检查时间", "Check time")
            NativeSettingsRow(title: timeTitle, symbol: "clock") {
                DatePicker(timeTitle, selection: $updateController.schedule.time, displayedComponents: .hourAndMinute)
                    .labelsHidden().controlSize(.small).fixedSize()
            }
        }
        if frequency != .manual {
            NativeSettingsDivider()
            preferenceToggle(copy.text("自动下载并安装更新", "Automatically download and install updates"),
                subtitle: copy.text("关闭后，发现新版本时会询问是否安装。", "When off, you’ll be asked before installing updates."),
                symbol: "arrow.down.circle",
                isOn: Binding(get: { updateController.automaticallyInstallsUpdates },
                              set: updateController.setAutomaticallyInstallsUpdates))
        }
    }

    private var updateWeekdays: [(Int, String)] {
        var calendar = Calendar.current
        calendar.locale = preferences.locale
        let names = calendar.weekdaySymbols
        return (0..<7).map { offset in
            let index = (calendar.firstWeekday - 1 + offset) % 7
            return (index + 1, names[index])
        }
    }

    private var updateCheckHelpText: String {
        if updateController.availability == .available {
            return copy.text(
                "检查是否有新版本。",
                "Check for a new version."
            )
        }
        return copy.text(
            "当前构建不支持在线更新。",
            "This build does not support online updates."
        )
    }

    private var updateStatusText: String {
        switch updateController.availability {
        case .available:
            return updateCheckHelpText
        case .debugBuild:
            return copy.text(
                "调试版不支持在线更新。",
                "Online updates are unavailable in debug builds."
            )
        case .notApplicationBundle:
            return copy.text(
                "当前运行方式不支持在线更新。",
                "The current launch environment does not support online updates."
            )
        case .unexpectedBundleIdentifier,
             .untrustedSignature:
            return copy.text(
                "请使用正式签名版本以获取更新。",
                "Use an officially signed release to receive updates."
            )
        case .invalidConfiguration:
            return copy.text(
                "更新配置无效，请重新安装正式版。",
                "Update configuration is invalid. Reinstall the official release."
            )
        }
    }

    private var buildDateLabel: String? {
        guard let executableURL = Bundle.main.executableURL,
              let date = try? executableURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        else { return nil }
        let formatter = DateFormatter()
        formatter.locale = preferences.locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        let formatted = formatter.string(from: date)
        return copy.text("构建于 \(formatted)", "Built on \(formatted)")
    }

    private var versionLabel: String {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "—"
        let isPreview = Bundle.main.object(
            forInfoDictionaryKey: "NotchGaugeReleaseChannel"
        ) as? String == "preview"
        let previewNumber = Bundle.main.object(
            forInfoDictionaryKey: "NotchGaugePreviewNumber"
        ) as? String ?? "1"
        let channelSuffix = isPreview ? " · Preview \(previewNumber)" : ""
        #if DEBUG
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        let label = version + " · Build " + build
        #else
        let label = version + channelSuffix
        #endif
        return copy.text("版本 \(label)", "Version \(label)")
    }
}
