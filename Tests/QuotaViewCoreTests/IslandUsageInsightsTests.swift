import Foundation
import XCTest
@testable import NotchGauge
@testable import NotchGaugeCore

final class IslandUsageInsightsTests: XCTestCase {
    private let noon = Date(timeIntervalSince1970: 20_000 * 86_400 + 43_200)

    private func sample(_ offset: TimeInterval, _ remaining: Int, account: String? = "A",
                        reset: TimeInterval = 172_800, current: Bool = true,
                        window: String = "weekly") -> IslandUsageSource {
        let period = CodexQuotaWindowPresentation(id: .init(rawValue: window), usedPercent: 100 - remaining,
            remainingPercent: remaining, windowDurationMinutes: 10_080, resetsAt: noon.addingTimeInterval(reset))
        return IslandUsageSource(provider: .codex, name: "Codex", windows: [period], updatedAt: noon.addingTimeInterval(offset),
                                 accountKey: account, isCurrent: current)
    }

    func testUnifiedCountdownUsesMinutesAndNeverRepeatsResetAfterDue() {
        let copy = AppCopy(language: .simplifiedChinese)
        for (seconds, countdown) in [(30, "1分"), (1_800, "30分"), (3_600, "1时"), (7_800, "2时10分"), (90_000, "1天1时")] {
            let reset = noon.addingTimeInterval(Double(seconds))
            XCTAssertEqual(copy.quotaCountdown(until: reset, now: noon), countdown)
            XCTAssertEqual(copy.quotaResetStatus(until: reset, now: noon), countdown + "后重置")
        }
        XCTAssertEqual(copy.quotaResetStatus(until: noon, now: noon), "待刷新")
        XCTAssertEqual(AppCopy(language: .english).quotaResetStatus(until: noon, now: noon), "Due")
    }

