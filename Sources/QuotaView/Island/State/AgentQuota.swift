import Combine
import Foundation
import LocalAuthentication
import Security

extension IslandAgentProvider {
    var quotaSource: String? {
        switch self {
        case .dsh: "deepseek"
        case .magpie: "magpie"
        case .kimiCode: "kimi"
        case .openCode: "opencodego"
        case .geminiCLI: "gemini"
        case .copilotCLI: "copilot"
        case .cursor: "cursor"
        case .devinCLI, .devinDesktop: "devin"
        default: nil
        }
    }
    var quotaName: String {
        switch self {
        case .openCode: "OpenCode Go"
        case .dsh: "DeepSeek"
        case .devinDesktop, .devinCLI: "Devin"
        default: displayName
        }
    }
}

struct AgentQuotaReport: Equatable, Sendable {
    struct Window: Equatable, Sendable {
        let title: String
        let remaining: Int
        let resetsAt: Date?
    }
    struct Account: Equatable, Sendable {
        let name: String
        let windows: [Window]
        let balance: String?
    }
    let provider: String
    let windows: [Window]
    let balance: String?
    let updatedAt: Date
    let accounts: [Account]
    var quotaAccountKey: String? = nil

    init(provider: String, windows: [Window], balance: String?, updatedAt: Date, accounts: [Account] = []) {
        self.provider = provider
        self.windows = windows
        self.balance = balance
        self.updatedAt = updatedAt
        self.accounts = accounts
    }
}

enum AgentQuotaState: Equatable {
    case loading, unavailable, current(AgentQuotaReport), stale(AgentQuotaReport)
    var report: AgentQuotaReport? {
        switch self {
        case .current(let report), .stale(let report): return report
        case .loading, .unavailable: return nil
        }
    }
}

struct AgentQuotaRead: Sendable {
    let result: Result<AgentQuotaReport, Error>
    /// Process-local authentication binding. Never persisted or displayed.
    let account: Data?
}

