import AppKit
import Foundation
import XCTest
@testable import NotchGauge
@testable import NotchGaugeCore

final class PerformanceOptimizationSmokeTests: XCTestCase {
    func testCompactTokenTextMatchesOriginalRoundingAndLocale() {
        func original(_ count: Int64) -> String {
            let n = max(0, count)
            for (scale, unit): (Int64, String) in [(1_000_000_000,"B"),(1_000_000,"M"),(1_000,"K")] where n >= scale {
                let rounded = (Double(n) / Double(scale) * 10).rounded() / 10
                if rounded.rounded() == rounded { return "\(Int64(rounded))\(unit)" }
                return String(format: "%.1f%@", locale: Locale(identifier:"en_US_POSIX"), rounded, unit)
            }
            return String(n)
        }
        var values: [Int64] = [.min, -1, 0, 1, 999, .max]
        for scale: Int64 in [1_000, 1_000_000, 1_000_000_000] {
            for base: Int64 in [1, 9, 10, 99, 100, 999] {
                for digit: Int64 in 0..<10 {
                    let midpoint = base * scale + (digit * 2 + 1) * (scale / 20)
                    values += [midpoint - 1, midpoint, midpoint + 1]
                }
                values += [base * scale - 1, base * scale, base * scale + 1]
            }
        }
        for value in values {
            XCTAssertEqual(CodexActivityTokenUsageFormatter.string(for:value),original(value), "count \(value)")
        }
    }

