import Combine
import Foundation
import Security
import Sparkle

enum AppUpdateAvailability: Equatable {
    case available
    case debugBuild
    case notApplicationBundle
    case unexpectedBundleIdentifier
    case untrustedSignature
    case invalidConfiguration
}

struct AppUpdateEnvironment: Equatable {
    let isDebugBuild: Bool
    let isApplicationBundle: Bool
    let bundleIdentifier: String?
    let expectedBundleIdentifier: String
    let signingIdentity: String?
    let expectedSigningIdentity: String?
    let feedURLString: String?
    let publicEDKey: String?

    var availability: AppUpdateAvailability {
        if isDebugBuild {
            return .debugBuild
        }
        guard isApplicationBundle else {
            return .notApplicationBundle
        }
        guard bundleIdentifier == expectedBundleIdentifier else {
            return .unexpectedBundleIdentifier
        }
        guard
            let expectedSigningIdentity,
            !expectedSigningIdentity.isEmpty,
            signingIdentity == expectedSigningIdentity
        else {
            return .untrustedSignature
        }
        guard
            feedURLString == "https://github.com/ZEH-Denia/NotchGauge/releases/latest/download/appcast.xml",
            publicEDKey == "W/iYdVl35N232cNjS9xaZTC1tmOflTV3cbk9x8KBILI="
        else {
            return .invalidConfiguration
        }
        return .available
    }

    static func current(bundle: Bundle = .main) -> Self {
        #if DEBUG
        let isDebugBuild = true
        #else
        let isDebugBuild = false
        #endif

        let isDistribution = !isDebugBuild && bundle.bundleIdentifier == "com.zeh.notchgauge"
        let signedUpdates = bundle.object(forInfoDictionaryKey: "SURequireSignedFeed") as? Bool == true
            && bundle.object(forInfoDictionaryKey: "SUVerifyUpdateBeforeExtraction") as? Bool == true
        return Self(
            isDebugBuild: isDebugBuild,
            isApplicationBundle:
                bundle.bundleURL.pathExtension.lowercased() == "app",
            bundleIdentifier: bundle.bundleIdentifier,
            expectedBundleIdentifier: "com.zeh.notchgauge",
            signingIdentity: isDistribution ? signingIdentity(for: bundle.bundleURL) : nil,
            expectedSigningIdentity: bundle.object(
                forInfoDictionaryKey: "NotchGaugeUpdateSigningIdentity"
            ) as? String,
            feedURLString: bundle.object(
                forInfoDictionaryKey: "SUFeedURL"
            ) as? String,
            publicEDKey: signedUpdates ? bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String : nil
        )
    }

    private static func signingIdentity(
        for bundleURL: URL
    ) -> String? {
        var staticCode: SecStaticCode?
        let creationStatus = SecStaticCodeCreateWithPath(
            bundleURL as CFURL,
            SecCSFlags(),
            &staticCode
        )
        guard creationStatus == errSecSuccess, let staticCode,
              SecStaticCodeCheckValidity(staticCode, SecCSFlags(), nil) == errSecSuccess else {
            return nil
        }

        var signingInformation: CFDictionary?
        let informationStatus = SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &signingInformation
        )
        guard
            informationStatus == errSecSuccess,
            let information = signingInformation as? [String: Any]
        else {
            return nil
        }

        if let flags = information[kSecCodeInfoFlags as String] as? UInt32,
           SecCodeSignatureFlags(rawValue: flags).contains(.adhoc) {
            return "adhoc"
        }
        return information[kSecCodeInfoTeamIdentifier as String]
            as? String
    }
}

struct AppUpdateSchedule: Codable, Equatable {
    enum Frequency: String, Codable { case manual, launch, daily, weekly }

    var frequency: Frequency = .manual
    var minuteOfDay = 9 * 60
    var weekday = 2

    private static let key = "updates.schedule"

