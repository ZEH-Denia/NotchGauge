import Combine
import Foundation

extension Notification.Name {
    static let openAgentIntegrationSettings = Notification.Name("NotchGauge.openAgentIntegrationSettings")
}

@MainActor
final class IslandUsagePreferences: ObservableObject {
    enum Source: String, CaseIterable {
        case fixed, active, lowest, rotate

        func title(_ copy: AppCopy) -> String {
            switch self {
            case .fixed: return copy.text("固定来源", "Fixed source")
            case .active: return copy.text("跟随活跃任务", "Follow active task")
            case .lowest: return copy.text("剩余额度最低", "Lowest remaining")
            case .rotate: return copy.text("轮播", "Rotate")
            }
        }
    }

    private enum Key {
        static let source = "island.usage.source"
        static let fixed = "island.usage.fixedProvider"
        static let forecast = "island.usage.forecast"
        static let alerts = "island.usage.alerts"
        static let threshold = "island.usage.threshold"
    }

    static let shared = IslandUsagePreferences()
    static let providers = IslandAgentProvider.allCases.filter { $0 != .devinCLI }
    static let thresholds = [5, 10, 15, 20, 25, 30, 40, 50]

    private let defaults: UserDefaults
    @Published var source: Source {
        didSet { defaults.set(source.rawValue, forKey: Key.source) }
    }
    @Published var fixedProvider: IslandAgentProvider {
        didSet { defaults.set(fixedProvider.rawValue, forKey: Key.fixed) }
    }
    @Published var forecastEnabled: Bool {
        didSet { defaults.set(forecastEnabled, forKey: Key.forecast) }
    }
    @Published var alertsEnabled: Bool {
        didSet { defaults.set(alertsEnabled, forKey: Key.alerts) }
    }
    @Published var threshold: Int {
        didSet { defaults.set(threshold, forKey: Key.threshold) }
    }

    var needsSamples: Bool { forecastEnabled || alertsEnabled }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        source = defaults.string(forKey: Key.source).flatMap(Source.init(rawValue:)) ?? .fixed
        let fixed = defaults.string(forKey: Key.fixed).flatMap(IslandAgentProvider.init(rawValue:)) ?? .codex
        fixedProvider = fixed.isDevin ? .devinDesktop : fixed
        forecastEnabled = defaults.object(forKey: Key.forecast) as? Bool ?? true
        alertsEnabled = defaults.bool(forKey: Key.alerts)
        let saved = defaults.integer(forKey: Key.threshold)
        threshold = Self.thresholds.contains(saved) ? saved : 15
    }

    func restoreDefaults() {
        source = .fixed
        fixedProvider = .codex
        forecastEnabled = true
        alertsEnabled = false
        threshold = 15
    }
}