    func testForecastUsesObservedDeltaAndLocalDayNotEstimatedSpend() throws {
        var history = IslandUsageHistory()
        let first = sample(0, 80), last = sample(600, 76)
        _ = history.record([first], now: noon, threshold: nil, snoozed: false)
        XCTAssertEqual(history.forecast(for: first, window: first.windows[0], now: noon).state, .sampling)
        let now = noon.addingTimeInterval(600)
        _ = history.record([first], now: now, threshold: nil, snoozed: false)
        XCTAssertEqual(history.forecast(for: first, window: first.windows[0], now: now).state, .sampling)
        _ = history.record([sample(300, 78)], now: noon.addingTimeInterval(300), threshold: nil, snoozed: false)
        _ = history.record([last], now: now, threshold: nil, snoozed: false)
        let result = history.forecast(for: last, window: last.windows[0], now: now)
        XCTAssertEqual(result.state, .measured)
        XCTAssertEqual(result.hourly, 24)
        XCTAssertEqual(result.runway, 11_400)
        XCTAssertEqual(result.depletion, now.addingTimeInterval(11_400))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let daily = try XCTUnwrap(history.dailyUsage(for: last, window: last.windows[0], now: now, calendar: calendar))
        XCTAssertEqual(daily.actual, 4)
        XCTAssertEqual(daily.recommended, 20)
        XCTAssertEqual(daily.since, noon)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 12 * 3_600 - 300))
        XCTAssertNil(history.dailyUsage(for: last, window: last.windows[0], now: now, calendar: calendar))
    }

    func testBudgetBalanceAndStatusRespectTheResetAndObservedUsage() {
        func day(_ remaining: Int, budget: Double) -> IslandUsageHistory.DailyUsage {
            .init(since: noon, through: noon.addingTimeInterval(600), initial: 70,
                  remaining: remaining, recommended: budget, endsAtReset: false)
        }
        let under = day(67, budget: 7.5)
        XCTAssertEqual(under.balance, 4.5)
        XCTAssertEqual(under.progress, 0.4, accuracy: 0.001)
        let over = day(60, budget: 7.5)
        XCTAssertEqual(over.balance, -2.5)
        XCTAssertEqual(over.progress, 1)
        XCTAssertEqual(day(70, budget: 0).progress, 0)
        XCTAssertEqual(day(60, budget: 10).balance, 0)
        let waiting = IslandUsageForecastResult(state: .sampling)
        XCTAssertEqual(waiting.pace(daily: under), .normal)
        XCTAssertEqual(waiting.pace(daily: over), .fast)
        XCTAssertNil(waiting.pace(daily: nil))
        XCTAssertNil(IslandUsageForecastResult(state: .stale).pace(daily: under))
        XCTAssertEqual(IslandUsageForecastResult(state: .measured, depletion: noon).pace(daily: over), .atRisk)
        XCTAssertEqual(IslandUsageForecastResult(state: .exhausted).pace(daily: nil), .atRisk)
    }

    func testRecentTrendRespondsToChangesAndLimitsAShortSpike() throws {
        func trend(_ balances: [Int], reset: TimeInterval = 172_800) throws -> IslandUsageForecastResult {
            var history = IslandUsageHistory()
            var latest: IslandUsageSource?
            for (i, value) in balances.enumerated() {
                let reading = sample(TimeInterval(i * 600), value, reset: reset)
                _ = history.record([reading], now: reading.updatedAt!, threshold: nil, snoozed: false)
                latest = reading
            }
            let last = try XCTUnwrap(latest)
            return history.forecast(for: last, window: last.windows[0], now: last.updatedAt!)
        }
        let steady = try trend([90, 89, 88, 87, 86, 85, 84])
        XCTAssertEqual(try XCTUnwrap(steady.hourly), 6, accuracy: 0.001)
        let spike = try trend([90, 89, 88, 87, 86, 85, 65])
        let hourly = try XCTUnwrap(spike.hourly)
        XCTAssertGreaterThan(hourly, 6)
        XCTAssertLessThan(hourly, 25) // Raw end-to-end slope
        XCTAssertEqual(spike.pace(daily: nil), .atRisk)
        let quieter = try trend([90, 89, 88, 87, 86, 86, 86], reset: 7_200)
        XCTAssertLessThan(try XCTUnwrap(quieter.hourly), 6)
        XCTAssertEqual(quieter.pace(daily: nil), .normal)
        XCTAssertNil(quieter.depletion)
    }

    func testOneDecreaseDoesNotPredictDepletionEvenAfterMoreRefreshes() throws {
        for remaining in [79, 75] {
            var history = IslandUsageHistory()
            for reading in [sample(0, 80), sample(360, remaining), sample(720, remaining)] {
                let date = try XCTUnwrap(reading.updatedAt)
                _ = history.record([reading], now: date, threshold: nil, snoozed: false)
                let result = history.forecast(for: reading, window: reading.windows[0], now: date)
                XCTAssertNil(result.hourly)
                XCTAssertNil(result.depletion)
                XCTAssertNil(result.runway)
            }
            let next = sample(1_080, remaining - 1)
            let date = try XCTUnwrap(next.updatedAt)
            _ = history.record([next], now: date, threshold: nil, snoozed: false)
            XCTAssertEqual(history.forecast(for: next, window: next.windows[0], now: date).state, .measured)
        }
    }

    func testDailyUsageRecoversAfterRestartAndSleepWithoutSeedingTheRate() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let earlier = noon.addingTimeInterval(-3_600)
        let reset = noon.addingTimeInterval(172_800)
        var history = IslandUsageHistory()
        var live = sample(0, 58)
        live.dailyQuotaReadings = [.init(date: earlier, remaining: 70, minutes: 10_080, resetsAt: reset)]
        _ = history.record([live], now: noon, threshold: nil, snoozed: false, calendar: calendar)
        let day = try XCTUnwrap(history.dailyUsage(for: live, window: live.windows[0], now: noon, calendar: calendar))
        XCTAssertEqual(day.since, earlier)
        XCTAssertEqual(day.through, noon)
        XCTAssertEqual(day.initial, 70)
        XCTAssertEqual(day.remaining, 58)
        XCTAssertEqual(day.actual, 12)
        XCTAssertEqual(history.forecast(for: live, window: live.windows[0], now: noon).state, .sampling)

        let wake = sample(901, 55)
        let now = try XCTUnwrap(wake.updatedAt)
        _ = history.record([wake], now: now, threshold: nil, snoozed: false, calendar: calendar)
        XCTAssertEqual(history.dailyUsage(for: wake, window: wake.windows[0], now: now, calendar: calendar)?.actual, 15)
        XCTAssertEqual(history.forecast(for: wake, window: wake.windows[0], now: now).state, .sampling)

        var refill = sample(1_000, 65)
        refill.dailyQuotaReadings = live.dailyQuotaReadings
        _ = history.record([refill], now: refill.updatedAt!, threshold: nil, snoozed: false, calendar: calendar)
        XCTAssertNil(history.dailyUsage(for: refill, window: refill.windows[0], now: refill.updatedAt!, calendar: calendar))
        var next = sample(1_080, 64)
        next.dailyQuotaReadings = live.dailyQuotaReadings
        _ = history.record([next], now: next.updatedAt!, threshold: nil, snoozed: false, calendar: calendar)
        XCTAssertEqual(history.dailyUsage(for: next, window: next.windows[0], now: next.updatedAt!, calendar: calendar)?.actual, 1)
    }

    func testDailyUsageRejectsAnotherDayWindowAndInconsistentRemaining() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let reset = noon.addingTimeInterval(172_800)
        for (offset, minutes, remaining, end) in [(-86_400, 10_080, 70, reset), (-300, 300, 70, reset),
                                                 (-300, 10_080, 70, reset.addingTimeInterval(1)),
                                                 (-300, 10_080, 20, reset), (60, 10_080, 70, reset)] {
            var history = IslandUsageHistory()
            var live = sample(0, 58)
            live.dailyQuotaReadings = [.init(date: noon.addingTimeInterval(Double(offset)), remaining: remaining,
                                             minutes: minutes, resetsAt: end)]
            _ = history.record([live], now: noon, threshold: nil, snoozed: false, calendar: calendar)
            XCTAssertNil(history.dailyUsage(for: live, window: live.windows[0], now: noon, calendar: calendar))
        }
    }

    func testForecastDiscardsChangedAccountsResetsOtherWindowsAndGaps() {
        let baseline = sample(0, 65)
        for next in [sample(600, 55, account: "B"), sample(600, 55, reset: 180_000),
                     sample(600, 55, window: "other"), sample(600, 90)] {
            var history = IslandUsageHistory()
            _ = history.record([baseline], now: noon, threshold: nil, snoozed: false)
            let now = next.updatedAt!
            _ = history.record([next], now: now, threshold: nil, snoozed: false)
            let result = history.forecast(for: next, window: next.windows[0], now: now)
            XCTAssertEqual(result.state, .sampling)
            XCTAssertNil(result.depletion)
            XCTAssertNil(history.dailyUsage(for: next, window: next.windows[0], now: now))
        }

        var history = IslandUsageHistory()
        for (source, state) in [(sample(0, 65, account: nil), IslandUsageForecastResult.State.accountUnknown),
                                (sample(0, 65, current: false), .stale), (sample(0, 65, reset: 0), .expired)] {
            _ = history.record([source], now: noon, threshold: 10, snoozed: false)
            XCTAssertEqual(history.forecast(for: source, window: source.windows[0], now: noon).state, state)
        }
        _ = history.record([baseline], now: noon, threshold: nil, snoozed: false)
        let steady = sample(600, 65)
        _ = history.record([steady], now: steady.updatedAt!, threshold: nil, snoozed: false)
        let result = history.forecast(for: steady, window: steady.windows[0], now: steady.updatedAt!)
        XCTAssertEqual(result.state, .unchanged)
        XCTAssertNil(result.depletion)
        XCTAssertEqual(history.forecast(for: steady, window: steady.windows[0], now: noon.addingTimeInterval(1_510)).state, .stale)
    }

    func testLowAndRecoveryNotifyOnceWithNoReplayAfterQuietHours() {
        var history = IslandUsageHistory()
        func observe(_ seconds: TimeInterval, _ percent: Int, quiet: Bool = false, reset: TimeInterval = 3_600,
                     account: String? = "A") -> [IslandUsageNotice.Kind] {
            let source = sample(seconds, percent, account: account, reset: reset)
            return history.record([source], now: source.updatedAt!, threshold: 15, snoozed: quiet).map(\.kind)
        }
        XCTAssertTrue(observe(0, 18).isEmpty)
        XCTAssertEqual(observe(60, 15), [.low])
        XCTAssertTrue(observe(60, 15).isEmpty)
        XCTAssertTrue(observe(120, 10).isEmpty)
        XCTAssertEqual(observe(180, 100, reset: 7_200), [.recovered])
        XCTAssertTrue(observe(240, 80, reset: 7_200).isEmpty)
        XCTAssertTrue(observe(300, 8, quiet: true).isEmpty)
        XCTAssertTrue(observe(360, 7).isEmpty)
        XCTAssertTrue(observe(420, 80, account: "B").isEmpty)
        XCTAssertTrue(observe(480, 3, account: nil).isEmpty)
    }

    @MainActor
    func testIslandAlertExpiresAndPrivacyRemovesAllHistory() throws {
        let suite = "NotchGauge.UsageNotice." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = IslandUsagePreferences(defaults: defaults)
        preferences.alertsEnabled = true
        let insights = IslandUsageInsights(preferences: preferences)
        var display = IslandLiveStore().display(english: false, remaining: nil, enabled: true, privacy: false)
        var report = AgentQuotaReport(provider: "cursor", windows: [.init(title: "weekly", remaining: 12,
            resetsAt: noon.addingTimeInterval(3_600))], balance: nil, updatedAt: noon)
        report.quotaAccountKey = "A"
        display.agentQuotas = [.cursor: .current(report)]
        func tick(_ seconds: TimeInterval) {
            insights.update(&display, now: noon.addingTimeInterval(seconds), snoozed: false, browsing: false, resetting: false)
        }
        tick(0)
        let source = try XCTUnwrap(insights.source(for: .cursor))
        XCTAssertEqual(insights.notice?.kind, .low)
        tick(5)
        XCTAssertNil(insights.notice)
        XCTAssertEqual(insights.history.lastNotice(for: source, window: source.windows[0])?.kind, .low)
        display.privacyMode = true
        tick(6)
        XCTAssertNil(insights.history.lastNotice(for: source, window: source.windows[0]))
    }

    @MainActor
    func testMagpieShowsReportedQuotaWithoutForecastAndDirectDSHRemainsIndependent() throws {
        let suite = "NotchGauge.MagpieForecast." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = IslandUsagePreferences(defaults: defaults)
        preferences.fixedProvider = .dsh
        preferences.forecastEnabled = true
        let insights = IslandUsageInsights(preferences: preferences)
        var display = IslandLiveStore().display(english: false, remaining: nil, enabled: true, privacy: false)
        let reset = noon.addingTimeInterval(3_600)
        func read(_ backend: String, _ remaining: Int, _ offset: TimeInterval, grouped: Bool = false) throws -> IslandUsageSource {
            let now = noon.addingTimeInterval(offset)
            let windows = [AgentQuotaReport.Window(title: "Daily", remaining: remaining, resetsAt: reset)]
            var report = AgentQuotaReport(provider: backend, windows: grouped ? [] : windows, balance: nil, updatedAt: now,
                accounts: grouped ? [.init(name: "Example", windows: windows, balance: nil)] : [])
            report.quotaAccountKey = "same-key"
            preferences.fixedProvider = backend == "magpie" ? .magpie : .dsh
            let official = AgentQuotaReport(provider: "deepseek", windows: [], balance: "12 CNY", updatedAt: now)
            display.agentQuotas = [.dsh: .current(backend == "magpie" ? official : report)]
            if backend == "magpie" { display.agentQuotas[.magpie] = .current(report) }
            insights.update(&display, now: now, snoozed: false, browsing: false, resetting: false)
            return try XCTUnwrap(insights.source(for: preferences.fixedProvider))
        }

        let grouped = try read("magpie", 68, 0, grouped: true)
        XCTAssertFalse(grouped.supportsForecast)
        XCTAssertEqual(grouped.name, "Magpie")
        XCTAssertEqual(display.remainingPercent, 68)
        XCTAssertEqual(display.quotaResetsAt, reset)
        XCTAssertTrue(try XCTUnwrap(insights.source(for: .codex)).supportsForecast)

        // Even if a future Magpie response supplies a single verified window,
        // its samples must not seed the next direct connection.
        _ = try read("magpie", 66, 60)
        let magpie = try read("magpie", 60, 420)
        let period = try XCTUnwrap(magpie.windows.first)
        XCTAssertNil(insights.history.dailyUsage(for: magpie, window: period, now: noon.addingTimeInterval(420)))
        XCTAssertNil(insights.history.forecast(for: magpie, window: period, now: noon.addingTimeInterval(420)).hourly)
        let direct = try read("deepseek", 58, 480)
        XCTAssertTrue(direct.supportsForecast)
        XCTAssertEqual(insights.history.forecast(for: direct, window: direct.windows[0],
                                                 now: noon.addingTimeInterval(480)).state, .sampling)
        _ = try read("deepseek", 57, 660)
        let newer = try read("deepseek", 56, 840)
        XCTAssertEqual(insights.history.forecast(for: newer, window: newer.windows[0],
                                                 now: noon.addingTimeInterval(840)).state, .measured)
        let back = try read("magpie", 55, 900, grouped: true)
        XCTAssertFalse(back.supportsForecast)
        XCTAssertTrue(preferences.forecastEnabled)
        XCTAssertEqual(display.remainingPercent, 55)
    }

    @MainActor
    func testSourceSelectionRespectsManualOverrideAndSkipsInvalidReports() throws {
        let suite = "NotchGauge.UsageSelection." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = IslandUsagePreferences(defaults: defaults)
        let insights = IslandUsageInsights(preferences: preferences)
        var display = CodexMultitaskDisplay(state: .init(tasks: [
            .init(id: 1, renderState: .init(visualState: .working, approximateProgressFraction: nil, windowTitle: "Task",
                statusTitle: "Working", operation: "", accessibilityLabel: "Task"), provider: .cursor)
        ], selectedID: 1, allCompleted: false, compact: true, receiptStartedAt: nil),
            english: false, effect: .dropField, playbackEnabled: false, totalTokens: nil, remainingPercent: nil)

        func report(_ values: [Int], reset: TimeInterval = 3_600) -> AgentQuotaReport {
            var value = AgentQuotaReport(provider: "fixture", windows: values.enumerated().map { index, remaining in
                .init(title: "window \(index)", remaining: remaining, resetsAt: noon.addingTimeInterval(reset))
            }, balance: nil, updatedAt: noon)
            value.quotaAccountKey = "A"
            return value
        }
        display.agentQuotas = [.cursor: .current(report([52])), .kimiCode: .current(report([64, 8])),
                              .geminiCLI: .stale(report([1])), .openCode: .current(report([3], reset: -1))]
        func tick(_ seconds: TimeInterval, browsing: Bool = false, resetting: Bool = false) {
            insights.update(&display, now: noon.addingTimeInterval(seconds), snoozed: false, browsing: browsing, resetting: resetting)
        }
        preferences.fixedProvider = .cursor
        tick(0)
        XCTAssertEqual(display.remainingPercent, 52)
        preferences.source = .lowest
        tick(1)
        XCTAssertEqual(insights.selected, .kimiCode)
        XCTAssertEqual(display.remainingPercent, 8)
        insights.choose(.cursor)
        tick(2)
        XCTAssertEqual(display.remainingPercent, 52)
        insights.resumeAutomatic()
        tick(3)
        XCTAssertEqual(display.remainingPercent, 8)
        preferences.source = .active
        tick(4)
        XCTAssertEqual(insights.selected, .cursor)
        preferences.source = .rotate
        tick(5)
        tick(25, browsing: true)
        XCTAssertEqual(insights.selected, .cursor)
        tick(35)
        XCTAssertEqual(insights.selected, .kimiCode)
        tick(45, resetting: true)
        XCTAssertEqual(insights.selected, .kimiCode)
        preferences.alertsEnabled = true
        preferences.threshold = 10
        XCTAssertEqual(IslandUsagePreferences(defaults: defaults).threshold, 10)
        XCTAssertTrue(IslandUsagePreferences(defaults: defaults).alertsEnabled)
        preferences.restoreDefaults()
        XCTAssertEqual(preferences.source, .fixed)
        XCTAssertFalse(preferences.alertsEnabled)
        XCTAssertTrue(preferences.forecastEnabled)
        display.privacyMode = true
        tick(46)
        XCTAssertNil(display.remainingPercent)
        XCTAssertNil(display.quotaResetsAt)
        XCTAssertTrue(insights.sources.isEmpty)
        XCTAssertNil(insights.notice)
    }

    @MainActor
    func testClaudeUsesOnlyAccountMatchedCacheForForecasting() throws {
        func profile(_ id: String) throws -> ClaudeCodeAccountProfile {
            let object: [String: Any] = ["oauthAccount": ["accountUuid": "first"],
                "cachedUsageUtilization": ["accountUuid": id, "fetchedAtMs": noon.timeIntervalSince1970 * 1_000,
                    "utilization": ["five_hour": ["utilization": 22, "resets_at": noon.timeIntervalSince1970 + 3_600]]]]
            return try XCTUnwrap(ClaudeCodeAccountProfile.decode(JSONSerialization.data(withJSONObject: object)))
        }
        let verified = try profile("first")
        XCTAssertNotNil(verified.quotaAccountKey)
        XCTAssertNotEqual(verified.quotaAccountKey, "first")
        XCTAssertNil(try profile("other").quotaAccountKey)
        let current = ClaudeCodeRuntime.presentation(rateLimits: nil, usage: nil, profile: verified, now: noon)
        XCTAssertEqual(current?.presentation.quotaAccountKey, verified.quotaAccountKey)
        let newer = ClaudeCodeRateLimits(fiveHour: verified.cachedRateLimits?.fiveHour, sevenDay: nil,
                                         capturedAt: noon.addingTimeInterval(1))
        XCTAssertNil(ClaudeCodeRuntime.presentation(rateLimits: newer, usage: nil, profile: verified, now: noon)?.presentation.quotaAccountKey)
    }
}