private enum QuotaCredentials {
    static func query(_ source: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "QuotaView") + ".agent-quota",
         kSecAttrAccount as String: source]
    }
    static func read(_ source: String) throws -> Data {
        var query = query(source)
        query[kSecReturnData as String] = true
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return Data() }
        guard status == errSecSuccess, let data = value as? Data else { throw URLError(.userAuthenticationRequired) }
        return data
    }
    static func save(_ value: Data, source: String) -> Bool {
        let query = query(source)
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let fields = [kSecValueData as String: value]
        let status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var item = query
        item[kSecValueData as String] = value
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

@MainActor
final class AgentQuotaStore: ObservableObject {
    let preferences: AppPreferences
    let defaults: UserDefaults
    let island: IslandSession
    private var observation: AnyCancellable?
    private var timers: [IslandAgentProvider: Task<Void, Never>] = [:]
    private var generations: [IslandAgentProvider: UUID] = [:]
    enum ConnectionState: Equatable { case disabled, checking, ready, needsLogin, unavailable }
    @Published private(set) var connections: [IslandAgentProvider: ConnectionState] = [:]
    private var fetching: [IslandAgentProvider: Task<AgentQuotaRead, Never>] = [:]
    private var accounts: [IslandAgentProvider: Data] = [:]
    private let readQuota: @Sendable (IslandAgentProvider, Bool) async -> AgentQuotaRead
    init(preferences: AppPreferences, defaults: UserDefaults, island: IslandSession,
         read: @escaping @Sendable (IslandAgentProvider, Bool) async -> AgentQuotaRead = { provider, prompt in
            guard let source = provider.quotaSource else {
                return .init(result: .failure(URLError(.unsupportedURL)), account: nil)
            }
            let client = NativeQuotaClient(allowCredentialPrompt: prompt)
            var account: Data?
            let result: Result<AgentQuotaReport, Error>
            do {
                result = .success(try await client.fetch(provider, credentialData: QuotaCredentials.read(source),
                    verifiedAccount: { account = $0 }))
            } catch {
                result = .failure(error)
            }
            return .init(result: result, account: account)
         }) {
        self.preferences = preferences; self.defaults = defaults; self.island = island
        // Preserve the old DSH sub-switch once. Later DSH changes never affect Magpie.
        if defaults.object(forKey: "quota.read.magpie") == nil {
            let previous = defaults.object(forKey: "quota.show.magpie") as? Bool
            defaults.set(previous ?? (preferences.dshEnabled && defaults.bool(forKey: "quota.read.deepseek")),
                         forKey: "quota.read.magpie")
        }
        self.readQuota = read
    }
    func isEnabled(_ agent: IslandAgentProvider) -> Bool {
        guard let id = agent.quotaSource else { return false }
        return defaults.bool(forKey: "quota.read." + id)
    }
    func enable(_ enabled: Bool, for agent: IslandAgentProvider) {
        guard let id = agent.quotaSource else { return }
        objectWillChange.send()
        defaults.set(enabled, forKey: "quota.read." + id)
        reconcile(promptFor: enabled ? agent : nil)
    }

    /// Connecting is explicit consent to discover existing local login, but an
    /// earlier quota opt-out survives reconnects and application upgrades.
    func connect(_ provider: IslandAgentProvider) {
        guard let source = provider.quotaSource else { return }
        if defaults.object(forKey: "quota.read." + source) == nil {
            defaults.set(true, forKey: "quota.read." + source)
        }
        guard isEnabled(provider) else { return }
        retry(provider, allowCredentialPrompt: true)
    }

    func connectionState(_ provider: IslandAgentProvider) -> ConnectionState {
        guard isEnabled(provider) else { return .disabled }
        return connections[provider.isDevin ? .devinDesktop : provider] ?? .unavailable
    }

    func retry(_ provider: IslandAgentProvider, allowCredentialPrompt: Bool = false) {
        let target: IslandAgentProvider = provider.isDevin ? .devinDesktop : provider
        let keepSnapshot = accounts[target] != nil && isEnabled(target) && integrationActive(target)
            && !preferences.codexIslandPrivacy && observation != nil
        cancel(target, keepingSnapshot: keepSnapshot)
        reconcile(promptFor: allowCredentialPrompt ? target : nil)
    }

    var savedKimiRegion: String { defaults.string(forKey: "quota.kimi.region") ?? "china" }

    func save(_ value: String, organization: String, kimiRegion: String, for agent: IslandAgentProvider) -> Bool {
        guard let source = agent.quotaSource, value.utf8.count <= 12_000,
              organization.utf8.count <= 256 else { return false }
        let data = value.isEmpty ? Data() : (try? JSONEncoder().encode(["credential": value, "organization": organization, "kimiRegion": kimiRegion]))
        guard let data, QuotaCredentials.save(data, source: source) else { return false }
        if agent == .kimiCode {
            if value.isEmpty { defaults.removeObject(forKey: "quota.kimi.region") }
            else { defaults.set(kimiRegion, forKey: "quota.kimi.region") }
        }
        let target: IslandAgentProvider = agent.isDevin ? .devinDesktop : agent
        cancel(target); reconcile()
        return true
    }
    func start() {
        guard observation == nil else { return }
        observation = preferences.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in self?.reconcile() }
        reconcile()
    }
    func stop() {
        observation = nil
        for provider in Array(timers.keys) { cancel(provider) }
    }
    private func cancel(_ provider: IslandAgentProvider, keepingSnapshot: Bool = false) {
        timers.removeValue(forKey: provider)?.cancel()
        generations[provider] = nil
        fetching.removeValue(forKey: provider)?.cancel()
        if !keepingSnapshot {
            accounts[provider] = nil
            island.agentQuotas[provider] = nil
        }
        connections[provider] = nil
    }
    private func integrationActive(_ provider: IslandAgentProvider) -> Bool {
        switch provider {
        case .geminiCLI: preferences.geminiCLIEnabled
        case .copilotCLI: preferences.copilotCLIEnabled
        case .cursor: preferences.cursorEnabled
        case .dsh: preferences.dshEnabled
        case .magpie: true
        case .openCode: preferences.openCodeEnabled
        case .kimiCode: preferences.kimiCodeEnabled
        case .devinDesktop: preferences.devinDesktopEnabled || preferences.devinCLIEnabled
        default: false
        }
    }
    private func reconcile(promptFor: IslandAgentProvider? = nil) {
        guard observation != nil else { return }
        for provider in IslandAgentProvider.allCases where provider.quotaSource != nil && provider != .devinCLI {
            let active = isEnabled(provider) && integrationActive(provider) && !preferences.codexIslandPrivacy
            if !active {
                if timers[provider] != nil { cancel(provider) }
            } else if timers[provider] == nil {
                generations[provider] = UUID()
                if island.agentQuotas[provider]?.report == nil { island.agentQuotas[provider] = .loading }
                connections[provider] = .checking
                timers[provider] = Task { [weak self] in
                    var prompt = promptFor == provider || (provider.isDevin && promptFor?.isDevin == true)
                    while !Task.isCancelled {
                        await self?.refresh(provider, allowCredentialPrompt: prompt)
                        prompt = false
                        do { try await Task.sleep(for: .seconds(300)) } catch { return }
                    }
                }
            }
        }
    }
    func refresh(_ requested: IslandAgentProvider, allowCredentialPrompt: Bool = false) async {
        let provider: IslandAgentProvider = requested.isDevin ? .devinDesktop : requested
        guard let id = generations[provider], !preferences.codexIslandPrivacy else { return }
        if let inFlight = fetching[provider] {
            _ = await inFlight.value
            return
        }
        connections[provider] = .checking
        let read = Task.detached(priority: .utility) { [readQuota] in
            await readQuota(provider, allowCredentialPrompt)
        }
        fetching[provider] = read
        let result = await read.value
        guard generations[provider] == id else { return }
        fetching[provider] = nil
        guard isEnabled(provider), integrationActive(provider), !preferences.codexIslandPrivacy else {
            cancel(provider)
            return
        }
        switch result.result {
        case .success(var report):
            accounts[provider] = result.account
            // NativeQuotaClient already returned a process-salted HMAC after checking the login.
            if !report.windows.isEmpty { report.quotaAccountKey = result.account?.base64EncodedString() }
            island.agentQuotas[provider] = .current(report)
            connections[provider] = .ready
        case .failure(let error):
            let code = (error as? NativeQuotaClient.HTTPStatus)?.code
            let urlError = (error as? URLError)?.code
            let needsLogin = urlError == .userAuthenticationRequired || code == 401 || code == 403
            let isTransient = code.map { (500...599).contains($0) || $0 == 429 } ?? false
                || [.notConnectedToInternet, .timedOut, .networkConnectionLost, .cannotConnectToHost,
                    .cannotFindHost, .dnsLookupFailed, .dataNotAllowed].contains(urlError)
            if !needsLogin, isTransient, let account = result.account, accounts[provider] == account,
               let last = island.agentQuotas[provider]?.report {
                island.agentQuotas[provider] = .stale(last)
            } else {
                accounts[provider] = nil
                island.agentQuotas[provider] = .unavailable
            }
            connections[provider] = needsLogin ? .needsLogin : .unavailable
        }
    }
}
