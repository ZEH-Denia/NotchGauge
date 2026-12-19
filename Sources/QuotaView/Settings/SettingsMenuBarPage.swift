import AppKit
import SwiftUI

@MainActor
struct SettingsMenuBarPage: View {
    @ObservedObject var controller: IslandMenuBarController
    let copy: AppCopy

    @State private var layout = IslandMenuBarController.Layout()
    @State private var display = CGRect.zero
    @State private var authorized: Bool?
    @State private var refreshID = 0

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            if #available(macOS 27.0, *) {
                header
                if authorized == true {
                    if !controller.record.pending.isEmpty || !controller.record.verifying.isEmpty { recovery }
                    if controller.hidingEnabled {
                        if !controller.hidden.isEmpty { hiddenSection }
                        visibleSection
                        if layout.canExpandOverflow || !layout.overflow.isEmpty { overflowSection }
                    } else if !controller.otherVersion.isEmpty && controller.record.pending.isEmpty {
                        NativeSettingsCard {
                            NativeSettingsRow(title: peerSummary, symbol: "arrow.uturn.backward") {
                                Button(copy.text("恢复常驻", "Restore to Menu Bar")) { perform(.recoverOther) }
                            }
                        }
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
        .task(id: controller.working ? nil : refreshID) {
            guard !controller.working else { return }
            authorized = controller.hasAccess
            let screen = NSApp.keyWindow?.screen ?? NSScreen.main
            let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            display = CGDisplayBounds(number?.uint32Value ?? CGMainDisplayID())
            let current = await controller.layout(on: display)
            if !Task.isCancelled && !controller.working { layout = current }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didChangeScreenNotification)) { notification in
            if (notification.object as? NSWindow) === NSApp.keyWindow { refresh() }
        }
    }

    private var peerSummary: String {
        let count = controller.otherVersion.count
        return copy.text("另有 \(count) 个应用来自其他版本", "\(count) more apps from another version")
    }

    private var summary: String {
        if let progress = controller.progress {
            let count = "\(progress.completed)/\(progress.total)"
            return copy.text("已处理 \(count)", "Processed \(count)")
        }
        if authorized == false { return copy.text("需要辅助功能权限。", "Accessibility permission is required.") }
        if controller.hidingEnabled {
            let count = controller.hidden.count
            let local = copy.text("已隐藏 \(count) 个应用", "Hidden apps · \(count)")
            return controller.otherVersion.isEmpty ? local : local + " · " + peerSummary
        }
        let count = controller.record.resumeOwners.count
        return copy.text("已保存 \(count) 个应用，重新开启后隐藏。", "Saved apps · \(count). Turn on to hide them again.")
    }

