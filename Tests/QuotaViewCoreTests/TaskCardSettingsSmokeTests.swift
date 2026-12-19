import Foundation
import XCTest
import NotchGaugeCore
@testable import NotchGauge

final class TaskCardSettingsSmokeTests: XCTestCase {
    @MainActor func testDefaultsAndIndependentPersistence() throws {
        let suite = "QuotaView.CardSettingsSmoke." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(IslandTaskCardOptions(preferences: preferences), IslandTaskCardOptions())
        preferences.cardShowsTokens = false
        preferences.cardShowsModel = false
        let restored = IslandTaskCardOptions(preferences: AppPreferences(defaults: defaults))
        XCTAssertTrue(restored.outputRate)
        XCTAssertTrue(restored.duration)
        XCTAssertFalse(restored.tokens)
        XCTAssertFalse(restored.model)
        XCTAssertTrue(IslandSettingsPage.allCases.contains(.cards))
    }

    @MainActor func testCardOptionsProjectWithoutLosingTaskData() throws {
        let model = IslandLiveStore(), now = Date()
        let session = "card-settings", turn = "turn"
        model.receiveLegacy(.init(event: .userPromptSubmit, sessionHash: session, turnHash: turn,
            occurredAt: now.addingTimeInterval(-120)))
        let metadata = try JSONSerialization.data(withJSONObject: ["type": "metadata",
            "model": String(repeating: "long-model-", count: 12), "effort": "high"])
        model.receiveLocalContent(.init(publicSessionHash: session, turnHash: turn, data: metadata, occurredAt: now))
        let sample = try XCTUnwrap(CodexOutputRateSample(outputTokens: 300, startedAt: now.addingTimeInterval(-5), endedAt: now))
        model.receiveOutputRate(session: session, turn: turn, latest: sample, average: sample)
        model.receiveToken(.init(sessionHash: session, turnHash: turn, cumulativeTotalTokens: 1234, lastReportedTotalTokens: 1234))
        for bits in 0..<16 {
            var options = IslandTaskCardOptions()
            options.outputRate = bits & 1 != 0
            options.tokens = bits & 2 != 0
            options.duration = bits & 4 != 0
            options.model = bits & 8 != 0
            let display = model.display(english: true, remaining: nil, enabled: true, privacy: false, at: now, cardOptions: options)
            let card = try XCTUnwrap(display.state.tasks.first)
            let metadata = try XCTUnwrap(display.sessionMetadata[card.id])
            XCTAssertEqual(card.cardOptions, options)
            XCTAssertEqual(card.outputRate != nil, options.outputRate)
            XCTAssertEqual(card.renderState.tokenUsageTitle != nil, options.tokens)
            XCTAssertEqual(metadata.elapsedSeconds != nil, options.duration)
            XCTAssertEqual(!metadata.modelTitle.isEmpty, options.model)
            XCTAssertEqual(metadata.usesExtraLine, options.model)
            if !options.model { XCTAssertEqual(metadata.primaryContentHeight(width: 656), IslandVibeLayout.rowHeight) }
        }
        XCTAssertEqual(model.tasks[0].tokens, 1234)
        XCTAssertEqual(model.tasks[0].outputRate, sample)
        XCTAssertFalse(model.tasks[0].model.isEmpty)
        let restored = model.display(english: true, remaining: nil, enabled: true, privacy: false, at: now)
        XCTAssertEqual(restored.state.tasks.first?.outputRate, sample)
        XCTAssertNotNil(restored.state.tasks.first?.renderState.tokenUsageTitle)
    }
}

