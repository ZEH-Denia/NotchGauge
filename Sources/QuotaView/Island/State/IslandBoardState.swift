import AppKit
import Combine
import Observation
import SwiftUI
import NotchGaugeCore

/// Top bar, usage page and floating capsule share a single minute boundary.
@MainActor
@Observable
final class IslandFloatingUsageClock {
    private(set) var now = Date()

    func advance(to date: Date) {
        if Int(date.timeIntervalSince1970 / 60) != Int(now.timeIntervalSince1970 / 60) {
            now = date
        }
    }
}

// Native presentation: an independent presentation of the console's fixture adapter.
// Selection means inspecting a task, never inferred Codex window focus.
@MainActor
final class IslandBoardState: ObservableObject {
    @Published private(set) var display: CodexMultitaskDisplay?
    @Published var openingShortcut: String?
    @Published var scene: IslandScene = .personal
    var onSceneChange: ((IslandScene) -> Void)?
    @Published private(set) var detailID: Int?
    @Published var availableConversation: (source: IslandConversationTarget, target: IslandConversationTarget)?
    var selectedConversation: IslandConversationTarget? {
        guard !compact, !showsUsage, let detail else { return nil }
        return display?.taskDetails[detail.id]?.nativeConversation
    }
    let taskScrollLink = IslandTaskScrollLink()
    @Published private(set) var expandedTraceEntries: Set<UUID> = []
    private struct DetailMetricsKey: Equatable {
        let data: IslandTaskDetailData
        let english: Bool
        let language: AppPreferences.Language
        let expanded: Set<UUID>
    }
    // At most the normal and rail-adjusted widths; clocks and scrolling reuse
    // identical content metrics instead of repeatedly measuring source output.
    private var detailMetricsCache: [CGFloat: (DetailMetricsKey, IslandTaskDetailMetrics)] = [:]
    private struct ApprovalMetricsKey: Equatable {
        let request: IslandConfirmation
        let english: Bool
        let language: AppPreferences.Language
        let maximumViewportHeight: CGFloat
        let cardHeight: CGFloat
        let conversationURL: URL?
    }
    private var approvalMetricsCache: [CGFloat: (ApprovalMetricsKey, IslandApprovalMetrics)] = [:]
    @Published private var approvalDrafts: [UUID: IslandApprovalDraft] = [:]
    func approvalDraftBinding(for id: UUID) -> Binding<IslandApprovalDraft> {
        .init(get: { self.approvalDrafts[id] ?? .init() }, set: { value in
            guard value != (self.approvalDrafts[id] ?? .init()) else { return }
            self.claimManualPresentation()
            self.approvalDrafts[id] = value
            if let task = self.tasks.first(where: { self.detailData(for: $0).confirmation?.id == id }) {
                self.onClaimConfirmation?(task.id, id)
            }
        })
    }
    @Published private(set) var attentionOnly = false
    enum Presentation: Equatable { case resting, preview, pinned }
    @Published private(set) var presentation: Presentation = .resting {
        didSet { if presentation != oldValue { reconcileCompactSignals() } }
    }
    @Published private(set) var geometry = IslandNotchGeometry(frame: CGRect(x: 0, y: 0, width: 1400, height: 900))
    var reviewingCompletion: Bool { presentation != .resting && display?.state.allCompleted == true }
    @Published private(set) var reduceMotion = false
    var onChange: (() -> Void)?
    var onSelect: ((Int) -> Void)?
    var onArchive: ((Int) -> Void)?
    var onNextRequest: ((Int) -> Void)?
    var onRefreshUsage: (() async -> Void)?
    private var resetPhaseObservation: AnyCancellable?
    @Published private(set) var resetConfirming = false
    var resetController: CodexResetController? {
        didSet {
            guard resetController !== oldValue else { return }
            resetPhaseObservation = resetController?.$phase
                .map { phase in switch phase { case .confirming: return true; default: return false } }
                .removeDuplicates()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] confirming in
                    guard let self else { return }
                    self.resetConfirming = confirming
                    self.onChange?()
                }
            if resetController == nil { resetConfirming = false; onChange?() }
        }
    }
    var resetTicketIsEmpty: Bool {
        guard display?.privacyMode != true else { return false }
        let snapshot = effectiveUsageProvider == .claudeCode ? display?.claudeUsage?.presentation : display?.usageSnapshot
        return IslandResetPageData(snapshot: snapshot).creditAvailability == .empty
    }
    var showsResetConfirmationGlow: Bool {
        resetConfirming && showsUsage && showsReset && !compact
            && effectiveUsageProvider == .codex && display?.visible == true
    }
    var onOpenSettings: (() -> Void)?
    var onOpenHiddenMenuBarItem: ((IslandHiddenMenuBarItem) -> Void)?
    @Published private(set) var hiddenMenuBarItems: [IslandHiddenMenuBarItem] = []
    func updateHiddenMenuBarItems(_ owners: [SystemMenuBar.Owner]) {
        let previousHeight = hiddenMenuBarLayout.height
        hiddenMenuBarItems = owners.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .flatMap { owner -> [IslandHiddenMenuBarItem] in
                guard owner.itemCount > 0 else { return [] }
                let icon = owner.appIcon
                return (0..<owner.itemCount).map { IslandHiddenMenuBarItem(owner: owner, index: $0, icon: icon) }
            }
        if hiddenMenuBarLayout.height != previousHeight { onChange?() }
    }
    @Published private(set) var isRefreshingUsage = false
    func refreshUsage() async {
        guard !isRefreshingUsage, let onRefreshUsage else { return }
        isRefreshingUsage = true
        defer { isRefreshingUsage = false }
        await onRefreshUsage()
    }
    @Published private(set) var showsUsage = false
    @Published var usageTransitionActive = false
    var expansionSpeed: AppPreferences.IslandExpansionSpeed { display?.islandExpansionSpeed ?? .medium }
    let media = IslandMediaPlayback()
    let systemControls = IslandSystemControls()
    @Published private(set) var systemLevelFeedbackEnabled = true
    @Published private(set) var replacesSystemAdjustmentHUD = true
    var presentsLiveSystemContent: Bool { islandOnScreen && display?.visible == true && display?.privacyMode != true }
    var showsSystemAdjustmentFeedback: Bool { systemLevelFeedbackEnabled && presentsLiveSystemContent }
    var canReplaceSystemAdjustmentHUD: Bool { replacesSystemAdjustmentHUD && showsSystemAdjustmentFeedback }
    var verifyWindowOnScreen: (() -> Bool)?
    func canHandleSystemAdjustmentKey() -> Bool {
        canReplaceSystemAdjustmentHUD && verifyWindowOnScreen?() == true
    }
    func configureSystemFeedback(enabled: Bool, replacesAdjustmentHUD: Bool) {
        if systemLevelFeedbackEnabled != enabled { systemLevelFeedbackEnabled = enabled }
        if replacesSystemAdjustmentHUD != replacesAdjustmentHUD { replacesSystemAdjustmentHUD = replacesAdjustmentHUD }
    }
    @Published private(set) var islandOnScreen = false
    func setIslandOnScreen(_ visible: Bool) {
        if islandOnScreen != visible { islandOnScreen = visible }
    }
    @Published private(set) var usageHeight: CGFloat = 500
    @Published private(set) var showsReset = false
    /// Usage page source; Claude Code applies only while its usage exists.
    @Published var usageProvider: IslandAgentProvider = .codex
    var effectiveUsageProvider: IslandAgentProvider {
        if display?.agentQuotas[usageProvider] != nil { return usageProvider }
        if usageProvider == .antigravity, display?.antigravityUsage != nil { return .antigravity }
        return usageProvider == .claudeCode && display?.claudeUsage != nil ? .claudeCode : .codex
    }
    @Published private(set) var resetHeight: CGFloat = 434
    @Published private(set) var resetTransitionInFlight = false
    @Published private(set) var resetTransitionSerial: UInt64 = 0
    private var resetTransitionStartTimeout: DispatchWorkItem?
    var resetWidth: CGFloat { min(max(378, geometry.cameraWidth + 200), maximumExpandedWidth) }
    let floatingUsageClock = IslandFloatingUsageClock()
    var showsFloatingUsage: Bool {
        (display?.islandFloatingUsageEnabled == true || usageInsights.notice != nil)
            && display?.privacyMode != true
    }
    var availableIslandHeight: CGFloat { max(0, geometry.maximumExpandedHeight - (showsFloatingUsage ? 44 : 0)) }
    var maximumPageHeight: CGFloat { max(IslandChromeMetrics.footerHeight + 10, availableIslandHeight - headerHeight) }
    var expandedCanvasHeight: CGFloat {
        showsUsage ? headerHeight + min(max(usageHeight, resetHeight), maximumPageHeight) : expandedHeight
    }
    func updateResetHeight(_ value: CGFloat) {
        guard value.isFinite, value > 0 else { return }
        let height = ceil(value)
        guard abs(resetHeight - height) > 0.5 else { return }
        resetHeight = height
        if showsReset { onChange?() }
    }
    func openReset() {
        guard showsUsage, !showsReset, [.codex, .claudeCode].contains(effectiveUsageProvider) else { return }
        cancelAutomaticPreview(); showsReset = true; beginResetTransition()
    }
    func closeReset() {
        guard showsReset else { return }
        showsReset = false; beginResetTransition()
    }
    private func beginResetTransition() {
        resetTransitionStartTimeout?.cancel(); resetTransitionStartTimeout = nil
        resetTransitionSerial &+= 1
        resetTransitionInFlight = !reduceMotion && display?.playbackEnabled != false
        if resetTransitionInFlight {
            let serial = resetTransitionSerial
            // Only recover if no flight can start (for example a missing slot).
            // Once Core Animation starts, its completion owns the handoff.
            let timeout = DispatchWorkItem { [weak self] in self?.finishResetTransition(serial: serial) }
            resetTransitionStartTimeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: timeout)
        }
        onChange?()
    }
    func didStartResetTransition(serial: UInt64) {
        guard serial == resetTransitionSerial, resetTransitionInFlight else { return }
        resetTransitionStartTimeout?.cancel(); resetTransitionStartTimeout = nil
    }
    func finishResetTransition(serial: UInt64) {
        guard serial == resetTransitionSerial, resetTransitionInFlight else { return }
        resetTransitionStartTimeout?.cancel(); resetTransitionStartTimeout = nil
        resetTransitionInFlight = false
    }
    private func clearResetPresentation() {
        resetTransitionStartTimeout?.cancel(); resetTransitionStartTimeout = nil
        resetTransitionSerial &+= 1; resetTransitionInFlight = false; showsReset = false
    }
    func updateUsageHeight(_ value: CGFloat) {
        guard value.isFinite, value > 0 else { return }
        let height = ceil(value)
        guard abs(usageHeight - height) > 0.5 else { return }
        usageHeight = height
        if showsUsage { onChange?() }
    }
    func openUsage() {
        claimManualPresentation(); showsUsage = true
        if compact { presentation = .preview }
        onChange?()
    }
    func closeUsage() { clearResetPresentation(); showsUsage = false; onChange?() }
    func clearDrafts() { approvalDrafts.removeAll() }
    var onConfirmation: ((Int, UUID, IslandConfirmationDecision) -> Void)?
    var onClaimConfirmation: ((Int, UUID) -> Void)?
    var onDismissConfirmation: ((Int, UUID) -> Void)?
    var english: Bool { display?.english ?? false }
    var language: AppPreferences.Language { display?.language ?? (english ? .english : .simplifiedChinese) }
    var tasks: [CodexMultitaskRenderTask] { display?.state.tasks ?? [] }
    var memoryActivity: IslandMemoryActivity? { IslandMemoryActivity(snapshots: display?.backgroundMemorySnapshots ?? []) }
    static func needsAttention(_ task: CodexMultitaskRenderTask) -> Bool { task.hasPendingRequest || task.renderState.visualState == .awaitingConfirmation }
    static func isRunning(_ task: CodexMultitaskRenderTask) -> Bool {
        [.working, .thinking, .compactingContext].contains(task.renderState.visualState)
    }
    static func playsOrb(_ task: CodexMultitaskRenderTask) -> Bool {
        task.playbackEnabled && (isRunning(task) || task.renderState.visualState == .completed)
    }
    var attentionCount: Int { tasks.filter(Self.needsAttention).count }
    var runningCount: Int { tasks.filter(Self.isRunning).count }
    var completedCount: Int { tasks.filter { $0.renderState.visualState == .completed }.count }
    var statusCounts: [(state: CodexActivityVisualState, title: String, count: Int)] {
        CodexActivityVisualState.allCases.compactMap { visualState in
            let matching = tasks.filter { $0.renderState.visualState == visualState }
            guard let first = matching.first else { return nil }
            return (visualState, first.renderState.statusTitle, matching.count)
        }
    }
    var visibleTasks: [CodexMultitaskRenderTask] { organizedTasks }
    var detail: CodexMultitaskRenderTask? { guard let detailID else { return nil }; return visibleTasks.first { $0.id == detailID } }
    var approval: (task: CodexMultitaskRenderTask, request: IslandConfirmation)? {
        guard !showsUsage, let detail, let request = detailData(for: detail).confirmation else { return nil }
        return (detail, request)
    }
    var inlineDetail: CodexMultitaskRenderTask? { approval == nil ? detail : nil }
    var compact: Bool { presentation == .resting }
    @Published var expandedContentFadingOut = false
    var showsExpandedContent: Bool { !compact || expandedContentFadingOut }
    var playback: Bool { display?.visible == true && display?.playbackEnabled == true && !reduceMotion }
    // The list has a bounded viewport; 128 tasks do not create a 128-row window.
    var maximumExpandedWidth: CGFloat { geometry.maximumExpandedWidth }
    private var preferredExpandedWidth: Double {
        display?.expandedWidth ?? AppPreferences.IslandExpandedWidth.defaultValue
    }
    var compactMediaTrack: IslandMediaTrack? {
        guard display?.privacyMode != true, let track = media.track, track.playing == true else { return nil }
        return track
    }
    var compactContentIsEmpty: Bool {
        !hasCompactTask && compactMediaTrack == nil && compactSystemFeedback == nil
    }
    var compactSystemFeedback: IslandSystemControls.Feedback? {
        showsSystemAdjustmentFeedback ? systemControls.feedback : nil
    }
    var compactLayout: IslandCompactLayout {
        typealias Metrics = IslandVibeLayout
        if compactContentIsEmpty {
            return .init(gap: max(geometry.cameraWidth, 2 * (geometry.bandHeight - Metrics.compactHorizontalInset)),
                         leading: 0, trailing: 0)
        }
        let gap = geometry.hasCamera ? geometry.cameraWidth + Metrics.compactCameraClearance : 12
        let sideLimit = max(0, (geometry.maximumExpandedWidth - gap) / 2 - Metrics.compactHorizontalInset)
        let leading: CGFloat
        let trailing: CGFloat
        if compactSystemFeedback != nil {
            leading = 20
            trailing = 88
        } else if compactMediaTrack != nil {
            let fontSize = Metrics.compactMediaFontSize
            leading = Metrics.compactArtworkWidth
                + (hasCompactTask ? Metrics.compactOrbWidth : Metrics.compactWaveformWidth) + Metrics.compactMediaLeadingGap
                + (showsCompactText ? compactStatusWidth(fontSize: fontSize) + Metrics.compactMediaLeadingGap : 0)
            let amount = showsCompactText ? compactQuotaWidth(fontSize: fontSize, weight: .semibold)
                : Metrics.compactMediaPillWidth
            trailing = hasCompactTask ? Metrics.compactWaveformWidth + amount + Metrics.compactMediaTrailingGap
                : max(Metrics.compactWaveformWidth, amount)
        } else {
            let fontSize = IslandChromeMetrics.fontSize
            leading = Metrics.compactOrbWidth
                + (showsCompactText ? Metrics.compactTaskGap + compactStatusWidth(fontSize: fontSize) : 0)
            trailing = showsCompactText ? compactQuotaWidth(fontSize: fontSize, weight: .medium) : 0
        }
        return .init(gap: gap, leading: min(leading, sideLimit), trailing: min(trailing, sideLimit))
    }
    var compactWidth: CGFloat { compactLayout.width }
    // Both media hosts and the outer contour ask for these metrics. Retain only
    // the current pair, never a growing history of task strings.
    private var lastQuotaWidth: (size: CGFloat, weight: NSFont.Weight, width: CGFloat)?
    private var lastStatusWidth: (size: CGFloat, status: String, fallback: String, width: CGFloat)?
    private func compactQuotaWidth(fontSize: CGFloat, weight: NSFont.Weight) -> CGFloat {
        if let lastQuotaWidth, lastQuotaWidth.size == fontSize, lastQuotaWidth.weight == weight { return lastQuotaWidth.width }
        let measured = activitySingleLineWidth(text: "100%", font: .monospacedDigitSystemFont(ofSize: fontSize, weight: weight))
        let width = max(3 * fontSize, ceil(measured) + 1)
        lastQuotaWidth = (fontSize, weight, width)
        return width
    }
    private func compactStatusWidth(fontSize: CGFloat) -> CGFloat {
        let status = compactStatusText, fallback = compactDefaultStatusText
        if let lastStatusWidth, lastStatusWidth.size == fontSize, lastStatusWidth.status == status,
           lastStatusWidth.fallback == fallback { return lastStatusWidth.width }
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let measured = activitySingleLineWidth(text: status, font: font)
        let base = status == fallback ? measured : activitySingleLineWidth(text: fallback, font: font)
        let width = min(104, max(3 * fontSize, ceil(max(measured, base)) + 1))
        lastStatusWidth = (fontSize, status, fallback, width)
        return width
    }
    var expandedWidth: CGFloat {
        geometry.expandedWidth(preferred: preferredExpandedWidth)
    }
    var headerHeight: CGFloat { max(IslandVibeLayout.headerHeight, geometry.bandHeight) }
    var maximumApprovalViewportHeight: CGFloat {
        max(0, availableIslandHeight - headerHeight - IslandApprovalMetrics.fixedHeight)
    }
    var headerSideWidth: CGFloat { max(0, (surfaceWidth - IslandChromeMetrics.horizontalInset * 2 - geometry.cameraWidth - 16) / 2) }
    private struct CardGeometryKey: Hashable { let model: String; let effort: String; let width: CGFloat }
    private var cardGeometryCache: [CardGeometryKey: CGFloat] = [:]
    private func measuredCardHeight(_ metadata: IslandSessionMetadata?, width: CGFloat) -> CGFloat {
        guard let metadata else { return IslandVibeLayout.rowHeight }
        let key = CardGeometryKey(model: metadata.modelName, effort: metadata.reasoningEffort, width: width)
        if let height = cardGeometryCache[key] { return height + metadata.subagentRowHeight }
        if cardGeometryCache.count >= 256 { cardGeometryCache.removeAll() }
        // Cache static text geometry only. Live child membership changes the
        // group height without changing model/effort, even on the same card.
        let height = metadata.primaryContentHeight(width: width)
        cardGeometryCache[key] = height
        return height + metadata.subagentRowHeight
    }
    var taskListTrailingInset: CGFloat {
        showsScrollRail ? IslandVibeLayout.scrollingListTrailingInset : IslandVibeLayout.listInset
    }
    var rowWidth: CGFloat { expandedWidth - IslandVibeLayout.listInset - taskListTrailingInset }
    func rowHeight(_ task: CodexMultitaskRenderTask) -> CGFloat { measuredCardHeight(display?.sessionMetadata[task.id], width: rowWidth) }
    var rowHeights: [Int: CGFloat] { Dictionary(uniqueKeysWithValues: visibleTasks.map { ($0.id, rowHeight($0)) }) }
    var expandedSectionOrder: [IslandExpandedSection] { display?.expandedSectionOrder ?? IslandExpandedSection.allCases }

    func setExpandedSectionOrder(_ order: [IslandExpandedSection]) {
        guard var updated = display, updated.expandedSectionOrder != order else { return }
        if !compact && !showsUsage && approval == nil { taskScrollLink.prepareLayoutChange() }
        updated.expandedSectionOrder = order
        display = updated
        onChange?()
    }
    var taskMediaControlsHeight: CGFloat {
        guard showsExpandedContent, (!showsUsage || usageTransitionActive), approval == nil, display?.visible == true,
              compactMediaTrack != nil else { return 0 }
        return IslandMediaControls.height
    }
    private var taskContentAvailableHeight: CGFloat {
        availableIslandHeight - headerHeight - taskMediaControlsHeight - IslandVibeLayout.footerHeight
    }
    var hiddenMenuBarLayout: IslandHiddenMenuBarLayout { hiddenMenuBarLayout(width: rowWidth) }
    private func hiddenMenuBarLayout(width: CGFloat) -> IslandHiddenMenuBarLayout {
        let showsHiddenItems = showsExpandedContent && (!showsUsage || usageTransitionActive) && approval == nil
            && display?.visible == true && display?.privacyMode != true
        return IslandHiddenMenuBarLayout(count: showsHiddenItems ? hiddenMenuBarItems.count : 0,
            width: width, availableHeight: taskContentAvailableHeight - IslandVibeLayout.minimumTaskListViewportHeight)
    }
    private var taskListAvailableHeight: CGFloat { taskContentAvailableHeight - hiddenMenuBarLayout.height }
    func taskRowHeights(_ slots: [IslandTaskRow]) -> [Int: CGFloat] {
        // Resolve the rail once. Recomputing rowWidth inside every measurement
        // would regroup the entire board for every offscreen placeholder.
        let width = rowWidth
        return Dictionary(uniqueKeysWithValues: slots.map { row in
            (row.id, row.height(cardHeight: measuredCardHeight(display?.sessionMetadata[row.id], width: width)))
        })
    }
    var listHeight: CGFloat {
        let slots = taskRows
        let width = rowWidth
        let rows = slots.isEmpty ? IslandVibeLayout.rowPitch : slots.prefix(4).reduce(CGFloat.zero) { offset, row in
            offset + row.height(cardHeight: measuredCardHeight(display?.sessionMetadata[row.id], width: width)) + IslandVibeLayout.rowSpacing
        }
        let detail = inlineDetail == nil ? 0 : detailHeight + IslandVibeLayout.rowSpacing
        return min(rows + detail + IslandVibeLayout.listVerticalInset * 2 - IslandVibeLayout.rowSpacing,
            max(IslandVibeLayout.minimumTaskListViewportHeight, taskListAvailableHeight))
    }
    func detailData(for task: CodexMultitaskRenderTask) -> IslandTaskDetailData {
        var data = display?.taskDetails[task.id] ?? .init(entries: [], confirmation: nil, status: .unknown)
        data.nativeConversation = data.nativeConversation == availableConversation?.source ? availableConversation?.target : nil
        return data
    }
    private var unrailedDetailHeight: CGFloat {
        guard let detail = inlineDetail else { return 0 }
        return measuredDetail(for: detail, width: expandedWidth - IslandVibeLayout.listInset * 2).height
    }
    var showsScrollRail: Bool {
        guard approval == nil else { return false }
        let slots = taskRows
        if slots.count > 4 { return true }
        let width = expandedWidth - IslandVibeLayout.listInset * 2
        let rows = slots.reduce(CGFloat.zero) { offset, row in
            offset + row.height(cardHeight: measuredCardHeight(display?.sessionMetadata[row.id], width: width)) + IslandVibeLayout.rowSpacing
        }
        let detail = inlineDetail == nil ? 0 : unrailedDetailHeight + IslandVibeLayout.rowSpacing
        // Decide whether we need a rail at the full card width, before reserving its gutter.
        let unrailedListHeight = taskContentAvailableHeight - hiddenMenuBarLayout(width: width).height
        return rows + detail + IslandVibeLayout.listVerticalInset * 2 - IslandVibeLayout.rowSpacing > unrailedListHeight
    }
    func approvalMetrics(request: IslandConfirmation) -> IslandApprovalMetrics {
        let width = expandedWidth - IslandVibeLayout.listInset * 2
        let metrics = measuredApproval(request: request, width: width)
        return metrics.showsRail ? measuredApproval(request: request,
            width: expandedWidth - IslandVibeLayout.listInset - IslandVibeLayout.scrollingListTrailingInset) : metrics
    }
    private func measuredApproval(request: IslandConfirmation, width: CGFloat) -> IslandApprovalMetrics {
        let key = ApprovalMetricsKey(request: request, english: english, language: language, maximumViewportHeight: maximumApprovalViewportHeight, cardHeight: approval.flatMap { display?.sessionMetadata[$0.task.id] }?.taskGroupHeight(width: width) ?? IslandVibeLayout.rowHeight,
            conversationURL: approval.flatMap { detailData(for: $0.task).conversationURL })
        if let cached = approvalMetricsCache[width], cached.0 == key { return cached.1 }
        let result = IslandApprovalMetrics(request: request, width: width, english: english,
            maximumViewportHeight: key.maximumViewportHeight, cardHeight: key.cardHeight, language: language, conversationURL: key.conversationURL)
        if approvalMetricsCache[width] == nil && approvalMetricsCache.count >= 2 { approvalMetricsCache.removeAll() }
        approvalMetricsCache[width] = (key, result)
        return result
    }
    func detailMetrics(for task: CodexMultitaskRenderTask) -> IslandTaskDetailMetrics {
        measuredDetail(for: task, width: rowWidth)
    }
    private func measuredDetail(for task: CodexMultitaskRenderTask, width: CGFloat) -> IslandTaskDetailMetrics {
        let key = DetailMetricsKey(data: detailData(for: task), english: english, language: language, expanded: expandedTraceEntries)
        if let cached = detailMetricsCache[width], cached.0 == key { return cached.1 }
        let result = IslandTaskDetailMetrics(data: key.data, width: width, english: english, expandedEntries: key.expanded, language: language)
        if detailMetricsCache[width] == nil && detailMetricsCache.count >= 2 { detailMetricsCache.removeAll() }
        detailMetricsCache[width] = (key, result)
        return result
    }
    var detailHeight: CGFloat { inlineDetail.map { detailMetrics(for: $0).height } ?? 0 }
    var expandedHeight: CGFloat {
        if showsUsage { return headerHeight + min(showsReset ? resetHeight : usageHeight, maximumPageHeight) }
        if let approval { return headerHeight + approvalMetrics(request: approval.request).height }
        return headerHeight + taskMediaControlsHeight + listHeight + hiddenMenuBarLayout.height + IslandVibeLayout.footerHeight
    }
    var surfaceWidth: CGFloat { compact ? compactWidth : (showsReset ? resetWidth : expandedWidth) }
    var height: CGFloat { compact ? geometry.bandHeight : expandedHeight }
    var focusedTask: CodexMultitaskRenderTask? {
        let candidates = tasks
        let selected = candidates.first { $0.id == display?.state.selectedID } ?? candidates.first
        // Compact focus follows activity without changing the task or detail
        // the user selected in the expanded list.
        guard compact else { return selected }
        if let selected, Self.needsAttention(selected) { return selected }
        if let attention = candidates.first(where: Self.needsAttention) { return attention }
        if let completed = compactCompletionTask { return completed }
        if let selected, Self.isRunning(selected) { return selected }
        return candidates.first(where: Self.isRunning) ?? selected
    }
    var hasCompactTask: Bool {
        tasks.contains { Self.isRunning($0) || Self.needsAttention($0) }
    }
    private struct CompactCompletion: Equatable {
        let id: Int
        let identity: CodexActivityTaskIdentity?
    }
    @Published private var compactCompletion: CompactCompletion?
    private var compactCompletionTask: CodexMultitaskRenderTask? {
        guard let compactCompletion, runningCount > 0 else { return nil }
        return tasks.first {
            $0.id == compactCompletion.id && $0.renderState.taskIdentity == compactCompletion.identity
                && $0.renderState.visualState == .completed && !Self.needsAttention($0)
        }
    }
    private var completionFocusClose: DispatchWorkItem?
    private var completionFocusSerial: UInt64 = 0
    private func noteCompletion(_ task: CodexMultitaskRenderTask) {
        // A burst is one presentation, extended by each new completion. Never
        // queue one animation per task or replay completions from initial sync.
        cancelCompletionFocus()
        compactCompletion = CompactCompletion(id: task.id, identity: task.renderState.taskIdentity)
        reconcileCompactSignals()
    }
    private func cancelCompletionFocus() {
        completionFocusClose?.cancel(); completionFocusClose = nil
        completionFocusSerial &+= 1
    }
    private func reconcileCompactSignals() {
        guard display?.visible == true, !tasks.isEmpty else {
            cancelCompletionFocus()
            if compactCompletion != nil { compactCompletion = nil }
            return
        }
        // A new turn, removal, pending request, or the last running task ending
        // invalidates the receipt immediately, even while the island is open.
        if compactCompletion != nil && (compactCompletionTask == nil || attentionCount > 0) {
            cancelCompletionFocus(); compactCompletion = nil
        }
        guard compact else {
            // Time the completion hint while the compact island is visible.
            // Expanded/manual details keep their own selection and timing.
            cancelCompletionFocus()
            return
        }
        if compactCompletion != nil, completionFocusClose == nil {
            let serial = completionFocusSerial
            let work = DispatchWorkItem { [weak self] in
                guard let self, serial == completionFocusSerial else { return }
                completionFocusClose = nil; compactCompletion = nil
                onChange?()
            }
            completionFocusClose = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
        }
    }
    var showsCompactText: Bool {
        guard let display, display.visible, display.showsCompactText else { return false }
        return hasCompactTask
    }
    var compactAccessibilityLabel: String {
        showsCompactText ? "\(compactStatusText), \(quotaPercent)" : text("灵动岛", "Island")
    }
    var compactVisualState: CodexActivityVisualState {
        if attentionCount > 0 { return .awaitingConfirmation }
        return focusedTask?.renderState.visualState ?? .standby
    }
    var compactStatusText: String {
        if let task = focusedTask, let status = task.compactStatusTitle,
           attentionCount == 0 || Self.needsAttention(task) { return status }
        return compactDefaultStatusText
    }
    private var compactDefaultStatusText: String {
        switch compactVisualState {
        case .awaitingConfirmation: return text("待确认", "Confirm")
        case .working: return text("运行中", "Running")
        case .compactingContext: return text("整理中", "Compacting")
        case .disconnectedCodex: return text("未连接", "Disconnected")
        case let visualState: return CodexActivityCopy(language: language).statusTitle(for: visualState)
        }
    }
    func setGeometry(_ value: IslandNotchGeometry) { if geometry != value { geometry = value } }
    var opensOnHover: Bool { display?.islandOpenOnHover != false }
    func preview() { claimManualPresentation(); guard compact else { return }; presentation = .preview; onChange?() }
    func previewFromHover() { if opensOnHover { preview() } }
    private var automaticClose: DispatchWorkItem?
    private var automaticEvent: IslandPopupEvent?
    private var popupEvents = Set(IslandPopupEvent.allCases)
    private var snoozed = false
    private var deferredAttention = Set<Int>()
    private var waitingTasks: [Int: Date] = [:]
    private var waitingRequests: [UUID: Date] = [:]

    // A task may rotate through a queue. Start each clock when the live request
    // first appears, even if another request was being shown on that card.
    func attentionSince(for task: CodexMultitaskRenderTask) -> Date? {
        guard Self.needsAttention(task), display?.privacyMode != true else { return nil }
        if let id = display?.taskDetails[task.id]?.confirmation?.id, let date = waitingRequests[id] { return date }
        return waitingTasks[task.id]
    }

    private func trackAttention(previous: CodexMultitaskDisplay?, requestIDs: Set<UUID>, now: Date) -> Set<Int> {
        waitingRequests = waitingRequests.filter { requestIDs.contains($0.key) }
        for id in requestIDs where waitingRequests[id] == nil { waitingRequests[id] = now }
        var waiting: [Int: Date] = [:]
        var incoming = Set<Int>()
        for task in tasks where Self.needsAttention(task) {
            if let start = waitingTasks[task.id],
               let old = previous?.state.tasks.first(where: { $0.id == task.id }),
               old.renderState.taskIdentity == task.renderState.taskIdentity {
                waiting[task.id] = start
            } else {
                waiting[task.id] = now
                incoming.insert(task.id)
            }
        }
        waitingTasks = waiting
        deferredAttention.formIntersection(waiting.keys)
        return incoming
    }

    private func enablesPopup(_ event: IslandPopupEvent) -> Bool {
        display?.automaticPopupEnabled == true && display?.privacyMode != true && popupEvents.contains(event)
    }

    func setAttentionOptions(_ events: Set<IslandPopupEvent>, snoozed: Bool) {
        let resuming = self.snoozed && !snoozed
        self.snoozed = snoozed
        popupEvents = events
        if !enablesPopup(.request) { deferredAttention.removeAll() }
        if let automaticEvent, snoozed || !enablesPopup(automaticEvent) {
            if automaticEvent == .request && enablesPopup(.request) {
                deferredAttention.formUnion(waitingTasks.keys)
            }
            closeAutomaticPresentation()
            onChange?()
        }
        if snoozed || !events.contains(.completion) {
            cancelCompletionFocus()
            if compactCompletion != nil { compactCompletion = nil; onChange?() }
        }
        if resuming, let task = takeDeferredRequest() {
            let selection = showPendingRequest(task)
            if let selection, let onSelect { onSelect(selection) } else { onChange?() }
        }
    }

    private func takeDeferredRequest() -> CodexMultitaskRenderTask? {
        // An expiry during screen lock must wait for a fresh, visible snapshot.
        guard !snoozed, !deferredAttention.isEmpty, display?.visible == true else { return nil }
        defer { deferredAttention.removeAll() }
        guard enablesPopup(.request), compact else { return nil }
        return tasks.first { deferredAttention.contains($0.id) && Self.needsAttention($0) }
    }

    func performShortcut(_ action: IslandShortcutAction) {
        guard display?.visible == true, display?.privacyMode != true, verifyWindowOnScreen?() != false else { return }
        switch action {
        case .toggle:
            toggleCompact()
        case .usage:
            if !showsUsage { openUsage() }
        case .nextRequest:
            let pending = tasks.filter(Self.needsAttention)
            guard !pending.isEmpty, !showsReset else { return }
            let current = showsUsage ? nil : pending.firstIndex { $0.id == detailID }
            let next = pending[((current ?? -1) + 1) % pending.count]
            if showsUsage { showsUsage = false }
            if next.id != detailID {
                select(next.id)
            } else {
                claimManualPresentation()
                if current != nil, approval?.request.queueCount ?? 0 > 1 { onNextRequest?(next.id) }
                onChange?()
            }
        }
    }

    private(set) var automaticPreviewDeadline: Date?
    private func claimManualPresentation() {
        cancelAutomaticPreview(); automaticEvent = nil
    }
    private func cancelAutomaticPreview() {
        automaticClose?.cancel(); automaticClose = nil; automaticPreviewDeadline = nil
    }
    private func closeAutomaticPresentation() {
        guard automaticEvent != nil else { return }
        claimManualPresentation()
        if presentation == .preview && !showsUsage { presentation = .resting; detailID = nil }
    }

    private func showPendingRequest(_ task: CodexMultitaskRenderTask?) -> Int? {
        cancelAutomaticPreview()
        automaticEvent = .request
        presentation = .preview
        guard let task, display?.taskDetails[task.id]?.confirmation?.protocolRequest != nil else { return nil }
        detailID = task.id
        return task.id
    }

    private func showAutomaticPreview(_ event: IslandPopupEvent, at now: Date) {
        guard enablesPopup(event), !snoozed, !showsUsage,
            presentation == .resting || automaticEvent != nil else { return }
        cancelAutomaticPreview()
        automaticEvent = event
        presentation = .preview
        let duration = TimeInterval(AppPreferences.CodexActivityAutomaticPopupTiming.normalizedDuration(
            display?.automaticPopupDuration ?? AppPreferences.CodexActivityAutomaticPopupTiming.defaultDuration))
        automaticPreviewDeadline = now.addingTimeInterval(duration)
        let work = DispatchWorkItem { [weak self] in self?.finishAutomaticPreview(at: Date()) }
        automaticClose = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
    func finishAutomaticPreview(at now: Date) {
        guard let deadline = automaticPreviewDeadline, now >= deadline else { return }
        cancelAutomaticPreview()
        guard presentation == .preview else { return }
        collapse()
    }
    func endPreview() {
        guard opensOnHover, !showsReset, !resetTransitionInFlight, automaticPreviewDeadline == nil,
              attentionCount == 0 else { return }
        if presentation == .preview { collapse() }
    }
    func pin() { claimManualPresentation(); presentation = .pinned; onChange?() }
    func togglePin() {
        guard presentation == .pinned else { pin(); return }
        presentation = .preview
        onChange?()
    }
    func collapse() {
        // Explicit dismissal changes presentation only. Active requests and
        // their drafts remain available when the user opens the island again.
        claimManualPresentation()
        if !showsUsage && !compact {
            if let detailID { deferredAttention.remove(detailID) }
            else { deferredAttention.removeAll() }
        }
        clearResetPresentation(); showsUsage = false; presentation = .resting; detailID = nil; onChange?()
    }
    func dismissFromOutside() {
        guard presentation != .pinned else { return }
        collapse()
    }
    func text(_ zh: LocalizedCopy, _ en: LocalizedCopy) -> String { AppCopy(language: language).text(zh, en) }
    var summary: String {
        if tasks.isEmpty { return display?.connectionTitle.isEmpty == false ? display!.connectionTitle : text("暂无运行任务", "No running tasks") }
        if completedCount == tasks.count { return text("全部任务已完成", "All tasks completed") }
        return text("\(runningCount) 项运行中 · \(completedCount) 项完成", "\(runningCount) running · \(completedCount) done")
    }
    var totalTokens: String {
        guard let tokens = display?.totalTokens else { return "Token —" }
        return text("会话累计 ", "Session total ") + CodexActivityTokenUsageFormatter.string(for: tokens) + " tokens"
    }
    var quotaPercent: String {
        display?.remainingPercent.map { "\(min(100, max(0, $0)))%" } ?? "—"
    }
    func applyUsageSelection() {
        guard var value = display, !value.privacyMode else { return }
        usageProvider = usageInsights.selected
        usageInsights.projectSelection(into: &value, now: floatingUsageClock.now)
        if display != value { display = value }
    }

    var officialBalance: String? {
        guard usageProvider == .dsh, let display, !display.privacyMode,
              case let .current(report) = display.agentQuotas[.dsh] else { return nil }
        return report.balance
    }
    var quota: String {
        if let officialBalance { return officialBalance }
        if usageProvider == .dsh { return "—" }
        let countdown = AppCopy(language: language).quotaCountdown(until: display?.quotaResetsAt, now: floatingUsageClock.now)
        return quotaPercent + " · " + countdown
    }

    func update(_ incoming: CodexMultitaskDisplay, reduceMotion: Bool, now: Date = Date()) {
        var value = incoming
        value.state.tasks.removeAll { $0.completionExpired && !Self.needsAttention($0) }
        if value.state.tasks.isEmpty { value.state.allCompleted = false }
        synchronizeUsage(&value, now: now, snoozed: scene == .focus || IslandAttentionController.shared.isSnoozed(at: now))
        if !value.privacyMode {
            floatingUsageClock.advance(to: now)
        }
        let previous = display
        let wasCompact = display?.state.compact == true
        let previousApprovalID = approval?.task.id
        let previousRequestIDs = (previous?.activeRequestIDs ?? []).union(
            previous?.taskDetails.values.compactMap { $0.confirmation?.id } ?? [])
        var automaticSelection: Int?
        // Repeated source/clock snapshots must not invalidate both hosting trees.
        if display != value { display = value }
        // Changing this preference only dismisses content opened by an automatic event.
        // A manually opened request, usage page or pinned island keeps its presentation.
        if let automaticEvent, !enablesPopup(automaticEvent) { closeAutomaticPresentation() }
        let requestIDs = value.activeRequestIDs.union(value.taskDetails.values.compactMap { $0.confirmation?.id })
        let newRequestIDs = requestIDs.subtracting(previousRequestIDs)
        let newAttention = trackAttention(previous: previous, requestIDs: requestIDs, now: now)
        if !enablesPopup(.request) { deferredAttention.removeAll() }
        let drafts = approvalDrafts.filter { requestIDs.contains($0.key) }
        if drafts != approvalDrafts { approvalDrafts = drafts }
        if let previousApprovalID, value.taskDetails[previousApprovalID]?.confirmation == nil {
            detailID = nil
        }
        if !expandedTraceEntries.isEmpty {
            let sourceIDs = Set(value.taskDetails.values.flatMap { $0.entries.map(\.id) })
            let remaining = expandedTraceEntries.intersection(sourceIDs)
            if remaining != expandedTraceEntries { expandedTraceEntries = remaining }
        }
        if self.reduceMotion != reduceMotion { self.reduceMotion = reduceMotion }
        if reduceMotion || !value.playbackEnabled { finishResetTransition(serial: resetTransitionSerial) }
        if !value.visible { clearResetPresentation(); showsUsage = false }
        if !wasCompact && value.state.compact && presentation != .pinned {
            presentation = .resting; detailID = nil
        }
        // Initial sync and wake are baselines for short previews. A completion
        // burst extends one deadline without selecting a card or queuing popups.
        let observeEvents = previous?.visible == true && value.visible
            && previous?.privacyMode != true && !value.privacyMode
        let newCompletion = observeEvents ? tasks.first { task in
            guard task.renderState.visualState == .completed,
                  let old = previous?.state.tasks.first(where: { $0.id == task.id }) else { return false }
            return old.renderState.visualState != .completed
                || old.renderState.taskIdentity != task.renderState.taskIdentity
        } : nil
        if !value.visible {
            claimManualPresentation(); presentation = .resting; detailID = nil
        } else if let deferred = takeDeferredRequest() {
            automaticSelection = showPendingRequest(deferred)
        } else if attentionCount > 0 && enablesPopup(.request) {
            if previous?.privacyMode != true,
               !newAttention.isEmpty || !newRequestIDs.isEmpty {
                // A queued arrival keeps the current request and any draft in place.
                let changed = tasks.filter { task in
                    guard let request = value.taskDetails[task.id]?.confirmation else { return false }
                    return newRequestIDs.contains(request.id)
                        || request.queueCount > (previous?.taskDetails[task.id]?.confirmation?.queueCount ?? 0)
                }
                let typed = changed.first { value.taskDetails[$0.id]?.confirmation?.protocolRequest != nil }
                if snoozed {
                    deferredAttention.formUnion(newAttention)
                    deferredAttention.formUnion(changed.map(\.id))
                } else if !showsUsage, presentation != .pinned, !(previousApprovalID != nil && approval != nil),
                          typed != nil || compact || automaticEvent != nil {
                    automaticSelection = showPendingRequest(typed)
                }
            }
        } else {
            if automaticEvent == .request { closeAutomaticPresentation() }
            if newCompletion != nil && enablesPopup(.completion) {
                showAutomaticPreview(.completion, at: now)
            } else if observeEvents && enablesPopup(.newTask) && tasks.contains(where: { task in
                guard Self.isRunning(task), !Self.needsAttention(task) else { return false }
                guard let old = previous?.state.tasks.first(where: { $0.id == task.id }) else { return true }
                return old.renderState.taskIdentity != task.renderState.taskIdentity
                    || (!Self.isRunning(old) && !Self.needsAttention(old))
            }) {
                showAutomaticPreview(.newTask, at: now)
            }
        }
        if attentionOnly && attentionCount == 0 { attentionOnly = false }
        if let detailID, !visibleTasks.contains(where: { $0.id == detailID }) { self.detailID = nil }
        if let newCompletion, !snoozed, popupEvents.contains(.completion) { noteCompletion(newCompletion) }
        else { reconcileCompactSignals() }
        // Selection synchronously publishes the model in production. Avoid a
        // second layout pass before that selected model reaches the board.
        if let automaticSelection, let onSelect { onSelect(automaticSelection) }
        else { onChange?() }
    }
    func select(_ id: Int) {
        guard tasks.contains(where: { $0.id == id }) else { return }
        taskScrollLink.prepareLayoutChange()
        claimManualPresentation()
        if compact { presentation = .preview }
        detailID = detailID == id ? nil : id
        // Selection publishes the resulting model synchronously. Avoid laying out
        // the old selection first, then repeating layout for the new selection.
        if let onSelect { onSelect(id) } else { onChange?() }
    }
    func toggleAttention() {
        showsUsage = false
        guard attentionCount > 0 else { return }
        claimManualPresentation()
        attentionOnly.toggle(); if compact { presentation = .preview }
        if !visibleTasks.contains(where: { $0.id == detailID }) { detailID = nil }
        onChange?()
    }
    func toggleCompact() {
        if compact { preview() } else { collapse() }
    }
    func dismissDetail() { claimManualPresentation(); taskScrollLink.prepareLayoutChange(); detailID = nil; onChange?() }
    func archiveTask(_ id: Int) {
        onArchive?(id)
    }
    func toggleTraceDisclosure(_ id: UUID) {
        guard let detail = inlineDetail, detailData(for: detail).visibleEntries.contains(where: { $0.id == id }) else { return }
        taskScrollLink.prepareLayoutChange()
        if expandedTraceEntries.contains(id) { expandedTraceEntries.remove(id) } else { expandedTraceEntries.insert(id) }
        onChange?()
    }
    func escape() {
        if showsReset { closeReset() }
        else if showsUsage { closeUsage() }
        else if detailID != nil { dismissDetail() }
        else if attentionOnly { attentionOnly = false; onChange?() }
        else if !compact { toggleCompact() }
    }
}
