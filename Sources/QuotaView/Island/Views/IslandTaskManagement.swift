import AppKit
import SwiftUI
import NotchGaugeCore

extension IslandBoardState {
    // Pass value snapshots to the menu so its native label updates when tasks
    // arrive after the first render, even before the user changes the grouping.
    var taskFooter: (count: String, status: String, emphasis: Color?) {
        let visible = visibleTasks
        let count = visible.count == 1 ? text("1 个会话", "1 session")
            : text("\(visible.count) 个会话", "\(visible.count) sessions")
        if tasks.isEmpty { return (count, summary, nil) }
        if visible.isEmpty { return (count, text("全部折叠", "All collapsed"), nil) }
        let grouped = Dictionary(grouping: visible, by: \.renderState.visualState)
        let priority: [CodexActivityVisualState] = [.awaitingConfirmation, .error, .unavailable, .disconnectedCodex]
        let order = priority + CodexActivityVisualState.allCases.filter { !priority.contains($0) }
        let status = order.compactMap { visual -> String? in
            guard let matching = grouped[visual], let first = matching.first else { return nil }
            return "\(matching.count) \(first.renderState.statusTitle)"
        }.joined(separator: " · ")
        let emphasis = priority.first(where: { grouped[$0] != nil }).map { state in
            state == .awaitingConfirmation ? IslandBoardStyle.attention : IslandBoardStyle.failure
        }
        return (count, status, emphasis)
    }

    fileprivate var canManageTasks: Bool {
        display?.visible == true && display?.privacyMode == false && IslandTaskLibrary.shared.accessible
    }

    fileprivate func projectTitle(_ project: IslandTaskProject) -> String {
        if project == .ungrouped { return text("未分组", "Ungrouped") }
        return IslandTaskLibrary.shared.alias(for: project.id) ?? project.name
    }

    fileprivate func openTaskConversation(_ data: IslandTaskDetailData?) {
        guard let data, canManageTasks else { return }
        Task { @MainActor [weak self] in
            var resolved = data
            if let native = data.nativeConversation {
                resolved.nativeConversation = await IslandConversationNavigation.resolve(native)
            }
            guard let self, self.canManageTasks else { return }
            if let url = resolved.conversationURL, await IslandConversationNavigation.open(url) { return }
            guard self.canManageTasks else { return }
            let alert = NSAlert()
            alert.messageText = self.text("无法打开原会话", "Couldn’t open the conversation")
            alert.informativeText = self.text("请检查原应用或终端会话是否仍可用。", "Check that the original app or terminal session is still available.")
            alert.addButton(withTitle: self.text("好", "OK"))
            alert.runModal()
        }
    }
}

struct IslandTaskMenu: View {
    @ObservedObject var state: IslandBoardState
    let countLabel: String
    @ObservedObject private var library = IslandTaskLibrary.shared

