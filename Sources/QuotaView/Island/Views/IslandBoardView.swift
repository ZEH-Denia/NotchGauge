import AppKit
import SwiftUI
import QuotaViewCore

private struct IslandBoardTaskRow: View {
    @Environment(\.appLanguage) private var appLanguage
    let progressEffect: AppPreferences.CodexActivityProgressEffect
    let task: CodexMultitaskRenderTask
    let selected: Bool
    let metadata: IslandSessionMetadata?
    let english: Bool
    let playback: Bool
    let effectVisible: Bool
    let reduceMotion: Bool
    let subagentsVisible: Bool
    var cardWidth: CGFloat = 656
    let onArchive: () -> Void
    let action: () -> Void
    @State private var hovered = false
    var body: some View {
        Button(action: action) {
            IslandTaskCard(progressEffect: progressEffect, task: task, selected: selected, metadata: metadata, english: english,
                playback: playback, effectVisible: effectVisible, reduceMotion: reduceMotion,
                subagentsVisible: subagentsVisible, hovered: hovered, showsArchiveButton: true, cardWidth: cardWidth)
        }.buttonStyle(.plain)
            .overlay(alignment: Alignment(horizontal: .trailing, vertical: .islandTaskHeader)) {
                // Sibling hit target: archive must never also select/open the card.
                IslandTaskArchiveButton(english: english, showsArchiveIcon: hovered, provider: task.provider, action: onArchive)
                    .padding(.trailing, IslandVibeLayout.contentInset)
                    .alignmentGuide(.islandTaskHeader) { $0[VerticalAlignment.center] }
            }
            .accessibilityValue(selected ? AppCopy(language: appLanguage ?? (english ? .english : .simplifiedChinese)).text("详情已展开", "Details open") : "")
            .contentShape(IslandVibeLayout.rowShape)
            .onHover { hovered = $0 }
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
            else {
                VStack(spacing: 0) {
                    header
                    if state.showsUsage {
                        usageFlow
                    } else if let approval = state.approval {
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
                        if !state.tasksPrecedeMedia { taskMediaControls }
                        Group {
                            let layout = IslandTaskListLayout(taskIDs: state.visibleTasks.map(\.id),
                                detailID: state.inlineDetail?.id, detailHeight: state.detailHeight, rowHeights: state.rowHeights)
                            let residents = visibility.residentTaskIDs.union(
                                scrollLink.transitionResidents(layout: layout, viewport: state.listHeight))
                            ScrollView(.vertical) {
                                // A variable-height detail makes LazyVStack estimate offscreen rows
                                // incorrectly. Exact row slots keep rail/visibility geometry deterministic;
                                // viewport/nearby content stays mounted, with offscreen playback stopped.
                                VStack(spacing: IslandVibeLayout.rowSpacing) {
                                    ForEach(state.visibleTasks, id: \.id) { task in
                                        taskGroup(task, residentTaskIDs: residents).id(task.id)
                                    }
                                    if state.visibleTasks.isEmpty {
                                        Text(state.text("等待任务开始", "Waiting for tasks"))
                                            .font(.system(size: 12)).foregroundStyle(IslandBoardStyle.muted)
                                            .frame(maxWidth: .infinity).frame(height: IslandVibeLayout.rowHeight)
                                    }
                                }.padding(.leading, IslandVibeLayout.listInset)
                                    .padding(.trailing, state.taskListTrailingInset)
                                    .padding(.vertical, IslandVibeLayout.listVerticalInset)
                                    .background(IslandTaskScrollConfiguration(
                                        layout: layout,
                                        active: state.showsExpandedContent && state.display?.visible == true,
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
                        if state.tasksPrecedeMedia { taskMediaControls }
                        let hiddenMenuBarLayout = state.hiddenMenuBarLayout
                        if hiddenMenuBarLayout.height > 0 {
                            IslandHiddenMenuBarStrip(items: state.hiddenMenuBarItems, layout: hiddenMenuBarLayout,
                                copy: AppCopy(language: state.language)) { state.onOpenHiddenMenuBarItem?($0) }
                                .padding(.leading, IslandVibeLayout.listInset)
                                .padding(.trailing, state.taskListTrailingInset)
                        }
                        IslandChromeFooter {
                            HStack(spacing: 12) {
                                HStack(spacing: 5) {
                                    Text(state.text("\(state.visibleTasks.count) 个会话", "\(state.visibleTasks.count) sessions"))
                                    if state.showsScrollRail { Image(systemName: "arrow.up.arrow.down") }
                                }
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
                            Text(footerStatus).lineLimit(1).truncationMode(.tail)
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .trailing)
                                .accessibilityHint(footerStatus)
                            IslandUtilityActions(state: state)
                        }
                    }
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
        .environment(\.islandLiquidGlassEnabled, state.display?.islandMaterial != .classic)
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
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .environment(\.colorScheme, .dark)
        .modifier(IslandGlassAppearanceContext(appearance: state.display?.islandGlassAppearance ?? .dark,
            material: state.display?.islandMaterial ?? .liquidGlass))
        .transaction { $0.animation = nil }
        .accessibilityHidden(compactContent ? !state.compact : state.compact)
    }
    @ViewBuilder private var taskMediaControls: some View {
        if state.taskMediaControlsHeight > 0 {
            IslandMediaControls(copy: AppCopy(language: state.language), media: media)
                .padding(.horizontal, IslandVibeLayout.listInset)
        }
    }
    private var usageFlow: some View {
        ZStack(alignment: .top) {
            IslandUsageBento(snapshot: state.display?.usageSnapshot, usageState: state.display?.usageState ?? .loading, english: state.english,
                contentWidth: state.expandedWidth - IslandVibeLayout.listInset * 2,
                options: state.display?.usageOptions ?? .init(),
                privacy: state.display?.privacyMode == true,
                playbackEnabled: !state.compact && state.playback && !state.showsReset && !state.resetTransitionInFlight,
                hidesTicket: state.resetTransitionInFlight, onReset: state.openReset,
                utilities: IslandUtilityActions(state: state), maximumHeight: state.maximumPageHeight, onHeightChange: state.updateUsageHeight,
                claudeUsage: state.display?.claudeUsage, antigravityUsage: state.display?.antigravityUsage,
                agentQuotas: state.display?.agentQuotas ?? [:],
                media: state.display?.visible == true && !state.compact && !state.showsReset ? media : nil,
                onRetry: state.isRefreshingUsage ? nil : { Task { await state.refreshUsage() } },
                provider: $state.usageProvider)
                .frame(width: state.expandedWidth, height: min(state.usageHeight, state.maximumPageHeight), alignment: .top)
                .environment(\.islandGlassActive, !state.compact && !state.showsReset)
                .opacity(state.showsReset ? 0 : 1)
                .animation(state.reduceMotion ? nil : .easeOut(duration: 0.22), value: state.showsReset)
                .allowsHitTesting(!state.showsReset && !state.resetTransitionInFlight)
                .accessibilityHidden(state.showsReset)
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
                .animation(state.reduceMotion ? nil : .easeOut(duration: 0.24), value: state.showsReset)
                .allowsHitTesting(state.showsReset && !state.resetTransitionInFlight)
                .accessibilityHidden(!state.showsReset)
        }.frame(width: state.expandedWidth, height: min(max(state.usageHeight, state.resetHeight), state.maximumPageHeight), alignment: .top)
            .overlayPreferenceValue(IslandResetTicketAnchors.self) { anchors in
                GeometryReader { proxy in
                    // Keep the host mounted even while preferences are settling.
                    IslandResetTicketFlightView(serial: state.resetTransitionSerial, toReset: state.showsReset,
                        active: state.resetTransitionInFlight && !state.compact && state.display?.visible != false,
                        source: anchors[.usage].map { proxy[$0] } ?? .zero,
                        destination: anchors[.reset].map { proxy[$0] } ?? .zero,
                        reduceMotion: state.reduceMotion, provider: state.effectiveUsageProvider,
                        isEmpty: state.resetTicketIsEmpty, onStart: state.didStartResetTransition, onCompletion: state.finishResetTransition)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false).accessibilityHidden(true)
                    if let controller = state.resetController {
                        IslandResetDustOverlay(controller: controller,
                            cardRect: anchors[.reset].map { proxy[$0] } ?? .zero,
                            playbackEnabled: state.showsReset && !state.compact && state.playback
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
                    Button { state.showsReset ? state.closeReset() : state.closeUsage() } label: {
                        Label {
                            if !state.showsReset || feedback == nil {
                                Text(state.showsReset ? state.text("返回", "Back") : state.text("返回任务", "Tasks"))
                            }
                        } icon: { Image(systemName: "chevron.left").font(IslandChromeMetrics.iconFont) }
                            .font(IslandChromeMetrics.navigationFont).foregroundStyle(.white)
                            .padding(.horizontal, IslandChromeMetrics.labelInset).frame(height: IslandChromeMetrics.buttonSize).contentShape(Capsule())
                    }.buttonStyle(IslandUtilityButtonStyle())
                        .accessibilityLabel(state.showsReset ? state.text("返回", "Back") : state.text("返回任务", "Tasks"))
                    if !state.showsReset && feedback == nil {
                        Text(state.text("用量统计", "Usage")).font(IslandChromeMetrics.navigationFont).foregroundStyle(IslandBoardStyle.muted)
                    }
                } else if state.approval != nil {
                    Circle().fill(IslandBoardStyle.confirmationHighlight).frame(width: 4, height: 4)
                    if feedback == nil {
                        Text(state.text("待确认", "Pending request")).font(IslandChromeMetrics.font)
                            .foregroundStyle(IslandBoardStyle.confirmationHighlight)
                    }
                } else {
                    Button { state.openUsage() } label: {
                        quotaSummary.padding(.leading, IslandChromeMetrics.quotaRingLeadingInset)
                            .padding(.trailing, IslandChromeMetrics.labelInset)
                            .frame(height: IslandChromeMetrics.buttonSize).contentShape(Capsule())
                    }.buttonStyle(IslandUtilityButtonStyle())
                        .accessibilityLabel(state.text("查看用量统计", "View usage"))
                        .accessibilityValue(state.quota)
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
    private var quotaSummary: some View {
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
        .foregroundStyle(.white)
        .help(state.quota)
    }
    private var compactQuotaPercent: some View {
        Text(state.quotaPercent).font(IslandChromeMetrics.font).monospacedDigit().foregroundStyle(.white)
            .lineLimit(1).help(state.quotaPercent)
    }
    @ViewBuilder private var compactActivitySymbol: some View {
        compactOrb
    }
    private var compactOrb: some View {
        IslandSmallActivityOrb(visualState: state.focusedTask?.renderState.visualState ?? .standby,
            playback: state.playback && state.compact && state.focusedTask.map(IslandBoardState.playsOrb) == true)
            .frame(width: 30).accessibilityHidden(true)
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
    private var compactMediaLeading: some View {
        HStack(spacing: 7) {
            IslandMediaArtwork(artwork: media.artwork, size: 20)
            HStack(spacing: 4) {
                Capsule().fill(Color(red: 224 / 255, green: 69 / 255, blue: 123 / 255))
                    .overlay(alignment: .leading) {
                        if let remaining = state.display?.remainingPercent {
                            Capsule().fill(Color(red: 108 / 255, green: 86 / 255, blue: 200 / 255))
                                .frame(width: 14 * CGFloat(min(100, max(0, remaining))) / 100)
                        }
                    }
                    .frame(width: 14, height: 3.5)
                Text(state.quotaPercent).font(.system(size: 9.5, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(Color(red: 109 / 255, green: 91 / 255, blue: 209 / 255))
            }
        }
        .fixedSize()
    }
    private func compactMediaTrailing(_ track: IslandMediaTrack) -> some View {
        HStack(spacing: 9) {
            Text(state.compactStatusText)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(compactStatusColor ?? Color(red: 214 / 255, green: 208 / 255, blue: 218 / 255))
                .lineLimit(1)
            IslandCompactAudioResponse(
                target: state.compact && state.islandOnScreen ? track.audioTarget : nil,
                reduceMotion: state.reduceMotion
            )
        }
        .fixedSize()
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
        Button { state.preview() } label: {
            Group {
                if let feedback {
                    compactSystemLevel(feedback)
                } else if let track = state.compactMediaTrack {
                    HStack(spacing: 0) {
                        compactMediaLeading.frame(maxWidth: .infinity, alignment: .leading)
                        Color.clear.frame(width: state.geometry.hasCamera
                            ? state.geometry.cameraWidth + IslandVibeLayout.compactCameraClearance : 12)
                        compactMediaTrailing(track).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                } else if state.geometry.hasCamera {
                    HStack(spacing: 0) {
                        Group {
                            if state.showsCompactQuota {
                                compactQuotaPercent.frame(maxWidth: .infinity, alignment: .trailing)
                            } else {
                                HStack(spacing: 10) {
                                    compactActivitySymbol
                                    compactText.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }.frame(width: state.compactSideWidth).frame(maxWidth: .infinity).clipped()
                        Color.clear.frame(width: state.geometry.cameraWidth + IslandVibeLayout.compactCameraClearance)
                        Group {
                            if state.showsCompactQuota {
                                compactText.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            } else {
                                compactQuotaPercent
                            }
                        }.frame(width: state.compactSideWidth, alignment: .trailing)
                            .frame(maxWidth: .infinity, alignment: .trailing).clipped()
                    }
                } else if state.showsCompactQuota {
                    HStack(spacing: IslandVibeLayout.compactContentGap) {
                        compactQuotaPercent
                        compactText
                    }.frame(maxWidth: .infinity)
                } else {
                    IslandCompactContentLayout {
                        compactActivitySymbol
                        compactText
                        compactQuotaPercent
                    }
                }
            }.padding(.horizontal, IslandVibeLayout.compactHorizontalInset).frame(height: state.geometry.bandHeight)
                .contentShape(Rectangle())
                .animation(state.reduceMotion ? nil : .easeOut(duration: IslandSurfaceMotion.mediaFadeDuration),
                    value: state.compactMediaTrack != nil)
        }.buttonStyle(.plain)
            .accessibilityHint(state.opensOnHover ? state.text("悬停或点击展开会话详情", "Hover or click to expand session details")
                : state.text("点击展开会话详情", "Click to expand session details"))
            .accessibilityLabel(feedback.map(systemLevelTitle) ?? "\(state.compactStatusText), \(state.quotaPercent)")
            .accessibilityValue(feedback.map(systemLevelValue) ?? compactAccessibilityValue)
    }
    private func compactSystemLevel(_ feedback: IslandSystemControls.Feedback) -> some View {
        let hasCamera = state.geometry.hasCamera
        let sideWidth = state.compactSideWidth
        let barWidth = hasCamera ? min(sideWidth, 100) : min(88, max(0, state.compactWidth - 78))
        return HStack(spacing: 0) {
            systemLevelIcon(feedback)
                .frame(width: hasCamera ? sideWidth : nil, alignment: .leading)
            Color.clear.frame(width: hasCamera ? state.geometry.cameraWidth + IslandVibeLayout.compactCameraClearance : 10)
            systemLevelTrack(feedback, width: barWidth)
                .frame(width: hasCamera ? sideWidth : nil, alignment: .trailing)
        }
        .foregroundStyle(.white)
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
        .foregroundStyle(.white)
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
                }.foregroundStyle(IslandBoardStyle.confirmationHighlight)
            }
            // Preserve separate failure/unavailable signals when confirmation coexists.
            if !otherAttention.isEmpty {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.circle.fill")
                    Text("\(otherAttention.count)").monospacedDigit()
                }.foregroundStyle(IslandBoardStyle.attentionColor(for: otherAttention))
            }
        }.fixedSize()
    }
    private var footerStatus: String {
        state.tasks.isEmpty ? state.summary : state.statusCounts.map { "\($0.count) \($0.title)" }.joined(separator: " · ")
    }
    private func taskGroup(_ task: CodexMultitaskRenderTask, residentTaskIDs: Set<Int>) -> some View {
        let layout = IslandTaskListLayout(taskIDs: state.visibleTasks.map(\.id),
            detailID: state.inlineDetail?.id, detailHeight: state.detailHeight, rowHeights: state.rowHeights)
        let origin = layout.offset(for: .init(element: .task(task.id), inset: 0)) ?? 0
        return VStack(spacing: IslandVibeLayout.rowSpacing) {
            if residentTaskIDs.contains(task.id) {
                IslandBoardTaskRow(progressEffect: state.display?.effect ?? .dropField, task: task, selected: (state.detailID ?? state.focusedTask?.id) == task.id,
                    metadata: state.display?.sessionMetadata[task.id], english: state.english,
                    playback: state.playback && !state.compact && visibleElements.contains(.task(task.id))
                        && IslandBoardState.playsOrb(task),
                    effectVisible: state.display?.visible == true && state.display?.playbackEnabled == true
                        && !state.compact && visibleElements.contains(.task(task.id)) && task.playbackEnabled,
                    reduceMotion: state.reduceMotion,
                    subagentsVisible: state.playback && !state.compact && visibleElements.contains(.task(task.id)), cardWidth: state.rowWidth,
                    onArchive: { state.archiveTask(task.id) }) { state.select(task.id) }
                    .modifier(IslandCardBottomFade(link: scrollLink, origin: origin, height: state.rowHeight(task)))
            } else { Color.clear.frame(height: state.rowHeight(task)) }
            if state.inlineDetail?.id == task.id {
                if residentTaskIDs.contains(task.id) {
                    detailView(task)
                        .modifier(IslandCardBottomFade(link: scrollLink,
                            origin: origin + state.rowHeight(task) + IslandVibeLayout.rowSpacing,
                            height: state.detailHeight))
                }
                else { Color.clear.frame(height: state.detailHeight) }
            }
        }.frame(height: state.rowHeight(task) + (state.inlineDetail?.id == task.id ? state.detailHeight + IslandVibeLayout.rowSpacing : 0))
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