    @MainActor
    func testCumulativeAndPublicTokenCopiesRefreshOnceWithoutLosingTransitions() throws {
        let model = IslandLiveStore()
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        func payload(_ method: String, _ fields: [String:Any], epoch: Int = 1) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["method": method, "_notchGaugeConnectionEpoch": epoch,
                "params": fields.merging(["threadId":"one","turnId":"a"]) { v,_ in v }])
        }
        model.receive(try payload("turn/started", ["turn":["id":"a"]]), at: now)
        let fields = ["tokenUsage":["total":["totalTokens":30],"last":["totalTokens":2]]]
        let data = try payload("thread/tokenUsage/updated", fields)
        var updates = 0
        model.onChange = { updates += 1 }
        model.receive(data, at: now)
        let update = try XCTUnwrap(CodexAppServerActivityNotificationDecoder.decodeTokenUsage(data:data,now:now))
        model.receiveToken(update)
        model.receive(data, at: now)
        XCTAssertEqual(updates,1)
        XCTAssertEqual(model.tasks.first?.tokens,30)
        model.receiveToken(.init(sessionHash:update.sessionHash,turnHash:update.turnHash,cumulativeTotalTokens:29,
                                 lastReportedTotalTokens:2,occurredAt:now.addingTimeInterval(-1)))
        XCTAssertEqual(updates,1)
        model.receiveToken(.init(sessionHash:update.sessionHash,turnHash:update.turnHash,cumulativeTotalTokens:30,
                                 lastReportedTotalTokens:2,directTurnTotalTokens:10,occurredAt:now))
        XCTAssertEqual(updates,2)
        XCTAssertEqual(model.tasks.first?.turnTokens,10)
        model.receive(try payload("thread/tokenUsage/updated", fields, epoch: 2), at: now)
        XCTAssertEqual(updates,3)
        model.receive(try payload("turn/completed", ["turn":["id":"a","status":"completed"]], epoch:2), at:now)
        XCTAssertEqual(updates,4)
        XCTAssertEqual(model.tasks.first?.status,.completed)
    }

    func testParsedMessageRetainsLimitsAndTokenValidation() throws {
        typealias Decoder = CodexAppServerActivityNotificationDecoder
        XCTAssertNil(Decoder.Message(data: Data(repeating:32,count:Decoder.maximumMessageBytes+1)))
        XCTAssertNil(Decoder.Message(data: Data("{".utf8)))
        XCTAssertNil(Decoder.Message(data: Data("[]".utf8)))
        for n: Any in [true, 1.5, -1, 200] as [Any] {
            let bytes = try JSONSerialization.data(withJSONObject: ["method":"thread/tokenUsage/updated",
                "params":["threadId":"example","turnId":"t","tokenUsage":["total":["totalTokens":n],"last":["totalTokens":2]]]])
            let message = try XCTUnwrap(Decoder.Message(data:bytes))
            XCTAssertEqual(Decoder.decodeTokenUsage(message:message)?.cumulativeTotalTokens, n is Int && n as? Int == 200 ? 200 : nil)
            XCTAssertNil(Decoder.decode(message:message))
        }
    }

    @MainActor
    func testOrbDefersRenderingInUnorderedWindowAndDetachedView() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:48,height:48),styleMask:.borderless,backing:.buffered,defer:false)
        let host = IslandActivityOrbHost(state:.working)
        window.contentView = host
        host.configure(state:.working,playback:true)
        XCTAssertTrue(host.playbackActive)
        XCTAssertFalse(host.isRendering)
        host.isHidden = true
        host.configure(state:.thinking,playback:true)
        XCTAssertFalse(host.isRendering)
        window.contentView = nil
        XCTAssertFalse(host.playbackActive)
        XCTAssertFalse(host.isRendering)
    }

    func testHeaderCacheBenchmarkWith24UnchangedCandidates() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qv-header-bench-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = try (0..<24).map { index in
            let file = root.appendingPathComponent("\(index).jsonl")
            try Data("{\"type\":\"session_meta\",\"payload\":{\"id\":\"thread-\(index)\",\"source\":\"cli\"}}\n".utf8).write(to: file)
            return file
        }
        let iterations = 40
        let baselineStart = Date()
        var baselineIDs: [String] = []
        for _ in 0..<iterations {
            for file in files { baselineIDs.append(try XCTUnwrap(CodexLocalRolloutDiscovery.readSessionMetadata(from: file)).sessionHash) }
        }
        let baselineMS = Date().timeIntervalSince(baselineStart) * 1000
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 24, fileManager: .default)
        let cachedStart = Date()
        var cachedIDs: [String] = []
        for _ in 0..<iterations {
            for file in files { cachedIDs.append(try XCTUnwrap(discovery.sessionMetadata(from: file)).sessionHash) }
        }
        let cachedMS = Date().timeIntervalSince(cachedStart) * 1000
        XCTAssertEqual(cachedIDs, baselineIDs)
        XCTAssertEqual(discovery.metadataReadCount, 24)
        print("HEADER_MICROBENCH candidates=24 polls=40 uncached_reads=960 cached_reads=24 uncached_ms=\(baselineMS) cached_ms=\(cachedMS)")
    }

    func testUnchangedRolloutHeaderIsReadOnceAndInvalidatesOnEveryFileChange() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("qv-header-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("session.jsonl")
        func header(_ id: String) -> Data {
            Data("{\"type\":\"session_meta\",\"payload\":{\"id\":\"\(id)\",\"source\":\"cli\"}}\n".utf8)
        }
        try header("first").write(to: file)
        let discovery = CodexLocalRolloutDiscovery(codexHomeURL: root, maximumCandidateCount: 24, fileManager: .default)
        for _ in 0..<96 { XCTAssertEqual(discovery.sessionMetadata(from: file)?.threadID, "first") }
        XCTAssertEqual(discovery.metadataReadCount, 1, "96 unchanged polls open/decode the header only once")

        let modified = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date)
        let handle = try FileHandle(forWritingTo: file)
        try handle.write(contentsOf: header("other")); try handle.close()
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
        XCTAssertEqual(discovery.sessionMetadata(from: file)?.threadID, "other", "same-size rewrites cannot reuse stale identity")
        XCTAssertEqual(discovery.metadataReadCount, 2)

        try header("third").write(to: file, options: .atomic)
        XCTAssertEqual(discovery.sessionMetadata(from: file)?.threadID, "third", "atomic replacement invalidates inode")
        let append = try FileHandle(forWritingTo: file)
        try append.seekToEnd(); try append.write(contentsOf: Data("{}\n".utf8)); try append.close()
        XCTAssertEqual(discovery.sessionMetadata(from: file)?.threadID, "third")
        XCTAssertEqual(discovery.metadataReadCount, 4)

        try Data("{\"type\":".utf8).write(to: file)
        XCTAssertNil(discovery.sessionMetadata(from: file))
        try header("ready").write(to: file)
        XCTAssertEqual(discovery.sessionMetadata(from: file)?.threadID, "ready", "partial writes are not cached")
        try FileManager.default.removeItem(at: file)
        XCTAssertNil(discovery.sessionMetadata(from: file), "deleted paths must not return cached identities")
        try header("again").write(to: file)
        XCTAssertEqual(discovery.sessionMetadata(from: file)?.threadID, "again")
        let beforeReset = discovery.metadataReadCount
        discovery.reset()
        XCTAssertEqual(discovery.sessionMetadata(from: file)?.threadID, "again")
        XCTAssertEqual(discovery.metadataReadCount, beforeReset + 1)
    }

    @MainActor
    func testRippleOrbAvoidsParticleInitializationUntilSelectedAndReusesViews() throws {
        let view = ActivitySelectableOrbView(frame: NSRect(x: 0, y: 0, width: 48, height: 48),
            initialState: .working, animation: .rippleGlow)
        guard view.hasRippleGlowRenderer else { throw XCTSkip("Metal ripple renderer unavailable on this host") }
        XCTAssertFalse(view.hasParticleRenderer)
        let ripple = try XCTUnwrap(view.subviews.first)
        view.setState(.completed)
        view.setReduceMotion(true)
        view.setPlaybackEnabled(false)
        view.layoutSubtreeIfNeeded()
        view.redrawIfPaused()
        XCTAssertFalse(view.hasParticleRenderer, "state/layout/playback changes must not instantiate the unused fallback")
        view.setAnimation(.particleOrb)
        XCTAssertTrue(view.hasParticleRenderer)
        XCTAssertEqual(view.subviews.count, 1)
        let particle = try XCTUnwrap(view.subviews.first)
        view.setAnimation(.rippleGlow)
        XCTAssertTrue(view.subviews.first === ripple)
        view.setAnimation(.particleOrb)
        XCTAssertTrue(view.subviews.first === particle)
    }
}