    var body: some View {
        HStack(spacing: 5) {
            if library.canUndo {
                Button { library.undo() } label: {
                    Image(systemName: "arrow.uturn.backward.circle.fill")
                }
                .buttonStyle(.plain)
                .help(state.text("撤销清理（5 秒内）", "Undo removal within 5 seconds"))
                .accessibilityLabel(state.text("撤销清理", "Undo removal"))
            }
            if state.canManageTasks {
                Menu {
                    Toggle(state.text("按项目分组", "Group by project"), isOn: Binding(
                        get: { library.grouped }, set: { library.setGrouped($0) }))
                    if library.grouped {
                        Menu(state.text("筛选项目", "Filter by project")) {
                            let groups = library.rows(state.tasks, attentionOnly: false, privacy: false,
                                applyingFilter: false).compactMap(\.group)
                            Button { library.filter(nil) } label: {
                                Label(state.text("所有项目", "All projects"), systemImage: library.selectedProject == nil ? "checkmark" : "folder")
                            }
                            ForEach(groups) { group in
                                Button { library.filter(group.id) } label: {
                                    Label(state.projectTitle(group.project), systemImage: group.id == library.selectedProject ? "checkmark" : "folder")
                                }
                            }
                        }.disabled(state.attentionOnly)
                    }
                    Divider()
                    historyMenu
                    if library.canUndo {
                        Button(state.text("撤销清理", "Undo removal")) { library.undo() }
                    }
                } label: {
                    HStack(spacing: 4) {
                        count
                        Image(systemName: library.selectedProject == nil ? "chevron.down" : "line.3.horizontal.decrease.circle.fill")
                    }
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(state.text("管理任务与本机历史", "Manage tasks and local history"))
            } else { count }
        }
    }

    private var count: some View {
        Text(countLabel).monospacedDigit()
    }

    private var historyMenu: some View {
        Menu(state.text("近期完成", "Recent completions")) {
            Menu(state.text("本机保留时间", "Keep on this Mac")) {
                Text(state.text("仅保留完成时间、耗时、Token 和会话标识，最多 100 条。", "Keeps only completion time, duration, tokens and session identifiers. Limit 100 entries."))
                Text(state.text("关闭会清除本机历史。", "Turning this off clears local history."))
                ForEach(IslandTaskLibrary.retentionOptions, id: \.self) { hours in
                    Button { library.setRetention(hours: hours) } label: {
                        Label(retentionTitle(hours), systemImage: library.historyHours == hours ? "checkmark" : "clock")
                    }
                }
            }
            if library.historyHours == 0 {
                Text(state.text("本机历史已关闭", "Local history is off"))
            } else if library.history.isEmpty {
                Text(state.text("暂无完成记录", "No recent completions"))
            } else {
                Menu(state.text("清除本机历史", "Clear local history")) {
                    Button(state.text("确认清除", "Confirm clearing"), role: .destructive) { library.clearHistory() }
                }
                Divider()
                ForEach(library.history) { receipt in
                    let target = library.conversation(for: receipt)
                    Button {
                        state.openTaskConversation(library.conversation(for: receipt))
                    } label: {
                        Label(receiptTitle(receipt), systemImage: target == nil ? "checkmark.circle" : "arrow.up.right.circle")
                    }.disabled(target == nil)
                }
            }
        }
    }

    private func retentionTitle(_ hours: Int) -> String {
        if hours == 0 { return state.text("关闭", "Off") }
        if hours == 1 { return state.text("1 小时", "1 hour") }
        return hours <= 24 ? state.text("\(hours) 小时", "\(hours) hours") : state.text("\(hours / 24) 天", "\(hours / 24) days")
    }

    private func receiptTitle(_ receipt: IslandTaskReceipt) -> String {
        let date = receipt.endedAt.formatted(date: .abbreviated, time: .standard)
        let provider = IslandAgentProvider(rawValue: receipt.providerID)?.displayName ?? "—"
        let duration = receipt.elapsedSeconds.map { String(format: "%d:%02d:%02d", $0 / 3600, $0 / 60 % 60, $0 % 60) } ?? "—"
        let tokens = receipt.tokens.map { CodexActivityTokenUsageFormatter.string(for: $0) } ?? "—"
        let scope = receipt.tokens != nil && !receipt.isTurnUsage ? state.text("会话累计 ", "Session total ") : ""
        return "\(date)  ·  \(provider)  ·  \(duration)  ·  \(scope)\(tokens) tok"
    }
}

struct IslandProjectHeader: View {
    let state: IslandBoardState
    let group: IslandProjectGroup
    private let library = IslandTaskLibrary.shared