extension TaskCardSettingsSmokeTests {
    @MainActor func testSceneRoundTripPreservesPersonalLayoutAndPrivacy() throws {
        let suite = "NotchGauge.Tests.Profile." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults)
        prefs.islandShowsCompactText = true
        prefs.cardShowsTokens = false
        prefs.codexIslandPrivacy = false
        let original = prefs.islandExpandedSectionOrder
        XCTAssertEqual(prefs.islandScene, .personal)
        prefs.selectScene(.music)
        XCTAssertFalse(prefs.islandShowsCompactText)
        XCTAssertEqual(prefs.selectedCardPreset, .lean)
        prefs.cardShowsDuration = true
        prefs.selectScene(.presentation)
        XCTAssertTrue(prefs.codexIslandPrivacy)
        let relaunched = AppPreferences(defaults: defaults)
        XCTAssertTrue(relaunched.codexIslandPrivacy)
        relaunched.selectScene(.music)
        XCTAssertFalse(relaunched.codexIslandPrivacy)
        XCTAssertTrue(relaunched.cardShowsDuration)
        XCTAssertNil(relaunched.selectedCardPreset)
        relaunched.selectScene(.personal)
        XCTAssertEqual(relaunched.islandExpandedSectionOrder, original)
        XCTAssertTrue(relaunched.islandShowsCompactText)
        XCTAssertFalse(relaunched.cardShowsTokens)
        relaunched.codexIslandPrivacy = true
        relaunched.selectScene(.presentation)
        relaunched.selectScene(.development)
        XCTAssertTrue(relaunched.codexIslandPrivacy)
        XCTAssertEqual(relaunched.selectedCardPreset, .complete)
        XCTAssertEqual(relaunched.islandExpandedSectionOrder.first, .tasks)
    }

    @MainActor func testMinimalAppearanceAndIsolatedReset() throws {
        let suite = "NotchGauge.Tests.Presets." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AppPreferences(defaults: defaults)
        prefs.resetCreditUsageDisabled = true
        prefs.selectScene(.energy)
        XCTAssertEqual(prefs.islandMaterial, .minimal)
        XCTAssertEqual(prefs.selectedCardPreset, .standard)
        XCTAssertEqual(AppPreferences(defaults: defaults).islandMaterial, .minimal)
        prefs.restoreIslandLayout()
        XCTAssertEqual(prefs.islandMaterial, .liquidGlass)
        XCTAssertTrue(prefs.resetCreditUsageDisabled)
        XCTAssertEqual(prefs.selectedCardPreset, .standard)
    }

    @MainActor func testSearchFindsLocalizedRowsAndDistinguishesAdvancedSettings() throws {
        for language in AppPreferences.Language.allCases {
            let copy = AppCopy(language: language)
            let title = copy.text("隐藏菜单栏图标", "Hide Menu Bar Icons")
            XCTAssertTrue(IslandSettingsPage.menuBar.matches(title, copy: copy))
            XCTAssertEqual(IslandSettingsPage.menuBar.matchingRows("隐藏菜单栏图标", copy: copy).first?.title(copy), title)
            XCTAssertEqual(IslandSettingsPage.menuBar.matchingRows("  hide  MENU bar icons ", copy: copy).count, 1)
            XCTAssertTrue(IslandSettingsPage.island.matchingRows("仅音乐 App", copy: copy).first?.advanced == true)
            XCTAssertTrue(IslandSettingsPage.island.matchingRows("展开速度", copy: copy).first?.advanced == false)
            XCTAssertTrue(IslandSettingsPage.usage.matchingRows("额度预测", copy: copy).count == 1)
            XCTAssertTrue(IslandSettingsPage.menuBar.matchingRows(" ", copy: copy).isEmpty)
        }
    }

    func testShortTransitionsFollowSpeedAndStayShorterThanExpansion() {
        let speeds: [AppPreferences.IslandExpansionSpeed] = [.fast, .medium, .slow]
        XCTAssertEqual(speeds.map(\.detailDuration), speeds.map(\.detailDuration).sorted())
        XCTAssertTrue(speeds.allSatisfy { $0.detailDuration > 0 && $0.detailDuration < $0.duration && $0.crossfadeDuration < $0.duration })
    }

    @MainActor func testSearchSupportsBilingualKeywordsAndAgents() {
        let copy = AppCopy(language: .simplifiedChinese)
        for (term, page): (String, IslandSettingsPage) in [
            ("额度", .usage), ("动画", .island), ("音乐", .island),
            ("隐私", .general), (" CLAUDE ", .connections), ("ShortcutS", .general)
        ] {
            XCTAssertTrue(page.matches(term, copy: copy))
        }
        XCTAssertFalse(IslandSettingsPage.proxy.matches("预警", copy: copy))
    }
}