extension PerformanceOptimizationSmokeTests {
    func testRippleFrameMatchesOriginalInterpolationAndClearsPerFrameOverrides() {
        let count = CodexActivityRippleGlowContract.uniformFloatCount
        let from = (0..<count).map { Float($0) / 9 }
        let to = from.reversed().map { $0 + 1 }
        var frame = RippleGlowFrameUniforms()
        for progress: Float in [0, 0.25, 0.5, 0.99, 1, 1, 0.1] {
            frame.prepare(from: from, to: to, progress: progress)
            let original = progress < 1 ? zip(from, to).map { $0 + ($1 - $0) * progress } : to
            XCTAssertEqual(frame.values, original)
            for i in [0, 1, 2, 129, 130] { frame.values[i] = -1 }
        }
    }

    func testRippleUniformBenchmark() throws {
        guard ProcessInfo.processInfo.environment["NG_PERF392"] == "1" else { throw XCTSkip("Opt-in timing") }
        let count = CodexActivityRippleGlowContract.uniformFloatCount
        let from = (0..<count).map { Float($0) / 9 }
        let to = from.reversed().map { $0 + 1 }
        var frame = RippleGlowFrameUniforms()
        @inline(never) func consume(_ floats: [Float], _ i: Int) -> Float { floats[i % floats.count] + floats[2] }
        for transition in [false, true] {
            var reference: Float = 0, actual: Float = 0
            let start = clock()
            for i in 0..<200_000 {
                let progress = transition ? Float(i % 25) / 25 : 1
                var old = progress < 1 ? zip(from, to).map { $0 + ($1 - $0) * progress } : to
                old[2] = Float(i)
                reference += consume(old, i)
            }
            let mid = clock()
            for i in 0..<200_000 {
                let progress = transition ? Float(i % 25) / 25 : 1
                frame.prepare(from: from, to: to, progress: progress)
                frame.values[2] = Float(i)
                actual += consume(frame.values, i)
            }
            let end = clock()
            XCTAssertEqual(reference, actual)
            print("NG392 transition=\(transition) old_ms=\(Double(mid-start)*1000/Double(CLOCKS_PER_SEC)) new_ms=\(Double(end-mid)*1000/Double(CLOCKS_PER_SEC))")
        }
    }
}