    var body: some View {
        HStack(spacing: 6) {
            Button { library.toggleCollapsed(group.id) } label: {
                HStack(spacing: 6) {
                    Image(systemName: group.collapsed ? "chevron.right" : "chevron.down")
                        .frame(width: 10)
                    if library.isPinned(project: group.id) { Image(systemName: "pin.fill") }
                    Text(state.projectTitle(group.project)).lineLimit(1).truncationMode(.middle)
                    Text("\(group.count)").foregroundStyle(Color.islandInk(.secondary)).monospacedDigit()
                }.contentShape(Rectangle())
            }
            .disabled(group.needsAttention)
            .help(group.needsAttention ? state.text("待确认任务保持展开", "Pending requests stay visible")
                  : group.collapsed ? state.text("展开项目", "Expand project") : state.text("折叠项目", "Collapse project"))
            Spacer(minLength: 4)
            Menu {
                Button(library.selectedProject == group.id ? state.text("所有项目", "All projects") : state.text("只看此项目", "Show only this project")) {
                    library.filter(library.selectedProject == group.id ? nil : group.id)
                }.disabled(state.attentionOnly)
                Button(library.isPinned(project: group.id) ? state.text("取消固定项目", "Unpin project") : state.text("固定项目", "Pin project")) {
                    library.toggleProjectPin(group.id)
                }
                if group.project != .ungrouped {
                    Button(state.text("设置项目别名…", "Set project alias…")) { rename() }
                }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel(state.text("项目选项", "Project options"))
        }
        .buttonStyle(.plain)
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(Color.islandInk(.white.opacity(0.84)))
        .padding(.horizontal, IslandVibeLayout.contentInset)
    }

    private func rename() {
        guard state.canManageTasks else { return }
        let alert = NSAlert(), field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.messageText = state.text("设置项目别名", "Set project alias")
        alert.informativeText = state.text("别名仅保存在本机。留空可恢复文件夹名。", "Saved only on this Mac. Leave blank to restore the folder name.")
        field.placeholderString = group.project.name
        field.stringValue = library.alias(for: group.id) ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: state.text("保存", "Save"))
        alert.addButton(withTitle: state.text("取消", "Cancel"))
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn, state.canManageTasks else { return }
        library.rename(group.id, to: field.stringValue)
    }
}

struct IslandTaskActions: ViewModifier {
    let state: IslandBoardState
    let task: CodexMultitaskRenderTask
    private let library = IslandTaskLibrary.shared

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .topLeading) {
                if state.canManageTasks && library.isPinned(task) {
                    Image(systemName: "pin.fill").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.islandInk(.white))
                        .padding(4).background(Color.islandContrast(light: .white, dark: .black), in: Circle()).allowsHitTesting(false)
                        .accessibilityLabel(state.text("已固定", "Pinned"))
                }
            }
            .contextMenu {
                if state.canManageTasks {
                    Button {
                        guard let current = currentTask else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(current.title, forType: .string)
                    } label: { Label(state.text("复制标题", "Copy title"), systemImage: "doc.on.doc") }
                    let info = state.display?.taskDetails[task.id]
                    Button {
                        guard currentTask != nil else { return }
                        state.openTaskConversation(state.display?.taskDetails[task.id])
                    } label: { Label(state.text("打开原会话", "Open original conversation"), systemImage: "arrow.up.right.square") }
                    .disabled(info?.nativeConversation == nil && info?.desktopThreadID == nil)
                    Button {
                        guard let current = currentTask else { return }
                        library.togglePin(current)
                    } label: {
                        let pinned = library.isPinned(task)
                        Label(pinned ? state.text("取消固定任务", "Unpin task") : state.text("固定任务", "Pin task"),
                              systemImage: pinned ? "pin.slash" : "pin")
                    }
                    Divider()
                    Button {
                        guard currentTask != nil else { return }
                        state.archiveTask(task.id)
                    } label: { Label(state.text("仅清理卡片", "Remove card only"), systemImage: "archivebox") }
                }
            }
    }

    // A menu can stay open across a new turn or a privacy transition.
    private var currentTask: CodexMultitaskRenderTask? {
        guard state.canManageTasks else { return nil }
        return state.tasks.first { $0.id == task.id && $0.renderState.taskIdentity == task.renderState.taskIdentity }
    }
}
