import Foundation

public enum NotchGaugeWidgetConfiguration {
    public static let kind = "QuotaViewUsageWidget"
    public static let defaultAppGroupIdentifier =
        "group.com.zeh.notchgauge"
    public static let snapshotFileName = "QuotaViewWidgetSnapshot.json"
    public static let snapshotLifetime: TimeInterval = 15 * 60
    public static let minimumTimelineReloadInterval: TimeInterval = 5 * 60
}

public enum WidgetDataAvailability: String, Codable, Sendable {
    case available
    case unavailable
}

/// Interprets Codex app-server plan identifiers for quota presentation.
public enum OpenAIPlanDisplayName {
    public static func resolve(_ rawValue: String?) -> String? {
        guard let normalized = normalizedIdentifier(rawValue) else {
            return nil
        }
        if let tier = ProTier(identifier: normalized) {
            return tier.rawValue
        }
        switch normalized {
        case "free":
            return "Free"
        case "go":
            return "Go"
        case "plus":
            return "Plus"
        case "team", "self_serve_business_usage_based", "business":
            return "Business"
        case "enterprise_cbp_usage_based", "enterprise":
            return "Enterprise"
        case "edu", "education":
            return "Edu"
        case "api", "api_key":
            return "API Key"
        default:
            return nil
        }
    }

    public static func hasWeeklyOnlyQuota(_ rawValue: String?) -> Bool {
        normalizedIdentifier(rawValue).flatMap(ProTier.init(identifier:)) != nil
    }

    private static func normalizedIdentifier(_ rawValue: String?) -> String? {
        rawValue?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(with: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: "×", with: "x")
    }

    private enum ProTier: String {
        case pro100 = "Pro 100"
        case pro200 = "Pro 200"
        case pro500 = "Pro 500"

        init?(identifier: String) {
            switch identifier {
            // Widgets can read both raw Codex IDs and labels saved by older apps.
            case "prolite", "pro_lite", "pro_5x", "pro_10x", "pro100", "pro_100":
                self = .pro100
            case "pro", "pro_20x", "pro200", "pro_200":
                self = .pro200
            case "promax", "pro_max", "pro500", "pro_500":
                self = .pro500
            default:
                return nil
            }
        }
    }
}

public struct WidgetQuotaWindow: Codable, Equatable, Sendable {
    public let usedFraction: Double?
    public let remainingFraction: Double?
    public let resetsAt: Date?

    public init(
        usedFraction: Double?,
        remainingFraction: Double?,
        resetsAt: Date?
    ) {
        self.usedFraction = usedFraction
        self.remainingFraction = remainingFraction
        self.resetsAt = resetsAt
    }
}

public struct WidgetAuxiliaryMetric:
    Codable, Equatable, Sendable, Identifiable {
    public let id: String
    public let label: String
    public let formattedValue: String

    public init(
        id: String,
        label: String,
        formattedValue: String
    ) {
        self.id = id
        self.label = label
        self.formattedValue = formattedValue
    }
}

public enum WidgetAuxiliaryMetricIdentifier {
    public static let creditsBalance = "credits-balance"
    public static let todayTokens = "today-tokens"
    public static let lifetimeTokens = "lifetime-tokens"
}

public struct ProviderWidgetPayload:
    Codable, Equatable, Sendable {
    public let providerID: String
    public let displayName: String
    public let plan: String?
    public let primaryWindow: WidgetQuotaWindow?
    public let auxiliaryMetrics: [WidgetAuxiliaryMetric]
    public let availableResetCredits: Int?

    public init(
        providerID: String,
        displayName: String,
        plan: String?,
        primaryWindow: WidgetQuotaWindow?,
        auxiliaryMetrics: [WidgetAuxiliaryMetric],
        availableResetCredits: Int?
    ) {
        self.providerID = providerID
        self.displayName = displayName
        self.plan = plan
        self.primaryWindow = primaryWindow
        self.auxiliaryMetrics = Array(auxiliaryMetrics.prefix(3))
        self.availableResetCredits = availableResetCredits
    }
}

public struct NotchGaugeWidgetSnapshot:
    Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let generatedAt: Date
    public let expiresAt: Date
    public let updatedAt: Date?
    public let localeIdentifier: String
    public let availability: WidgetDataAvailability
    public let provider: ProviderWidgetPayload?

    public init(
        schemaVersion: Int = currentSchemaVersion,
        generatedAt: Date,
        expiresAt: Date,
        updatedAt: Date?,
        localeIdentifier: String,
        availability: WidgetDataAvailability,
        provider: ProviderWidgetPayload?
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.expiresAt = expiresAt
        self.updatedAt = updatedAt
        self.localeIdentifier = localeIdentifier
        self.availability = availability
        self.provider = provider
    }
}

