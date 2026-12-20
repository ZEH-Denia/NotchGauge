import AppKit
import SwiftUI
import NotchGaugeCore

private struct IslandBoardTaskRow: View {
    @Environment(\.appLanguage) private var appLanguage
    let progressEffect: AppPreferences.CodexActivityProgressEffect
    let task: CodexMultitaskRenderTask
    let selected: Bool
    let detailOpen: Bool
    let metadata: IslandSessionMetadata?
    let english: Bool
    let playback: Bool
    let effectVisible: Bool
    let reduceMotion: Bool
    let subagentsVisible: Bool
    var cardWidth: CGFloat = 656
    let onArchive: () -> Void
    let action: () -> Void
    @Environment(\.islandHoveredTaskID) private var hoveredID
    private var hovered: Bool { hoveredID == task.id }
    var body: some View {
        Button(action: action) {
            IslandTaskCard(progressEffect: progressEffect, task: task, selected: selected, metadata: metadata, english: english,
                playback: playback, effectVisible: effectVisible, reduceMotion: reduceMotion,
                subagentsVisible: subagentsVisible, hovered: hovered, showsArchiveButton: true, cardWidth: cardWidth)
        }.buttonStyle(.plain)
            .accessibilityValue(detailOpen ? AppCopy(language: appLanguage ?? (english ? .english : .simplifiedChinese))
                .text("详情已展开", "Details open") : "")
            .overlay(alignment: Alignment(horizontal: .trailing, vertical: .islandTaskHeader)) {
                // Sibling hit target: archive must never also select/open the card.
                IslandTaskArchiveButton(english: english, showsArchiveIcon: hovered, provider: task.provider, action: onArchive)
                    .padding(.trailing, IslandVibeLayout.contentInset)
                    .alignmentGuide(.islandTaskHeader) { $0[VerticalAlignment.center] }
            }
            .contentShape(IslandVibeLayout.rowShape)
    }
}

// The two pages share a linear progress value with the contour. Fade the
// outgoing text early, including when the user reverses a partially open page.
struct IslandPageReveal: ViewModifier, Animatable {
    var visibility: Double
    let travel: CGFloat

    var animatableData: Double {
        get { visibility }
        set { visibility = newValue }
    }

    static func opacity(at visibility: Double) -> Double {
        let t = max(0, min(1, (visibility - 0.22) / 0.78))
        return t * t * (3 - 2 * t)
    }

    func body(content: Content) -> some View {
        content.opacity(Self.opacity(at: visibility))
            .offset(y: travel * CGFloat(1 - visibility))
    }

    static func insertion(travel: CGFloat) -> AnyTransition {
        .asymmetric(insertion: .modifier(active: Self(visibility: 0, travel: travel),
                                         identity: Self(visibility: 1, travel: travel)),
                    removal: .identity)
    }
}

private extension View {
    func boardPage(visible: Bool, travel: CGFloat) -> some View {
        self.transaction { $0.animation = nil }
            .modifier(IslandPageReveal(visibility: visible ? 1 : 0, travel: travel))
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .transition(IslandPageReveal.insertion(travel: travel))
    }
}

// Task events update the same board, but don't change the charts. Compare
// captured values, never the current value of a live Binding. The media
// controls, utility buttons and usage preferences still observe their owners.
private struct IslandLiveUsagePage: View, Equatable {
    private struct Inputs: Equatable {
        let snapshot: CurrentCodexPresentation?
        let status: IslandUsagePresentation.State
        let options: IslandUsageOptions
        let english, privacy, playback, hidesTicket, refreshing: Bool
        let width, maximumHeight: CGFloat
        let detailDuration: Double
        let claude: IslandClaudeUsage?
        let antigravity: AntigravityUsage?
        let quotas: [IslandAgentProvider: AgentQuotaState]
        let now: Date
        let provider: IslandAgentProvider
    }

    private let state: IslandBoardState
    private let media: IslandMediaPlayback?
    private let inputs: Inputs

    init(state: IslandBoardState, media: IslandMediaPlayback) {
        self.state = state
        let display = state.display
        self.media = display?.visible == true && !state.compact && !state.showsReset ? media : nil
        inputs = Inputs(snapshot: display?.usageSnapshot, status: display?.usageState ?? .loading,
            options: display?.usageOptions ?? .init(), english: state.english, privacy: display?.privacyMode == true,
            playback: !state.compact && state.showsUsage && state.playback && !state.showsReset && !state.resetTransitionInFlight,
            hidesTicket: state.resetTransitionInFlight, refreshing: state.isRefreshingUsage,
            width: state.expandedWidth - IslandVibeLayout.listInset * 2, maximumHeight: state.maximumPageHeight,
            detailDuration: state.expansionSpeed.detailDuration,
            claude: display?.claudeUsage, antigravity: display?.antigravityUsage, quotas: display?.agentQuotas ?? [:],
            now: state.floatingUsageClock.now, provider: state.usageProvider)
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.state === rhs.state && lhs.media === rhs.media && lhs.inputs == rhs.inputs
    }