    private var header: some View {
        let title = copy.text("隐藏菜单栏图标", "Hide Menu Bar Icons")
        return NativeSettingsCard {
            NativeSettingsRow(title: title, subtitle: summary, symbol: "eye.slash") {
                HStack(spacing: 12) {
                    if let progress = controller.progress {
                        ProgressView(value: Double(progress.completed), total: Double(max(1, progress.total)))
                            .frame(width: 64).accessibilityLabel(summary)
                    } else if controller.working { ProgressView().controlSize(.small) }
                    Menu {
                        if !controller.otherVersion.isEmpty {
                            Menu(peerSummary) {
                                ForEach(controller.otherVersion, id: \.bundleID) { owner in Text(owner.name) }
                            }
                            Divider()
                        }
                        Button(copy.text("刷新图标列表", "Refresh Icon List")) { refresh() }
                        Button(copy.text("系统设置…", "System Settings…")) { perform(.systemSettings) }
                    } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(copy.text("菜单栏", "Menu Bar"))
                    Toggle(title, isOn: Binding(get: { controller.hidingEnabled }, set: { perform(.setHiding($0)) }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                        .accessibilityValue(summary)
                        .disabled(authorized != true)
                }
            }
            .help(copy.text("关闭后恢复所有已隐藏的图标，重新开启时沿用原名单。", "Turn off to restore all hidden icons. Turn back on to hide the same apps again."))
        }
    }

    private func reason(_ failure: MenuBarChange.Failure) -> String {
        switch failure {
        case .interrupted: copy.text("上次操作中断", "Previous change interrupted")
        case .busy: copy.text("请先关闭系统设置窗口", "Close the System Settings window first")
        case .unavailable: copy.text("无法识别系统开关", "Menu bar control unavailable")
        case .unconfirmed: copy.text("系统尚未确认更改", "Change not confirmed by macOS")
        }
    }

    private func note(_ issue: IslandMenuBarController.Placement) -> String {
        switch issue {
        case .waiting: copy.text("尚未检测到全部图标", "Some icons have not appeared yet")
        case .overflow: copy.text("已恢复到溢出区", "Restored to overflow")
        case .unknown: copy.text("已显示，无法核对原位置", "Visible, original position unknown")
        case .misplaced: copy.text("与隐藏前的顺序不同", "Order changed since hiding")
        }
    }

    private var recovery: some View {
        settingsSection(copy.text("待核对", "Needs review")) {
            NativeSettingsCard {
                let pending = controller.record.pending
                ForEach(pending) { job in
                    if job.id != pending.first?.id { NativeSettingsDivider() }
                    let action = job.kind.showsIcon ? copy.text("恢复常驻", "Restore to Menu Bar") : copy.text("隐藏", "Hide")
                    appRow(job.owner, subtitle: action + " · " + reason(job.failure)) {
                        HStack {
                            Button(copy.text("重试", "Retry")) { perform(.retry(job)) }
                            if !job.kind.showsIcon && (job.failure == .interrupted || job.failure == .unconfirmed) {
                                Button(copy.text("恢复常驻", "Restore to Menu Bar")) { perform(.show(job.owner)) }
                            } else {
                                Button(copy.text("取消", "Cancel")) { perform(.cancelChange(job)) }
                            }
                        }
                    }
                }
                let checking = controller.record.verifying
                let hasOverflow = checking.contains { controller.placement[$0.bundleID] == .overflow }
                if hasOverflow {
                    if !pending.isEmpty { NativeSettingsDivider() }
                    NativeSettingsRow(title: copy.text("系统溢出区", "System Overflow"),
                        subtitle: copy.text("主栏空间不足，可展开查看其余图标。", "Expand to see icons that do not fit in the menu bar."),
                        symbol: "ellipsis.circle") {
                        Button(copy.text("展开", "Expand")) { perform(.showOverflow) }
                    }
                }
                ForEach(checking, id: \.bundleID) { owner in
                    if hasOverflow || !pending.isEmpty || owner != checking.first { NativeSettingsDivider() }
                    let issue = controller.placement[owner.bundleID] ?? .waiting
                    appRow(owner, subtitle: note(issue)) {
                        HStack {
                            if issue == .misplaced {
                                Button(copy.text("校正位置", "Correct position")) { perform(.reposition(owner)) }
                            } else {
                                Button(copy.text("重新检查", "Recheck")) { perform(.verify) }
                            }
                            Button(copy.text("完成", "Done")) { perform(.acceptPosition(owner.bundleID)) }
                        }
                    }
                }
            }
        }
    }

    private struct AppID: RawRepresentable, Hashable { let rawValue: String }

    private var visibleSection: some View {
        let rows = layout.visible
        let order = rows.map { AppID(rawValue: $0.id) }
        let apps = Dictionary(uniqueKeysWithValues: zip(order, rows))
        return VStack(alignment: .leading, spacing: SettingsLayoutMetrics.headingSpacing) {
            HStack {
                Text(copy.text("可见图标", "Visible Icons") + " · \(rows.count)")
                    .font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .help(copy.text("刷新图标列表", "Refresh Icon List"))
                    .accessibilityLabel(copy.text("刷新图标列表", "Refresh Icon List"))
            }.padding(.horizontal, SettingsLayoutMetrics.cardInset)
            if rows.isEmpty {
                NativeSettingsNote(text: copy.text("当前屏幕没有可管理的可见图标。", "There are no manageable visible icons on this display."))
            } else {
                SettingsReorderCard(savedOrder: { order }, move: { source, target in
                    guard let a = apps[source]?.item, let b = apps[target]?.item, source != target,
                          a.owner.itemCount == 1, b.owner.itemCount == 1 else { return }
                    perform(.move(a, b, a.frame.minX < b.frame.minX ? 1 : -1))
                }, hint: copy.text("拖动调整菜单栏顺序", "Drag to reorder menu bar icons"),
                   title: { apps[$0]?.owner.name ?? "" },
                   movable: { apps[$0]?.owner.itemCount == 1 && rows.count > 1 }) { id in
                    if let row = apps[id] {
                        HStack(spacing: SettingsLayoutMetrics.iconGap) {
                            icon(row.owner)
                            Text(row.owner.name).font(SettingsLayoutMetrics.titleFont).lineLimit(1)
                            Spacer()
                            hideButton(row.owner)
                        }
                        .controlSize(.small)
                        .contextMenu {
                            if let left = row.moveLeft {
                                Button(copy.text("向左移动 \(row.owner.name)", "Move \(row.owner.name) Left")) { perform(left) }
                            }
                            if let right = row.moveRight {
                                Button(copy.text("向右移动 \(row.owner.name)", "Move \(row.owner.name) Right")) { perform(right) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func hideButton(_ owner: SystemMenuBar.Owner) -> some View {
        Button(copy.text("隐藏", "Hide")) { perform(.hide(owner)) }
            .accessibilityLabel(copy.text("隐藏 \(owner.name)", "Hide \(owner.name)"))
            .help(copy.text("隐藏按应用生效，同一应用的图标会一起隐藏。", "Hiding applies to all menu bar icons from an app."))
    }

    private var overflowSection: some View {
        settingsSection(copy.text("溢出图标", "Overflow Icons")) {
            NativeSettingsCard {
                if layout.canExpandOverflow {
                    NativeSettingsRow(title: copy.text("系统溢出区", "System Overflow"), symbol: "ellipsis.circle") {
                        Button(copy.text("展开", "Expand")) { perform(.showOverflow) }
                    }
                }
                ForEach(layout.overflow) { row in
                    if layout.canExpandOverflow || row.id != layout.overflow.first?.id { NativeSettingsDivider() }
                    appRow(row.owner) { hideButton(row.owner) }
                }
            }
        }
    }

    private var hiddenSection: some View {
        let owners = controller.hidden.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return settingsSection(copy.text("已隐藏", "Hidden Icons") + " · \(owners.count)") {
            NativeSettingsCard {
                ForEach(owners, id: \.bundleID) { owner in
                    if owner.bundleID != owners.first?.bundleID { NativeSettingsDivider() }
                    appRow(owner) {
                        HStack(spacing: 10) {
                            Button(copy.text("恢复常驻", "Restore to Menu Bar")) { perform(.show(owner)) }
                                .accessibilityLabel(copy.text("恢复 \(owner.name) 常驻", "Restore \(owner.name) to Menu Bar"))
                            Menu {
                                if controller.temporarilyShown.contains(owner.bundleID) {
                                    Button(copy.text("收回图标", "Rehide")) { perform(.hide(owner)) }
                                } else if owner.itemCount == 1 {
                                    Button(copy.text("打开菜单", "Open Menu")) { perform(.open(owner, 0)) }
                                } else {
                                    ForEach(0..<owner.itemCount, id: \.self) { index in
                                        Button(copy.text("图标 \(index + 1)", "Icon \(index + 1)")) { perform(.open(owner, index)) }
                                    }
                                }
                            } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                            .accessibilityLabel(owner.name + " · " + copy.text("打开菜单", "Open Menu"))
                        }
                    }
                }
            }
        }
    }

    private func icon(_ owner: SystemMenuBar.Owner) -> some View {
        Group {
            if let icon = owner.appIcon { Image(nsImage: icon).resizable().scaledToFit() }
            else { Image(systemName: "app").foregroundStyle(.secondary) }
        }
        .frame(width: SettingsLayoutMetrics.detailIconSize, height: SettingsLayoutMetrics.detailIconSize)
        .accessibilityHidden(true)
    }

    private func appRow<Control: View>(_ owner: SystemMenuBar.Owner, subtitle: String? = nil,
                                      @ViewBuilder control: @escaping () -> Control) -> some View {
        SettingsListRow(title: owner.name, subtitle: subtitle, icon: { icon(owner) }, control: control)
    }

    private func perform(_ action: IslandMenuBarController.Action) {
        controller.perform(action, on: display)
    }

    private func refresh() { refreshID &+= 1 }
}
