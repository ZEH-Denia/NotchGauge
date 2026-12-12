import Combine
import Foundation
import NotchGaugeCore
import SwiftUI

@MainActor
final class CodexStatusStore: ObservableObject {
    @Published private(set) var islandUsage: IslandUsagePresentation = .loading
    @Published private(set) var snapshot: CurrentCodexPresentation?
    @Published private(set) var providerState: ProviderLoadState
    @Published private(set) var isRefreshing = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var operationAvailability:
        AccountOperationAvailability = .demoOnly

    @Published private(set) var proxyTestState: ProxyConnectionTestState = .idle
    private var proxyTestTask: Task<Void, Never>?
    private var proxyTestRevision: UInt64 = 0
    private var configurationRevision: UInt64 = 0
    private var proxyCancellable: AnyCancellable?
    private let proxyClientFactory: @Sendable (ProxyConfiguration) -> CodexAppServerClient
    private var coordinator: RefreshCoordinator
    private let providerID: ProviderID
    private let projector: CurrentCodexPresentationProjector
    private let diagnostics: UserDefaults
    private let demoExecutor: any QuotaActionExecutor
    private let widgetSnapshotWriter: NotchGaugeWidgetSnapshotWriter
    private weak var preferences: AppPreferences?
    private var pollingTask: Task<Void, Never>?
    private var isPolling = false
    private var retryDelay = Duration.seconds(10)
    private let sleepForPolling: @Sendable (Duration) async throws -> Void
    private var demandCancellable: AnyCancellable?
    private var widgetLocaleCancellable: AnyCancellable?
    lazy var resetController: CodexResetController = {
        let journalURL = CodexResetController.defaultJournalURL
        return CodexResetController(journalURL: journalURL, makeCoordinator: { [weak self] in
            let configuration = self?.preferences?.proxyConfiguration ?? .default
            let client = self?.proxyClientFactory(configuration) ?? CodexAppServerClient(proxyConfiguration: configuration)
            return CodexRateLimitResetCoordinator(client: client, journalURL: journalURL,
                isConsumptionAllowed: { [weak self] in self?.preferences?.resetCreditUsageDisabled == false })
        }, refresh: { [weak self] in await self?.refresh() }, preferences: preferences)
    }()

    init(
        provider: (any UsageProviderAdapter)? = nil,
        preferences: AppPreferences? = nil,
        diagnostics: UserDefaults = .standard,
        projector: CurrentCodexPresentationProjector =
            CurrentCodexPresentationProjector(),
        demoExecutor: any QuotaActionExecutor =
            DemoQuotaActionExecutor(),
        widgetSnapshotWriter: NotchGaugeWidgetSnapshotWriter? = nil,
        sleepForPolling: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        proxyClientFactory: @escaping @Sendable (ProxyConfiguration) -> CodexAppServerClient = {
            CodexAppServerClient(proxyConfiguration: $0)
        }
    ) {
        self.proxyClientFactory = proxyClientFactory
        self.sleepForPolling = sleepForPolling
        let provider = provider ?? Self.quotaProvider(
            client: proxyClientFactory(preferences?.proxyConfiguration ?? .default), preferences: preferences
        )
        let showsTokenUsage = preferences.map {
            $0.showDailyTokens
                || $0.showThirtyDayTokens
                || $0.showLifetimeTokens
                || $0.showTokenActivity
                || $0.showEstimatedCost
        } ?? true
        let plan = Self.makeDemandPlan(
            providerID: provider.descriptor.id,
            includesTokenUsage: showsTokenUsage
        )

        self.coordinator = RefreshCoordinator(
            provider: provider,
            demand: plan
        )
        self.providerID = provider.descriptor.id
        self.providerState = .idle(lastSnapshot: nil)
        self.diagnostics = diagnostics
        self.projector = projector
        self.demoExecutor = demoExecutor
        self.widgetSnapshotWriter =
            widgetSnapshotWriter ?? NotchGaugeWidgetSnapshotWriter()
        self.preferences = preferences

        if let preferences {
            proxyCancellable = preferences.$proxyConfiguration
                .removeDuplicates()
                .dropFirst()
                .receive(on: RunLoop.main)
                .sink { [weak self] configuration in
                    self?.replaceProxyConfiguration(configuration)
                }

            demandCancellable = Publishers.CombineLatest(
                Publishers.CombineLatest3(
                    preferences.$showDailyTokens,
                    preferences.$showThirtyDayTokens,
                    preferences.$showLifetimeTokens
                ),
                Publishers.CombineLatest(
                    preferences.$showTokenActivity,
                    preferences.$showEstimatedCost
                )
            )
            .map { metrics, charts in
                metrics.0 || metrics.1 || metrics.2
                    || charts.0 || charts.1
            }
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] includesTokenUsage in
                Task { @MainActor in
                    await self?.updateDemand(
                        includesTokenUsage: includesTokenUsage
                    )
                }
            }