    var body: some View {
        IslandUsageBento(snapshot: inputs.snapshot, usageState: inputs.status, english: inputs.english,
            contentWidth: inputs.width, options: inputs.options, privacy: inputs.privacy,
            playbackEnabled: inputs.playback, hidesTicket: inputs.hidesTicket, onReset: state.openReset,
            utilities: IslandUtilityActions(state: state), maximumHeight: inputs.maximumHeight,
            onHeightChange: state.updateUsageHeight, claudeUsage: inputs.claude, antigravityUsage: inputs.antigravity,
            agentQuotas: inputs.quotas, media: media,
            onRetry: inputs.refreshing ? nil : { Task { await state.refreshUsage() } },
            insights: state.usageInsights, now: inputs.now,
            provider: Binding(get: { state.usageProvider }, set: { state.chooseUsageProvider($0) }))
            .environment(\.islandDetailDuration, inputs.detailDuration)
    }
}

// Both hosts keep their final layout throughout a transition. The AppKit surface
// animates only the shell path, mask, opacity and a small content translation.
struct IslandBoardView: View {
    @ObservedObject var state: IslandBoardState
    @ObservedObject private var media: IslandMediaPlayback
    let compactContent: Bool
    @State private var visibility = IslandListVisibility()
    private var visibleElements: Set<IslandListElement> { visibility.visible }
    private var scrollLink: IslandTaskScrollLink { state.taskScrollLink }
    @State private var approvalScrollLink = IslandTaskScrollLink()
    @State private var hoveredTaskID: Int?

    init(state: IslandBoardState, compactContent: Bool) {
        self.state = state
        self.media = state.media
        self.compactContent = compactContent
    }

    private var watchesMedia: Bool {
        compactContent && state.presentsLiveSystemContent
    }