    static func load(from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: key),
              let schedule = try? JSONDecoder().decode(Self.self, from: data),
              (0..<1440).contains(schedule.minuteOfDay), (1...7).contains(schedule.weekday)
        else { return Self() }
        return schedule
    }

    func save(to defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    var time: Date {
        get {
            Calendar.current.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60,
                                  second: 0, of: Date()) ?? Date()
        }
        set {
            let calendar = Calendar.current
            minuteOfDay = calendar.component(.hour, from: newValue) * 60 + calendar.component(.minute, from: newValue)
        }
    }

    func nextCheck(after date: Date, calendar: Calendar = .current) -> Date? {
        guard frequency == .daily || frequency == .weekly else { return nil }
        var components = DateComponents(hour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0)
        if frequency == .weekly { components.weekday = weekday }
        return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime)
    }
}

@MainActor
final class AppUpdateController: ObservableObject {
    @Published private(set) var availability: AppUpdateAvailability
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var automaticallyInstallsUpdates = false
    @Published var schedule = AppUpdateSchedule.load(from: .standard) {
        didSet {
            guard schedule != oldValue, availability == .available else { return }
            schedule.save(to: .standard)
            scheduleNextCheck()
        }
    }

    private let standardUpdaterController:
        SPUStandardUpdaterController?
    private var canCheckObservation: NSKeyValueObservation?
    private var automaticInstallObservation: NSKeyValueObservation?
    private var clockObservation: AnyCancellable?
    private var checkTimer: Timer?
    private var hasStarted = false

    init(environment: AppUpdateEnvironment? = nil) {
        let resolvedEnvironment = environment ?? .current()
        let resolvedAvailability = resolvedEnvironment.availability
        availability = resolvedAvailability

        guard resolvedAvailability == .available else {
            standardUpdaterController = nil
            return
        }

        let controller = SPUStandardUpdaterController(
            startingUpdater: false,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        standardUpdaterController = controller
    }

    func start() {
        guard
            !hasStarted,
            availability == .available,
            let controller = standardUpdaterController
        else {
            return
        }
        hasStarted = true
        let updater = controller.updater
        _ = updater.clearFeedURLFromUserDefaults()
        // The selected local time replaces Sparkle's independent interval timer.
        if updater.automaticallyChecksForUpdates { updater.automaticallyChecksForUpdates = false }
        controller.startUpdater()

        canCheckForUpdates = updater.canCheckForUpdates
        automaticallyInstallsUpdates = updater.automaticallyDownloadsUpdates

        canCheckObservation = updater.observe(
            \.canCheckForUpdates,
            options: [.initial, .new]
        ) { [weak self] _, change in
            let value = change.newValue ?? false
            Task { @MainActor [weak self] in
                self?.canCheckForUpdates = value
            }
        }
        automaticInstallObservation = updater.observe(
            \.automaticallyDownloadsUpdates,
            options: [.initial, .new]
        ) { [weak self] _, change in
            let value = change.newValue ?? false
            Task { @MainActor [weak self] in
                self?.automaticallyInstallsUpdates = value
            }
        }
        clockObservation = NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemClockDidChange))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.scheduleNextCheck() }
        if schedule.frequency == .launch {
            checkInBackground()
        } else {
            scheduleNextCheck()
        }
    }

    private func scheduleNextCheck() {
        checkTimer?.invalidate()
        checkTimer = nil
        guard hasStarted, let date = schedule.nextCheck(after: Date()) else { return }
        let timer = Timer(fire: date, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkInBackground()
                self?.scheduleNextCheck()
            }
        }
        checkTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func checkInBackground() {
        guard let updater = standardUpdaterController?.updater, !updater.sessionInProgress else { return }
        updater.checkForUpdatesInBackground()
    }

    func checkForUpdates() {
        guard
            availability == .available,
            let updater = standardUpdaterController?.updater,
            updater.canCheckForUpdates
        else {
            return
        }
        updater.checkForUpdates()
    }

    func setAutomaticallyInstallsUpdates(_ isEnabled: Bool) {
        guard
            availability == .available,
            let updater = standardUpdaterController?.updater
        else {
            return
        }
        updater.automaticallyDownloadsUpdates = isEnabled
        automaticallyInstallsUpdates = updater.automaticallyDownloadsUpdates
    }
}