public enum WidgetSnapshotCodecError:
    Error, Equatable, Sendable {
    case tooLarge
    case corrupt
    case unsupportedSchema(Int)
    case expired
    case invalidPayload
}

public struct WidgetSnapshotCodec: Sendable {
    public static let targetEncodedBytes = 16 * 1_024
    public static let hardMaximumEncodedBytes = 64 * 1_024

    public let maximumEncodedBytes: Int

    public init(
        maximumEncodedBytes: Int = hardMaximumEncodedBytes
    ) {
        self.maximumEncodedBytes = min(
            max(maximumEncodedBytes, 1),
            Self.hardMaximumEncodedBytes
        )
    }

    public func encode(
        _ snapshot: NotchGaugeWidgetSnapshot
    ) throws -> Data {
        try validate(snapshot, now: nil)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(snapshot)

        guard data.count <= maximumEncodedBytes else {
            throw WidgetSnapshotCodecError.tooLarge
        }
        return data
    }

    public func decode(
        _ data: Data,
        now: Date
    ) throws -> NotchGaugeWidgetSnapshot {
        guard data.count <= maximumEncodedBytes else {
            throw WidgetSnapshotCodecError.tooLarge
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        let snapshot: NotchGaugeWidgetSnapshot
        do {
            snapshot = try decoder.decode(
                NotchGaugeWidgetSnapshot.self,
                from: data
            )
        } catch {
            throw WidgetSnapshotCodecError.corrupt
        }

        try validate(snapshot, now: now)
        return snapshot
    }

    private func validate(
        _ snapshot: NotchGaugeWidgetSnapshot,
        now: Date?
    ) throws {
        guard snapshot.schemaVersion
                == NotchGaugeWidgetSnapshot.currentSchemaVersion
        else {
            throw WidgetSnapshotCodecError.unsupportedSchema(
                snapshot.schemaVersion
            )
        }
        guard snapshot.expiresAt > snapshot.generatedAt else {
            throw WidgetSnapshotCodecError.invalidPayload
        }
        if let now, snapshot.expiresAt <= now {
            throw WidgetSnapshotCodecError.expired
        }
        guard snapshot.localeIdentifier.utf8.count <= 64 else {
            throw WidgetSnapshotCodecError.invalidPayload
        }

        if snapshot.availability == .available,
           snapshot.provider == nil {
            throw WidgetSnapshotCodecError.invalidPayload
        }
        guard let provider = snapshot.provider else {
            return
        }
        guard !provider.providerID.isEmpty,
              provider.providerID.utf8.count <= 128,
              !provider.displayName.isEmpty,
              provider.displayName.utf8.count <= 128,
              provider.auxiliaryMetrics.count <= 3,
              provider.auxiliaryMetrics.allSatisfy({
                  !$0.id.isEmpty
                      && $0.id.utf8.count <= 64
                      && !$0.label.isEmpty
                      && $0.label.utf8.count <= 64
                      && $0.formattedValue.utf8.count <= 64
              }),
              provider.availableResetCredits.map({ $0 >= 0 }) ?? true
        else {
            throw WidgetSnapshotCodecError.invalidPayload
        }

        let fractions = [
            provider.primaryWindow?.usedFraction,
            provider.primaryWindow?.remainingFraction
        ].compactMap { $0 }
        guard fractions.allSatisfy({ (0...1).contains($0) }) else {
            throw WidgetSnapshotCodecError.invalidPayload
        }
    }
}

public struct WidgetSnapshotFileStore: Sendable {
    public let fileURL: URL
    public let codec: WidgetSnapshotCodec

    public init(
        containerURL: URL,
        codec: WidgetSnapshotCodec = WidgetSnapshotCodec()
    ) {
        self.fileURL = containerURL.appendingPathComponent(
            NotchGaugeWidgetConfiguration.snapshotFileName,
            isDirectory: false
        )
        self.codec = codec
    }

    public func write(
        _ snapshot: NotchGaugeWidgetSnapshot
    ) throws {
        let data = try codec.encode(snapshot)
        try data.write(to: fileURL, options: .atomic)
    }

    public func read(
        now: Date
    ) throws -> NotchGaugeWidgetSnapshot {
        let data = try Data(contentsOf: fileURL)
        return try codec.decode(data, now: now)
    }
}