    var body: some View {
        Group {
            if compactContent { compact }
            else if state.showsExpandedContent {
                // The native host remains at its final frame. Release its hidden
                // subtree only after the outgoing page has finished fading.
                VStack(spacing: 0) {
                    header
                    ZStack(alignment: .top) {
                        if state.showsUsage || state.usageTransitionActive {
                            usageFlow.boardPage(visible: state.showsUsage, travel: 4)
                        }
                        if !state.showsUsage || state.usageTransitionActive {
                            taskPage.boardPage(visible: !state.showsUsage, travel: -3)
                        }
                    }
                    .animation(state.usageTransitionActive && !state.reduceMotion ? .linear(duration: state.expansionSpeed.duration) : nil,
                               value: state.showsUsage)
                }
            }
        }
        .task(id: watchesMedia) {
            if watchesMedia { await media.watch { [weak board = state] in board?.presentsLiveSystemContent == true } }
        }
        .task(id: compactContent && state.showsSystemAdjustmentFeedback) {
            if compactContent && state.showsSystemAdjustmentFeedback { await state.systemControls.watch() }
        }
        .task(id: compactContent && state.canReplaceSystemAdjustmentHUD) {
            if compactContent && state.canReplaceSystemAdjustmentHUD {
                await state.systemControls.watchMediaKeys(while: { [weak board = state] in board?.canReplaceSystemAdjustmentHUD == true },
                    confirmVisibility: { [weak board = state] in board?.canHandleSystemAdjustmentKey() == true })
            }
        }
        .task(id: compactContent ? nil : state.selectedConversation) {
            guard !compactContent else { return }
            let target = state.selectedConversation
            state.availableConversation = nil
            guard let target else { return }
            repeat {
                let resolved = await IslandConversationNavigation.resolve(target)
                guard !Task.isCancelled, state.selectedConversation == target else { return }
                if let resolved {
                    if state.availableConversation?.target != resolved { state.availableConversation = (target, resolved) }
                } else if state.availableConversation != nil { state.availableConversation = nil }
                guard target.needsRecheck(after: resolved) else { return }
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
            } while !Task.isCancelled
        }
        .environment(\.appLanguage, state.language)
        .environment(\.locale, Locale(identifier: state.language.localeIdentifier))
        .environment(\.islandGlassActive, !compactContent && state.showsExpandedContent)
        .environment(\.islandLiquidGlassEnabled, state.display?.islandMaterial == .liquidGlass)
        .environment(\.islandMinimal, state.display?.islandMaterial == .minimal)
        .environment(\.islandHoveredTaskID, hoveredTaskID)
        .onChange(of: state.compact || state.showsUsage) { _, hidden in
            if hidden { hoveredTaskID = nil }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            if state.geometry.isSimulated {
                UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8)
                    .fill(.black)
                    .overlay {
                        UnevenRoundedRectangle(bottomLeadingRadius: 8, bottomTrailingRadius: 8)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                    }
                    .overlay { Circle().fill(Color(white: 0.12)).frame(width: 7, height: 7) }
                    .frame(width: state.geometry.cameraWidth, height: state.geometry.bandHeight)
                    .offset(x: compactContent ? state.compactLayout.cameraOffset : 0)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .modifier(IslandBoardInk(expandedGlass: !compactContent && state.display?.islandMaterial == .liquidGlass,
            region: compactContent || state.compact ? nil : IslandWallpaperRegion(
                screen: state.geometry.screenFrame, centerX: state.geometry.centerX,
                size: CGSize(width: state.surfaceWidth, height: state.expandedHeight),
                shade: AppPreferences.IslandGlassDegree.shadeStops(state.display?.islandGlassDegree
                    ?? AppPreferences.IslandGlassDegree.defaultValue)[0].opacity)))
        .transaction { $0.animation = nil }
        .accessibilityHidden(compactContent ? !state.compact : state.compact)
    }
    private var taskPage: some View {
        VStack(spacing: 0) {
            if let approval = state.approval {
                IslandApprovalView(task: approval.task, metadata: state.display?.sessionMetadata[approval.task.id],
                    request: approval.request, metrics: state.approvalMetrics(request: approval.request),
                    english: state.english, visible: !state.compact && state.display?.visible == true,
                    playbackEnabled: state.display?.playbackEnabled == true, reduceMotion: state.reduceMotion,
                    scrollLink: approvalScrollLink,
                    draft: state.approvalDraftBinding(for: approval.request.id),
                    onDecision: { requestID, decision in state.onConfirmation?(approval.task.id, requestID, decision) },
                    onDismiss: { state.onDismissConfirmation?(approval.task.id, approval.request.id) },
                    showsLocalDismiss: approval.request.canDismissLocally,
                    onArchive: { state.onArchive?(approval.task.id) },
                    progressEffect: state.display?.effect ?? .dropField, utilities: IslandUtilityActions(state: state))
                    .id(approval.request.id)
            } else {
                ForEach(state.expandedSectionOrder, id: \.self) { section in
                    switch section {
                    case .media:
                        taskMediaControls
                    case .tasks:
                        taskList
                    case .menuBar:
                        let layout = state.hiddenMenuBarLayout
                        if layout.height > 0 {
                            IslandHiddenMenuBarStrip(items: state.hiddenMenuBarItems, layout: layout,
                                copy: AppCopy(language: state.language), openingID: state.openingShortcut) { state.onOpenHiddenMenuBarItem?($0) }
                                .padding(.leading, IslandVibeLayout.listInset)
                                .padding(.trailing, state.taskListTrailingInset)
                        }
                    }
                }
                let footer = state.taskFooter
                IslandChromeFooter {
                    HStack(spacing: 12) {
                        IslandTaskMenu(state: state, countLabel: footer.count)
                        if let memory = state.memoryActivity {
                            HStack(spacing: 5) {
                                IslandSmallActivityOrb(visualState: .compactingContext,
                                    playback: state.playback && !state.compact)
                                Text(state.text("记忆整理", "Memory consolidation"))
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .help(memory.label(english: state.english, language: state.language))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(memory.label(english: state.english, language: state.language))
                        }
                    }.lineLimit(1)
                } trailing: {
                    Text(footer.status).lineLimit(1).truncationMode(.tail)
                        .monospacedDigit()
                        .fontWeight(footer.emphasis == nil ? .regular : .semibold)
                        .foregroundStyle(Color.islandInk(footer.emphasis ?? .secondary))
                        .help(footer.status)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                        .accessibilityHint(footer.status)
                    IslandUtilityActions(state: state)
                }
            }
        }
        .onReceive(IslandTaskLibrary.shared.$layoutRevision.dropFirst()) { _ in
            Task { @MainActor in state.refreshTaskLayout() }
        }
    }

    private var taskList: some View {
        let rows = state.taskRows
        let heights = state.taskRowHeights(rows)
        let layout = IslandTaskListLayout(taskIDs: rows.map(\.id),
            detailID: state.inlineDetail?.id, detailHeight: state.detailHeight, rowHeights: heights)
        let residents = visibility.residentTaskIDs.union(
            scrollLink.transitionResidents(layout: layout, viewport: state.listHeight))
        return ScrollView(.vertical) {
            // A variable-height detail makes LazyVStack estimate offscreen rows
            // incorrectly. Exact row slots keep rail/visibility geometry deterministic;
            // viewport/nearby content stays mounted, with offscreen playback stopped.
            VStack(spacing: IslandVibeLayout.rowSpacing) {
                ForEach(rows) { row in
                    taskGroup(row, layout: layout, residentTaskIDs: residents).id(row.id)
                }
                if rows.isEmpty {
                    Text(state.text("等待任务开始", "Waiting for tasks"))
                        .font(.system(size: 12)).foregroundStyle(IslandBoardStyle.muted)
                        .frame(maxWidth: .infinity).frame(height: IslandVibeLayout.rowHeight)
                }
            }.padding(.leading, IslandVibeLayout.listInset)
                .padding(.trailing, state.taskListTrailingInset)
                .padding(.vertical, IslandVibeLayout.listVerticalInset)
                .background(IslandTaskScrollConfiguration(
                    layout: layout,
                    active: state.showsExpandedContent && !state.showsUsage && state.display?.visible == true,
                    onVisibilityChange: { visibility = $0 }, link: scrollLink, viewportHeight: state.listHeight))
        }.scrollIndicators(.never)
        .frame(height: state.listHeight)
        .overlay {
            IslandTaskEdgeOverlay(link: scrollLink)
                .padding(.leading, IslandVibeLayout.listInset)
                .padding(.trailing, state.taskListTrailingInset)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        .overlay(alignment: .trailing) {
            if state.showsScrollRail {
                IslandTaskScrollRailView(link: scrollLink, label: state.text("任务滚动条", "Task scrollbar"))
                    .frame(width: IslandVibeLayout.scrollRailWidth, height: state.listHeight - IslandVibeLayout.rowSpacing)
                    .padding(.trailing, IslandVibeLayout.scrollRailTrailingInset)
                    .padding(.bottom, IslandVibeLayout.rowSpacing)
            }
        }
        // Target rows are mounted in this body; native layout
        // restores the anchor before visibility and drawing commit.
    }

    @ViewBuilder private var taskMediaControls: some View {
        if state.taskMediaControlsHeight > 0 {
            IslandMediaControls(copy: AppCopy(language: state.language), media: media)
                .padding(.horizontal, IslandVibeLayout.listInset)
        }
    }
    private var usageFlow: some View {
        ZStack(alignment: .top) {
            IslandLiveUsagePage(state: state, media: media).equatable()
                .frame(width: state.expandedWidth, height: min(state.usageHeight, state.maximumPageHeight), alignment: .top)
                .environment(\.islandGlassActive, !state.compact && !state.showsReset)
                .opacity(state.showsReset ? 0 : 1)
                .animation(state.reduceMotion ? nil : .easeOut(duration: state.expansionSpeed.crossfadeDuration), value: state.showsReset)
                .allowsHitTesting(!state.showsReset && !state.resetTransitionInFlight)
                .accessibilityHidden(state.showsReset)
            Group {
                if state.showsReset || state.resetTransitionInFlight {
                    IslandResetPage(data: .init(snapshot: state.display?.privacyMode == true ? nil
                            : state.effectiveUsageProvider == .claudeCode ? state.display?.claudeUsage?.presentation : state.display?.usageSnapshot),
                        usageState: state.effectiveUsageProvider == .claudeCode ? .current : state.display?.usageState ?? .loading,
                        english: state.english, playbackEnabled: !state.compact && state.playback && state.showsReset && !state.resetTransitionInFlight,
                        hidesTicket: state.resetTransitionInFlight, utilities: IslandUtilityActions(state: state), maximumHeight: state.maximumPageHeight, onHeightChange: state.updateResetHeight,
                        provider: state.effectiveUsageProvider, resetController: state.resetController,
                        ticketIsEmptyOverride: state.resetTicketIsEmpty,
                        isPresented: state.showsReset && !state.compact && !state.resetTransitionInFlight)
                        .frame(width: state.resetWidth, height: min(state.resetHeight, state.maximumPageHeight), alignment: .top)
                        .environment(\.islandGlassActive, !state.compact && state.showsReset)
                        .opacity(state.showsReset ? 1 : 0)
                        .allowsHitTesting(state.showsReset && !state.resetTransitionInFlight)
                        .accessibilityHidden(!state.showsReset)
                        .transition(.opacity)
                }
            }.animation(state.reduceMotion ? nil : .easeOut(duration: state.expansionSpeed.crossfadeDuration), value: state.showsReset)
        }.frame(width: state.expandedWidth, height: min(max(state.usageHeight, state.resetHeight), state.maximumPageHeight), alignment: .top)
            .overlayPreferenceValue(IslandResetTicketAnchors.self) { anchors in
                GeometryReader { proxy in
                    if state.resetTransitionInFlight {
                        // Keep the flight host mounted while its two anchors settle.
                        IslandResetTicketFlightView(serial: state.resetTransitionSerial, toReset: state.showsReset,
                            active: !state.compact && state.display?.visible != false,
                            source: anchors[.usage].map { proxy[$0] } ?? .zero,
                            destination: anchors[.reset].map { proxy[$0] } ?? .zero,
                            reduceMotion: state.reduceMotion, provider: state.effectiveUsageProvider,
                            isEmpty: state.resetTicketIsEmpty, onStart: state.didStartResetTransition, onCompletion: state.finishResetTransition)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    if state.showsReset, let controller = state.resetController {
                        IslandResetDustOverlay(controller: controller,
                            cardRect: anchors[.reset].map { proxy[$0] } ?? .zero,
                            playbackEnabled: !state.compact && state.playback
                                && state.effectiveUsageProvider == .codex && !state.resetTransitionInFlight,
                            reduceMotion: state.reduceMotion)
                    }
                }
            }
    }
    private var header: some View {
        IslandSystemFeedbackContent(controls: state.systemControls,
            enabled: !state.compact && state.showsSystemAdjustmentFeedback) { feedback in
            expandedHeader(feedback)
        }
    }
    private func expandedHeader(_ feedback: IslandSystemControls.Feedback?) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                if state.showsUsage {
                    let backTitle = state.showsReset ? state.text("返回", "Back") : state.text("返回任务", "Tasks")
                    Button { state.showsReset ? state.closeReset() : state.closeUsage() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(IslandChromeMetrics.iconFont)
                            if !state.showsReset || feedback == nil { Text(backTitle) }
                        }
                        .font(IslandChromeMetrics.navigationFont).foregroundStyle(Color.islandInk(.white))
                        .padding(.horizontal, IslandChromeMetrics.labelInset)
                        .frame(height: IslandChromeMetrics.buttonSize).contentShape(Capsule())
                    }.buttonStyle(IslandUtilityButtonStyle())
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityLabel(backTitle)
                    if !state.showsReset && feedback == nil {
                        // Preserve the complete action before spending space on a secondary title.
                        ViewThatFits(in: .horizontal) {
                            Text(state.text("用量统计", "Usage")).fixedSize()
                            Text(state.text("用量", "Usage")).fixedSize()
                            Color.clear.frame(width: 0, height: 0)
                        }.font(IslandChromeMetrics.navigationFont).foregroundStyle(IslandBoardStyle.muted)
                    }
                } else if state.approval != nil {
                    Circle().fill(IslandBoardStyle.confirmationHighlight).frame(width: 4, height: 4)
                    if feedback == nil {
                        Text(state.text("待确认", "Pending request")).font(IslandChromeMetrics.font)
                            .foregroundStyle(Color.islandInk(IslandBoardStyle.confirmationHighlight))
                    }
                } else {
                    Button { state.openUsage() } label: {
                        quotaSummary.padding(.leading, IslandChromeMetrics.quotaRingLeadingInset)
                            .padding(.trailing, IslandChromeMetrics.labelInset)
                            .frame(height: IslandChromeMetrics.buttonSize).contentShape(Capsule())
                    }.buttonStyle(IslandUtilityButtonStyle())
                        .accessibilityLabel(state.text("查看用量统计", "View usage"))
                        .accessibilityValue(state.quota)
                        .help(state.usageHelp)
                }
                if let feedback { expandedSystemLevel(feedback) }
                Spacer(minLength: 0)
            }.frame(width: state.geometry.hasCamera ? state.headerSideWidth : nil)
                .frame(maxWidth: .infinity).clipped()
            if state.geometry.hasCamera { Color.clear.frame(width: state.geometry.cameraWidth + 16) }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                if let approval = state.approval {
                    if approval.request.queueCount > 1 {
                        Button { state.onNextRequest?(approval.task.id) } label: {
                            Text("\(approval.request.queueIndex)/\(approval.request.queueCount) →")
                                .padding(.horizontal, IslandChromeMetrics.labelInset).frame(height: IslandChromeMetrics.buttonSize)
                        }.buttonStyle(IslandUtilityButtonStyle()).accessibilityHint(state.text("下一项待处理请求", "Next pending request"))
                    }
                    Button { state.dismissDetail() } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.left").font(IslandChromeMetrics.iconFont)
                            Text(state.text("返回列表", "Back to sessions")).font(IslandChromeMetrics.font)
                        }.padding(.horizontal, IslandChromeMetrics.labelInset).frame(height: IslandChromeMetrics.buttonSize).contentShape(Capsule())
                    }.buttonStyle(IslandUtilityButtonStyle()).accessibilityHint(state.text("返回列表，请求保持待确认", "Return to sessions; keep the request pending"))
                } else {
                    if state.attentionCount > 0 && !state.showsUsage {
                        Button { state.toggleAttention() } label: {
                            attentionIndicators()
                                .font(IslandChromeMetrics.font)
                                .padding(.horizontal, IslandChromeMetrics.labelInset).frame(height: IslandChromeMetrics.buttonSize).contentShape(Capsule())
                        }.buttonStyle(IslandUtilityButtonStyle()).accessibilityHint(state.text("筛选待处理会话", "Filter sessions needing attention"))
                            .accessibilityValue(state.attentionOnly ? state.text("已筛选", "Filtered") : state.text("全部会话", "All sessions"))
                    }
                    Button(action: state.togglePin) {
                        Image(systemName: state.presentation == .pinned ? "pin.fill" : "pin").font(IslandChromeMetrics.iconFont)
                            .frame(width: IslandChromeMetrics.buttonSize, height: IslandChromeMetrics.buttonSize).contentShape(Rectangle())
                    }.buttonStyle(IslandUtilityButtonStyle())
                        .accessibilityLabel(state.presentation == .pinned ? state.text("取消固定", "Unpin island")
                            : state.text("固定展开", "Pin island open"))
                }
                Button { state.collapse() } label: {
                    Image(systemName: "chevron.up").font(IslandChromeMetrics.iconFont).frame(width: IslandChromeMetrics.buttonSize, height: IslandChromeMetrics.buttonSize).contentShape(Rectangle())
                }.buttonStyle(IslandUtilityButtonStyle()).accessibilityHint(state.text("收起灵动岛", "Collapse island"))
            }.font(IslandChromeMetrics.font).foregroundStyle(IslandBoardStyle.muted)
                .frame(width: state.geometry.hasCamera ? state.headerSideWidth : nil)
                .frame(maxWidth: .infinity)
                .clipped()
        }.padding(.horizontal, IslandChromeMetrics.horizontalInset).font(IslandChromeMetrics.font).frame(width: state.surfaceWidth, height: state.headerHeight)
    }
    @ViewBuilder private var quotaSummary: some View {
        if state.usageProvider == .dsh {
            HStack(spacing: 6) {
                Text("DSH")
                Text(state.quota).monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
            }.font(IslandChromeMetrics.font).foregroundStyle(Color.islandInk(.white))
        } else {
            percentageSummary
        }
    }
    private var percentageSummary: some View {
        let title = Text(state.text("用量", "Usage")).fixedSize()
        let ring = IslandQuotaRing(remainingPercent: state.display?.remainingPercent).fixedSize()
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                ring
                title
                Text(state.quota).monospacedDigit().lineLimit(1)
            }.fixedSize(horizontal: true, vertical: false)
            HStack(spacing: 6) { ring; title }
            title
        }
        .font(IslandChromeMetrics.font)
        .foregroundStyle(Color.islandInk(.white))
    }
    private var compactQuotaPercent: some View {
        Text(state.quotaPercent).font(IslandChromeMetrics.font).monospacedDigit().foregroundStyle(Color.islandInk(.white))
            .lineLimit(1)
    }
    private var compactStatusColor: Color? {
        IslandBoardStyle.compactStatusColor(state.compactVisualState)
    }
    private var compactText: some View {
        Text(state.compactStatusText)
            .font(.system(size: IslandChromeMetrics.fontSize, weight: .semibold))
            .foregroundStyle(compactStatusColor ?? .white)
            .lineLimit(1)
    }
    private var compactAccessibilityValue: String {
        guard let track = state.compactMediaTrack else { return "" }
        return state.text("正在播放 \(track.title)", "Playing \(track.title)")
    }
    private var compact: some View {
        IslandSystemFeedbackContent(controls: state.systemControls,
            enabled: state.compact && state.showsSystemAdjustmentFeedback) { feedback in
            compactButton(feedback)
        }
    }
    private func compactButton(_ feedback: IslandSystemControls.Feedback?) -> some View {
        let layout = state.compactLayout
        return Button { state.preview() } label: {
            Group {
                if let feedback {
                    compactSystemLevel(feedback, layout: layout)
                } else if state.compactMediaTrack != nil || state.compactContentIsEmpty {
                    Color.clear.frame(maxWidth: .infinity)
                } else {
                    HStack(spacing: 0) {
                        HStack(spacing: IslandVibeLayout.compactTaskGap) {
                            IslandCompactActivitySymbol(state: state).layoutPriority(1)
                            if state.showsCompactText { compactText }
                        }.frame(width: layout.leading, alignment: .leading).clipped()
                        Color.clear.frame(width: layout.gap)
                        if state.showsCompactText {
                            compactQuotaPercent.frame(width: layout.trailing, alignment: .trailing).clipped()
                        }
                    }
                }
            }.padding(.horizontal, IslandVibeLayout.compactHorizontalInset).frame(height: state.geometry.bandHeight)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityHint(state.opensOnHover ? state.text("悬停或点击展开会话详情", "Hover or click to expand session details")
                : state.text("点击展开会话详情", "Click to expand session details"))
            .accessibilityLabel(feedback.map(systemLevelTitle) ?? state.compactAccessibilityLabel)
            .accessibilityValue(feedback.map(systemLevelValue) ?? compactAccessibilityValue)
            .help(state.usageHelp)
            .contextMenu { IslandQuickMenu(state: state) }
    }
    private func compactSystemLevel(_ feedback: IslandSystemControls.Feedback, layout: IslandCompactLayout) -> some View {
        HStack(spacing: 0) {
            systemLevelIcon(feedback)
                .frame(width: layout.leading, alignment: .leading)
            Color.clear.frame(width: layout.gap)
            systemLevelTrack(feedback, width: layout.trailing)
        }
        .foregroundStyle(Color.islandInk(.white))
        .frame(maxWidth: .infinity)
    }
    private func expandedSystemLevel(_ feedback: IslandSystemControls.Feedback) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                systemLevelIcon(feedback)
                systemLevelTrack(feedback, width: 62)
                Text(systemLevelValue(feedback)).font(.system(size: 11, weight: .medium)).monospacedDigit()
            }
            HStack(spacing: 6) {
                systemLevelIcon(feedback)
                systemLevelTrack(feedback, width: 34)
            }
            systemLevelTrack(feedback, width: 22)
        }
        .frame(height: IslandChromeMetrics.buttonSize)
        .foregroundStyle(Color.islandInk(.white))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(systemLevelTitle(feedback))
        .accessibilityValue(systemLevelValue(feedback))
    }
    private func systemLevelTitle(_ feedback: IslandSystemControls.Feedback) -> String {
        switch feedback.kind {
        case .volume: return state.text("输出音量", "Output volume")
        case .brightness: return state.text("屏幕亮度", "Display brightness")
        case .keyboardBacklight: return state.text("键盘背光", "Keyboard backlight")
        }
    }
    private func systemLevelValue(_ feedback: IslandSystemControls.Feedback) -> String {
        feedback.muted ? state.text("已静音", "Muted") : "\(Int((feedback.value * 100).rounded()))%"
    }
    private func systemLevelIcon(_ feedback: IslandSystemControls.Feedback) -> some View {
        let symbol: String
        switch feedback.kind {
        case .volume: symbol = feedback.muted || feedback.value == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill"
        case .brightness: symbol = "sun.max.fill"
        case .keyboardBacklight: symbol = "light.max"
        }
        return Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
    }
    private func systemLevelTrack(_ feedback: IslandSystemControls.Feedback, width: CGFloat) -> some View {
        Capsule().fill(.white.opacity(0.26))
            .overlay(alignment: .leading) {
                Capsule().fill(.white)
                    .frame(width: width * feedback.value)
                    .animation(state.reduceMotion ? nil : .easeOut(duration: 0.12), value: feedback.value)
            }
            .frame(width: width, height: 5)
    }
    private func attentionIndicators() -> some View {
        let confirmations = state.tasks.filter { IslandBoardState.needsAttention($0) }.count
        let otherAttention = state.tasks.filter {
            [.error, .unavailable].contains($0.renderState.visualState)
        }
        return HStack(spacing: 8) {
            if confirmations > 0 {
                HStack(spacing: 4) {
                    Text(state.text("待确认", "Confirm"))
                    Text("\(confirmations)").monospacedDigit()
                }.foregroundStyle(Color.islandInk(IslandBoardStyle.confirmationHighlight))
            }
            // Preserve separate failure/unavailable signals when confirmation coexists.
            if !otherAttention.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text("\(otherAttention.count)").monospacedDigit()
                }.foregroundStyle(Color.islandInk(IslandBoardStyle.attentionColor(for: otherAttention)))
            }
        }.fixedSize()
    }
    private func taskGroup(_ row: IslandTaskRow, layout: IslandTaskListLayout, residentTaskIDs: Set<Int>) -> some View {
        let task = row.task
        let height = layout.rowHeights[row.id] ?? IslandVibeLayout.rowHeight
        let resident = residentTaskIDs.contains(task.id)
        let origin = resident ? (layout.offset(for: .init(element: .task(task.id), inset: 0)) ?? 0) + row.headerHeight : 0
        let cardHeight = height - row.headerHeight
        let open = row.showsCard && layout.detailID == task.id
        return VStack(spacing: 0) {
            if let group = row.group {
                if resident {
                    IslandProjectHeader(state: state, group: group).frame(height: row.headerHeight)
                } else { Color.clear.frame(height: row.headerHeight) }
            }
            if row.showsCard && resident {
                IslandBoardTaskRow(progressEffect: state.display?.effect ?? .dropField, task: task,
                    selected: (state.detailID ?? state.focusedTask?.id) == task.id, detailOpen: open,
                    metadata: state.display?.sessionMetadata[task.id], english: state.english,
                    playback: state.playback && !state.compact && visibleElements.contains(.task(task.id))
                        && IslandBoardState.playsOrb(task),
                    effectVisible: state.display?.visible == true && state.display?.playbackEnabled == true
                        && !state.compact && visibleElements.contains(.task(task.id)) && task.playbackEnabled,
                    reduceMotion: state.reduceMotion,
                    subagentsVisible: state.playback && !state.compact && visibleElements.contains(.task(task.id)), cardWidth: state.rowWidth,
                    onArchive: { state.archiveTask(task.id) }) { state.select(task.id) }
                    .environment(\.islandPendingSince, state.attentionSince(for: task))
                    .onHover { inside in
                        if inside && !state.compact && !state.showsUsage { hoveredTaskID = task.id }
                        else if hoveredTaskID == task.id { hoveredTaskID = nil }
                    }
                    .onDisappear { if hoveredTaskID == task.id { hoveredTaskID = nil } }
                    .modifier(IslandTaskActions(state: state, task: task))
                    .modifier(IslandCardBottomFade(link: scrollLink, origin: origin, height: cardHeight))
            } else if row.showsCard { Color.clear.frame(height: cardHeight) }
            if open { Color.clear.frame(height: IslandVibeLayout.rowSpacing) }
            ZStack(alignment: .top) {
                if open && resident {
                    detailView(task)
                        .modifier(IslandCardBottomFade(link: scrollLink,
                            origin: origin + cardHeight + IslandVibeLayout.rowSpacing,
                            height: state.detailHeight))
                        .transaction { $0.animation = nil }
                        .transition(.modifier(active: IslandPageReveal(visibility: 0, travel: -3),
                                              identity: IslandPageReveal(visibility: 1, travel: -3)))
                }
            }
            .allowsHitTesting(open)
            .accessibilityHidden(!open)
            .frame(height: open ? layout.detailHeight : 0, alignment: .top)
            .clipped()
            .animation(state.playback && !state.showsUsage && resident
                ? .linear(duration: state.expansionSpeed.detailDuration) : nil, value: open)
        }.frame(height: height + (open ? layout.detailHeight + IslandVibeLayout.rowSpacing : 0))
    }
    private func detailView(_ task: CodexMultitaskRenderTask) -> some View {
        IslandTaskDetailView(data: state.detailData(for: task), metrics: state.detailMetrics(for: task), english: state.english,
            onClose: { state.dismissDetail() },
            onDisclosure: { state.toggleTraceDisclosure($0) })
    }
}

private struct IslandSystemFeedbackContent<Content: View>: View {
    @ObservedObject var controls: IslandSystemControls
    let enabled: Bool
    @ViewBuilder let content: (IslandSystemControls.Feedback?) -> Content

    var body: some View {
        content(enabled ? controls.feedback : nil)
    }
}
