// swift-tools-version: 6.0

import PackageDescription
import Foundation

let usePrecompiledAssets = ProcessInfo.processInfo.environment["QUOTAVIEW_PRECOMPILED_ASSETS"] == "1"

let package = Package(
    name: "QuotaView",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "QuotaViewCore", targets: ["QuotaViewCore"]),
        .library(
            name: "QuotaViewWidgetContract",
            targets: ["QuotaViewWidgetContract"]
        ),
        .library(
            name: "QuotaViewFutureContracts",
            targets: ["QuotaViewFutureContracts"]
        ),
        .executable(name: "QuotaView", targets: ["QuotaView"]),
        .executable(
            name: "QuotaViewActivityHook",
            targets: ["QuotaViewActivityHook"]
        ),
        .executable(name: "QuotaViewProbe", targets: ["QuotaViewProbe"])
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
            name: "QuotaViewCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "QuotaViewWidgetContract",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "QuotaViewFutureContracts",
            dependencies: ["QuotaViewCore"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "QuotaView",
            dependencies: [
                .product(name: "Yams", package: "Yams"),
                "QuotaViewCore",
                "QuotaViewWidgetContract",
                "QuotaViewActivityHookSupport",
                .product(name: "Sparkle", package: "Sparkle")
            ],
            resources: [
                .copy("Resources/CodexActivityRippleGlowShader.txt"),
                .copy("Resources/CodexActivityStateSmokeShader.txt"),
                .copy("Resources/CodexProviderIcon.png"),
                .copy("Resources/QuotaViewAppIcon.png"),
                .process("Resources/AppTranslations.json"),
                .copy("Resources/CodexAgentAvatars"),
                usePrecompiledAssets ? .copy("Resources/ProviderIcons.xcassets") : .process("Resources/ProviderIcons.xcassets"),
                .copy("Resources/ProviderIconNotices.txt"),
                .copy("Resources/YamsNotices.txt"),
                usePrecompiledAssets ? .copy("Resources/SettingsIslandPreview.xcassets") : .process("Resources/SettingsIslandPreview.xcassets")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "QuotaViewProbe",
            dependencies: ["QuotaViewCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "QuotaViewActivityHook",
            dependencies: ["QuotaViewActivityHookSupport"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "QuotaViewActivityHookSupport",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "QuotaViewCoreTests",
            dependencies: [
                "QuotaViewCore",
                "QuotaViewWidgetContract",
                "QuotaViewFutureContracts",
                "QuotaView",
                "QuotaViewActivityHookSupport"
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
