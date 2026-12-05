import AppKit
import SwiftUI

@MainActor
struct SettingsMenuBarPage: View {
    @ObservedObject var controller: IslandMenuBarController
    let copy: AppCopy

    @State private var layout = IslandMenuBarController.Layout()
    @State private var display = CGRect.zero
    @State private var authorized: Bool?

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            if #available(macOS 27.0, *) {
                header
                if authorized == true {
                    visibleSection
                    if !controller.hidden.isEmpty { hiddenSection }
                    if layout.canExpandOverflow || !layout.overflow.isEmpty {
                        appList(copy.text("溢出图标", "Overflow Icons"), rows: layout.overflow, sortable: false)
                    }
                } else if authorized == false {
                    NativeSettingsCard {
                        NativeSettingsRow(title: copy.text("允许 NotchGauge 管理菜单栏", "Allow NotchGauge to Manage the Menu Bar"),
                            subtitle: copy.text("需要辅助功能权限。", "Accessibility permission is required."),
                            symbol: "accessibility") {
                            Button(copy.text("前往授权", "Grant Access")) { perform(.grant) }
                        }
                    }
                }
            } else {
                NativeSettingsCard {
                    NativeSettingsRow(title: copy.text("菜单栏管理需要 macOS 27 或更高版本。", "Menu bar management requires macOS 27 or later."),
                                      symbol: "menubar.rectangle") { EmptyView() }
                }
            }
        }
        .disabled(controller.working)
        .task(id: controller.working) {
            guard !controller.working else { return }
            if authorized != nil { try? await Task.sleep(for: .milliseconds(550)) }
            if !Task.isCancelled { refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { notification in
            if (notification.object as? NSWindow) === NSApp.keyWindow { refresh() }
        }
    }

    private var header: some View {
        NativeSettingsCard {
            NativeSettingsRow(title: copy.text("顶部菜单栏", "System Menu Bar"),
                subtitle: copy.text("隐藏按应用生效，同一应用的图标会一起隐藏。", "Hiding applies to all menu bar icons from an app."),
                symbol: "menubar.rectangle") {
                HStack(spacing: 6) {
                    if controller.working { ProgressView().controlSize(.small) }
                    if authorized == true {
                        Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
                            .help(copy.text("刷新图标列表", "Refresh Icon List"))
                            .accessibilityLabel(copy.text("刷新图标列表", "Refresh Icon List"))
                    }
                    Button(copy.text("系统设置…", "System Settings…")) { perform(.systemSettings) }
                }
            }
        }
    }

    private var visibleSection: some View {
        Group {
            if layout.visible.isEmpty {
                NativeSettingsNote(text: copy.text("当前屏幕没有可管理的可见图标。", "There are no manageable visible icons on this display."))
            } else {
                appList(copy.text("可见图标", "Visible Icons"), rows: layout.visible, sortable: true)
            }
        }
    }

    private func appList(_ title: String, rows: [IslandMenuBarController.AppRow], sortable: Bool) -> some View {
        let canExpand = !sortable && layout.canExpandOverflow
        return settingsSection(title) {
            NativeSettingsCard {
                if canExpand {
                    NativeSettingsRow(title: copy.text("系统溢出区", "System Overflow"), symbol: "ellipsis.circle") {
                        Button(copy.text("展开", "Expand")) { perform(.showOverflow) }
                    }
                }
                ForEach(rows) { row in
                    if canExpand || row.id != rows.first?.id { NativeSettingsDivider() }
                    appRow(row.owner) {
                        HStack(spacing: 6) {
                            if sortable {
                                moveButton(row.moveLeft, title: copy.text("向左移动 \(row.owner.name)", "Move \(row.owner.name) Left"), symbol: "arrow.left")
                                moveButton(row.moveRight, title: copy.text("向右移动 \(row.owner.name)", "Move \(row.owner.name) Right"), symbol: "arrow.right")
                            }
                            Button(copy.text("隐藏", "Hide")) { perform(.hide(row.owner)) }
                                .accessibilityLabel(copy.text("隐藏 \(row.owner.name)", "Hide \(row.owner.name)"))
                        }
                    }
                }
            }
        }
    }

    private var hiddenSection: some View {
        let owners = controller.hidden.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return settingsSection(copy.text("已隐藏", "Hidden Icons")) {
            NativeSettingsCard {
                ForEach(owners, id: \.bundleID) { owner in
                    if owner.bundleID != owners.first?.bundleID { NativeSettingsDivider() }
                    appRow(owner) {
                        HStack(spacing: 6) {
                            if controller.temporarilyShown.contains(owner.bundleID) {
                                Button(copy.text("收回图标", "Rehide")) { perform(.hide(owner)) }
                            } else if owner.itemCount == 1 {
                                Button(copy.text("打开菜单", "Open Menu")) { perform(.open(owner, 0)) }
                            } else {
                                Menu(copy.text("打开菜单", "Open Menu")) {
                                    ForEach(0..<owner.itemCount, id: \.self) { index in
                                        Button(copy.text("图标 \(index + 1)", "Icon \(index + 1)")) { perform(.open(owner, index)) }
                                    }
                                }
                            }
                            Button(copy.text("恢复常驻", "Restore to Menu Bar")) { perform(.show(owner)) }
                                .accessibilityLabel(copy.text("恢复 \(owner.name) 常驻", "Restore \(owner.name) to Menu Bar"))
                        }
                    }
                }
            }
        }
    }

    private func appRow<Control: View>(_ owner: SystemMenuBar.Owner, @ViewBuilder control: @escaping () -> Control) -> some View {
        SettingsListRow(title: owner.name, subtitle: nil) {
            Group {
                if let icon = owner.appIcon {
                    Image(nsImage: icon).resizable().scaledToFit()
                } else {
                    Image(systemName: "app").foregroundStyle(.secondary)
                }
            }
            .frame(width: SettingsLayoutMetrics.detailIconSize, height: SettingsLayoutMetrics.detailIconSize)
            .accessibilityHidden(true)
        } control: {
            control()
        }
    }

    private func moveButton(_ action: IslandMenuBarController.Action?, title: String, symbol: String) -> some View {
        Button { if let action { perform(action) } } label: { Image(systemName: symbol) }
            .disabled(action == nil)
            .accessibilityLabel(title)
            .help(title)
    }

    private func perform(_ action: IslandMenuBarController.Action) {
        controller.perform(action, on: display)
    }

    private func refresh() {
        guard #available(macOS 27.0, *), !controller.working else { return }
        authorized = controller.hasAccess
        let screen = NSApp.keyWindow?.screen ?? NSScreen.main
        let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        display = CGDisplayBounds(number?.uint32Value ?? CGMainDisplayID())
        layout = controller.layout(on: display)
    }
}
