// swift-tools-version: 6.0

import PackageDescription
import Foundation

let environment = ProcessInfo.processInfo.environment
let usePrecompiledAssets = (environment["NOTCHGAUGE_PRECOMPILED_ASSETS"] ?? environment["QUOTAVIEW_PRECOMPILED_ASSETS"]) == "1"

let package = Package(
    name: "NotchGauge",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "NotchGaugeCore", targets: ["NotchGaugeCore"]),
        .library(
            name: "NotchGaugeWidgetContract",
            targets: ["NotchGaugeWidgetContract"]
        ),
        .library(
            name: "NotchGaugeFutureContracts",
            targets: ["NotchGaugeFutureContracts"]
        ),
        .executable(name: "NotchGauge", targets: ["NotchGauge"]),
        .executable(
            name: "NotchGaugeActivityHook",
            targets: ["NotchGaugeActivityHook"]
        ),
        .executable(name: "NotchGaugeProbe", targets: ["NotchGaugeProbe"])
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams", exact: "6.2.2"),
        .package(
            url: "https://github.com/sparkle-project/Sparkle",
            exact: "2.9.2"
        )
    ],
    targets: [
        .target(
            name: "NotchGaugeCore",
            path: "Sources/QuotaViewCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "NotchGaugeWidgetContract",
            path: "Sources/QuotaViewWidgetContract",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "NotchGaugeFutureContracts",
            dependencies: ["NotchGaugeCore"],
            path: "Sources/QuotaViewFutureContracts",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "NotchGauge",
            dependencies: [
                .product(name: "Yams", package: "Yams"),
                "NotchGaugeCore",
                "NotchGaugeWidgetContract",
                "NotchGaugeActivityHookSupport",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/QuotaView",
            resources: [
                .copy("Resources/CodexActivityRippleGlowShader.txt"),
                .copy("Resources/CodexActivityStateSmokeShader.txt"),
                .copy("Resources/CodexProviderIcon.png"),
                .copy("Resources/NotchGaugeAppIcon.png"),
                .process("Resources/AppTranslations.json"),
                usePrecompiledAssets ? .copy("Resources/ProviderIcons.xcassets") : .process("Resources/ProviderIcons.xcassets"),
                .copy("Resources/ProviderIconNotices.txt"),
                .copy("Resources/YamsNotices.txt"),
                usePrecompiledAssets ? .copy("Resources/SettingsIslandPreview.xcassets") : .process("Resources/SettingsIslandPreview.xcassets")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "NotchGaugeProbe",
            dependencies: ["NotchGaugeCore"],
            path: "Sources/QuotaViewProbe",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "NotchGaugeActivityHook",
            dependencies: ["NotchGaugeActivityHookSupport"],
            path: "Sources/QuotaViewActivityHook",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "NotchGaugeActivityHookSupport",
            path: "Sources/QuotaViewActivityHookSupport",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "NotchGaugeCoreTests",
            dependencies: [
                "NotchGaugeCore",
                "NotchGaugeWidgetContract",
                "NotchGaugeFutureContracts",
                "NotchGauge",
                "NotchGaugeActivityHookSupport"
            ],
            path: "Tests/QuotaViewCoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
