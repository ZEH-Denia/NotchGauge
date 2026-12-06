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

@MainActor
final class AppUpdateController: ObservableObject {
    @Published private(set) var availability: AppUpdateAvailability
    @Published private(set) var canCheckForUpdates = false
    @Published private(set) var automaticallyChecksForUpdates = false

    private let standardUpdaterController:
        SPUStandardUpdaterController?
    private var canCheckObservation: NSKeyValueObservation?
    private var automaticChecksObservation: NSKeyValueObservation?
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
        controller.startUpdater()

        canCheckForUpdates = updater.canCheckForUpdates
        automaticallyChecksForUpdates =
            updater.automaticallyChecksForUpdates

        canCheckObservation = updater.observe(
            \.canCheckForUpdates,
            options: [.initial, .new]
        ) { [weak self] _, change in
            let value = change.newValue ?? false
            Task { @MainActor [weak self] in
                self?.canCheckForUpdates = value
            }
        }
        automaticChecksObservation = updater.observe(
            \.automaticallyChecksForUpdates,
            options: [.initial, .new]
        ) { [weak self] _, change in
            let value = change.newValue ?? false
            Task { @MainActor [weak self] in
                self?.automaticallyChecksForUpdates = value
            }
        }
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

    func setAutomaticallyChecksForUpdates(_ isEnabled: Bool) {
        guard
            availability == .available,
            let updater = standardUpdaterController?.updater
        else {
            return
        }
        updater.automaticallyChecksForUpdates = isEnabled
        automaticallyChecksForUpdates = isEnabled
    }
}