            widgetLocaleCancellable = Publishers.CombineLatest3(
                preferences.$followsSystemLanguage,
                preferences.$customLanguage,
                preferences.$systemLocaleRevision
            )
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _, _, _ in
                self?.publishWidgetSnapshot()
            }
        }
    }

    var accessibilityStatus: String {
        if let errorMessage {
            return "NotchGauge：\(errorMessage)"
        }
        if let snapshot {
            if let remaining = snapshot.remainingPercent {
                return "Codex \(snapshot.availability.displayName)，剩余 \(remaining)%"
            }
            let copy = preferences?.copy ?? AppCopy(language: .simplifiedChinese)
            return "Codex \(copy.text("实时额度暂不可用", "Live quota unavailable"))"
        }
        return "NotchGauge 正在连接"
    }

    var hasCurrentCodexStatus: Bool {
        snapshot != nil && errorMessage == nil
    }

    var hasAvailableResetCredit: Bool {
        hasCurrentCodexStatus
            && snapshot?.canUseResetCredit == true
    }

    func start() {
        guard !isPolling else { return }
        isPolling = true
        schedulePoll(after: .zero, reason: .startup)
    }

    private func schedulePoll(after delay: Duration, reason: RefreshReason = .background) {
        guard isPolling else { return }
        pollingTask?.cancel()
        pollingTask = Task { [weak self] in
            guard let sleep = self?.sleepForPolling else { return }
            do { try await sleep(delay) } catch { return }
            guard !Task.isCancelled, let self else { return }
            pollingTask = nil
            await refresh(reason: reason, policy: .coalesce)
        }
    }

    private var shouldRetrySoon: Bool {
        switch islandUsage.state {
        case .stale(let error), .unavailable(let error):
            switch error {
            case .transient, .timedOut, .unavailable, .processExited: return true
            default: return false
            }
        case .loading, .current: return false
        }
    }

    func refresh(
        reason: RefreshReason = .manual,
        policy: RefreshReplacementPolicy = .replace
    ) async {
        // Manual refresh replaces the waiting poll.
        pollingTask?.cancel()
        pollingTask = nil
        let startedAt = ContinuousClock.now
        let revision = configurationRevision
        let coordinator = self.coordinator
        let previous = providerState.latestSnapshot
        providerState = .refreshing(previous: previous)
        if islandUsage.snapshot == nil { islandUsage = .loading }
        isRefreshing = true

        let outcome = await coordinator.requestRefresh(
            reason: reason,
            policy: policy
        )

        guard revision == configurationRevision else { return }
        switch outcome {
        case .applied(let result, _):
            guard let presentation =
                    projector.makePresentation(from: result)
            else {
                applyFailure(
                    .protocolViolation,
                    previous: previous
                )
                break
            }

            providerState = .available(result.snapshot)
            snapshot = presentation
            errorMessage = nil
            islandUsage = .init(snapshot: presentation, state: .current)
            recordSuccess(presentation)
            publishWidgetSnapshot()

        case .failed(let error, _):
            applyFailure(error, previous: previous)

        case .disabled:
            applyFailure(
                .unavailable,
                previous: previous
            )

        case .stopped:
            islandUsage = .init(snapshot: nil, state: .unavailable(.unavailable))
            snapshot = nil
            errorMessage = nil
            providerState = .idle(lastSnapshot: previous)

        case .discarded:
            break
        }

        let stillRefreshing = await coordinator.isRefreshing
        guard revision == configurationRevision else { return }
        isRefreshing = stillRefreshing
        if !isRefreshing,
           case .refreshing(let previous) = providerState {
            providerState = .idle(lastSnapshot: previous)
        }
        // Coalesced refresh callers can finish together. Arm one timer.
        if isPolling, !stillRefreshing, pollingTask == nil {
            if shouldRetrySoon {
                schedulePoll(after: retryDelay)
                retryDelay = min(retryDelay * 2, .seconds(60))
            } else {
                retryDelay = .seconds(10)
                // Only successful background polling slows down. Manual refresh and retry stay responsive.
                let period = Duration.seconds(preferences?.islandScene == .energy ? 120 : 60)
                let remaining = ContinuousClock.now.duration(to: startedAt + period)
                schedulePoll(after: remaining > .zero ? remaining : period)
            }
        }
    }

    private static func quotaProvider(client: CodexAppServerClient, preferences: AppPreferences?) -> CodexProviderAdapter {
        CodexProviderAdapter(client: client, needsAccountBinding: { @MainActor [weak preferences] in
            guard let preferences, preferences.codexActivityIslandEnabled, !preferences.codexIslandPrivacy else { return false }
            return IslandUsagePreferences.shared.needsSamples
        }, recoverDailyQuota: { @MainActor [weak preferences] in
            guard let preferences, preferences.codexActivityIslandEnabled, !preferences.codexIslandPrivacy else { return false }
            return IslandUsagePreferences.shared.forecastEnabled
        })
    }

    private func replaceProxyConfiguration(_ configuration: ProxyConfiguration) {
        resetController.cancelConfirmation()
        configurationRevision &+= 1
        let revision = configurationRevision
        // A changed connection cannot borrow a snapshot from the old provider.
        islandUsage = .loading
        cancelProxyTest()
        let oldCoordinator = coordinator
        let provider = Self.quotaProvider(client: proxyClientFactory(configuration), preferences: preferences)
        let includesUsage = preferences.map {
            $0.showDailyTokens || $0.showThirtyDayTokens || $0.showLifetimeTokens
                || $0.showTokenActivity || $0.showEstimatedCost
        } ?? true
        coordinator = RefreshCoordinator(provider: provider, demand: Self.makeDemandPlan(
            providerID: provider.descriptor.id, includesTokenUsage: includesUsage))
        Task { [weak self] in
            await oldCoordinator.stop()
            guard let self, self.configurationRevision == revision else { return }
            await self.refresh()
        }
    }

    func testProxyConnection(_ configuration: ProxyConfiguration) {
        cancelProxyTest()
        let validated: ProxyConfiguration
        do {
            validated = try configuration.validated()
        } catch {
            proxyTestState = .failed(.classify(error))
            return
        }
        let revision = proxyTestRevision
        let client = proxyClientFactory(validated)
        proxyTestState = .testing
        proxyTestTask = Task { [weak self, projector] in
            let result: ProxyConnectionTestState
            do {
                try Task.checkCancellation()
                let payload = try await client.fetchPayload(includeUsage: false)
                let quota = try CodexProviderAdapter.makeResult(payload: payload)
                guard projector.makePresentation(from: quota) != nil else {
                    throw ProviderError.protocolViolation
                }
                result = .success
            } catch {
                result = .failed(.classify(error))
            }
            await client.stop()
            guard !Task.isCancelled, let self,
                  self.proxyTestRevision == revision else { return }
            self.proxyTestState = result
            self.proxyTestTask = nil
        }
    }

    func cancelProxyTest() {
        proxyTestRevision &+= 1
        proxyTestTask?.cancel()
        proxyTestTask = nil
        proxyTestState = .idle
    }

    func performDemoReset() async -> Bool {
        guard operationAvailability == .demoOnly,
              hasAvailableResetCredit
        else {
            return false
        }

        let request = QuotaActionRequest(
            providerID: CodexDomainCatalog.providerID,
            windowID: CodexDomainCatalog.primaryRateWindowID
        )
        let result = await demoExecutor.execute(
            request,
            authorization: .demo
        )

        guard case .simulated(let receipt) = result else {
            return false
        }
        return receipt.isSimulation
    }

    func stop() async {
        resetController.cancelConfirmation()
        cancelProxyTest()
        configurationRevision &+= 1
        isPolling = false
        retryDelay = .seconds(10)
        pollingTask?.cancel()
        pollingTask = nil
        await coordinator.stop()
        islandUsage = .init(snapshot: nil, state: .unavailable(.unavailable))
        isRefreshing = false
    }

    private func applyFailure(
        _ error: ProviderError,
        previous: ProviderSnapshot?
    ) {
        providerState = .unavailable(
            previous: previous,
            error: error
        )
        islandUsage = islandUsage.failed(error)
        snapshot = nil
        errorMessage = error.localizedDescription
        recordFailure(error)
        publishWidgetSnapshot()
    }

    private func recordSuccess(
        _ snapshot: CurrentCodexPresentation
    ) {
        diagnostics.set(
            snapshot.lastUpdatedAt.timeIntervalSince1970,
            forKey: "diagnostics.lastSuccessAt"
        )
        diagnostics.set(
            snapshot.usedPercent,
            forKey: "diagnostics.lastUsedPercent"
        )
        diagnostics.set(
            snapshot.availability.rawValue,
            forKey: "diagnostics.lastAvailability"
        )
        diagnostics.removeObject(
            forKey: "diagnostics.lastError"
        )
        diagnostics.removeObject(
            forKey: "diagnostics.lastErrorAt"
        )
    }

    private func recordFailure(_ error: ProviderError) {
        diagnostics.set(error.islandDiagnosticCategory, forKey: "diagnostics.lastFailureCategory")
        diagnostics.set(Date().timeIntervalSince1970, forKey: "diagnostics.lastFailureAt")
        diagnostics.set(
            error.localizedDescription,
            forKey: "diagnostics.lastError"
        )
        diagnostics.set(
            Date().timeIntervalSince1970,
            forKey: "diagnostics.lastErrorAt"
        )
    }

    private func updateDemand(
        includesTokenUsage: Bool
    ) async {
        let plan = Self.makeDemandPlan(
            providerID: providerID,
            includesTokenUsage: includesTokenUsage
        )
        await coordinator.updateDemand(plan)
        await refresh(
            reason: .configurationChanged,
            policy: .replace
        )
    }

    private static func makeDemandPlan(
        providerID: ProviderID,
        includesTokenUsage: Bool
    ) -> ProviderDemandPlan {
        var panelCapabilities: ProviderCapabilities = [
            .rateWindows,
            .balances,
            .resetCredits
        ]
        if includesTokenUsage {
            panelCapabilities.formUnion([
                .currentUsage,
                .historicalUsage
            ])
        }

        let demandPlanner = DataDemandPlanner()
        let demands = [
            ConsumerDemand(
                consumer: .menuBar,
                providerID: providerID,
                capabilities: [.rateWindows],
                freshness: .interactive
            ),
            ConsumerDemand(
                consumer: .panel,
                providerID: providerID,
                capabilities: panelCapabilities,
                freshness: .interactive
            ),
            ConsumerDemand(
                consumer: .widget,
                providerID: providerID,
                capabilities: [
                    .rateWindows,
                    .balances,
                    .currentUsage,
                    .historicalUsage,
                    .resetCredits
                ],
                freshness: .background
            )
        ]

        return demandPlanner.plans(
            for: demands,
            enabledProviders: [providerID]
        )[providerID] ?? ProviderDemandPlan(
            providerID: providerID,
            capabilities: panelCapabilities,
            freshness: .interactive,
            consumers: [.menuBar, .panel, .widget]
        )
    }

    private func publishWidgetSnapshot() {
        if Bundle.main.bundleIdentifier == "com.quotaview.development073" { return }
        let localeIdentifier = preferences?.resolvedLanguage
            .localeIdentifier
            ?? AppPreferences.Language.systemResolved.localeIdentifier
        widgetSnapshotWriter.publish(
            presentation: snapshot,
            isAvailable: hasCurrentCodexStatus,
            localeIdentifier: localeIdentifier
        )
    }
}
