import AppKit
import Vision
import SwiftUI
import XCTest
@testable import NotchGauge

final class DSHUsageDisplayTests: XCTestCase {
    func testPlatformWalletCurrenciesAndFailure() throws {
        func response(_ bonus: String) -> [String: Any] {
            ["code": 0, "data": ["biz_code": 0, "biz_data": [
                "normal_wallets": [["currency": "CNY", "balance": "1.2500000000000000"]],
                "bonus_wallets": [["currency": "CNY", "balance": bonus], ["currency": "USD", "balance": "2"]]
            ]]]
        }
        XCTAssertEqual(try NativeQuotaResponse.platformBalance(response("0.50")).balance, "1.75 CNY · 2.00 USD")
        XCTAssertThrowsError(try NativeQuotaResponse.platformBalance(response("invalid")))
        XCTAssertThrowsError(try NativeQuotaResponse.platformBalance(["code": 1]))
    }

    @MainActor
    func testInstalledDSHTabs() async throws {
        guard ProcessInfo.processInfo.environment["QV_VERIFY_INSTALLED_DSH_MAGPIE"] == "1",
              ProcessInfo.processInfo.environment["QV_VERIFY_INSTALLED_DSH_BALANCE"] == "1" else {
            throw XCTSkip("Opt in to both installed sources to verify the usage page")
        }
        _ = NSApplication.shared
        let client = NativeQuotaClient()
        let official = try await client.fetch(.dsh, credentialData: Data())
        let local = try await client.fetchMagpie()
        let magpie = try XCTUnwrap(local)
        let balance = try XCTUnwrap(official.balance)
        let board = IslandBoardState()
        let preferences = board.usageInsights.preferences
        let oldMode = preferences.source, oldFixed = preferences.fixedProvider
        defer { preferences.fixedProvider = oldFixed; preferences.source = oldMode }
        preferences.source = .fixed
        preferences.fixedProvider = .magpie
        var display = IslandLiveStore().display(english: false, remaining: nil, enabled: true, privacy: false)
        // AppKit bitmap capture excludes the live glass compositor.
        display.islandMaterial = .minimal
        display.agentQuotas = [.magpie: .current(magpie), .dsh: .current(official)]
        board.update(display, reduceMotion: true)
        board.openUsage()
        let host = NSHostingView(rootView: UsageHost(board: board).frame(width: 680).background(Color.black))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderBack(nil)
        window.displayIfNeeded()
        for index in 0...2 {
            try await Task.sleep(for: .milliseconds(300))
            host.layoutSubtreeIfNeeded()
            let rect = host.bounds
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width)*3,
                pixelsHigh: Int(rect.height)*3, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = rect.size
            host.cacheDisplay(in: rect, to: bitmap)
            let image = try XCTUnwrap(bitmap.cgImage)
            let request = VNRecognizeTextRequest()
            request.recognitionLanguages = ["zh-Hans", "en-US"]
            request.usesLanguageCorrection = false
            try VNImageRequestHandler(cgImage: image).perform([request])
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first }
            let visible = lines.map { $0.string.replacingOccurrences(of: " ", with: "") }
            if index == 0 {
                print("Verified source counts", magpie.accounts.count, magpie.accounts.filter { $0.balance != nil }.count,
                      magpie.accounts.flatMap(\.windows).count)
            }
            XCTAssertEqual(board.usageProvider, index == 1 ? .dsh : .magpie)
            XCTAssertEqual(preferences.fixedProvider, board.usageProvider)
            if index == 1 {
                board.closeUsage()
                XCTAssertTrue(board.quota == balance && board.usageHelp.contains(balance))
                XCTAssertNil(board.display?.remainingPercent)
                let header = NSHostingView(rootView: IslandBoardView(state: board, compactContent: false)
                    .frame(width: board.surfaceWidth, height: board.expandedHeight, alignment: .top).background(Color.black))
                let panel = NSWindow(contentRect: CGRect(origin: .zero, size: header.fittingSize),
                                     styleMask: .borderless, backing: .buffered, defer: false)
                panel.isReleasedWhenClosed = false
                defer { panel.close() }
                panel.contentView = header
                panel.setFrameOrigin(NSPoint(x: -30000, y: -30000))
                panel.alphaValue = 0
                panel.ignoresMouseEvents = true
                panel.orderBack(nil)
                panel.displayIfNeeded()
                try await Task.sleep(for: .milliseconds(250))
                header.layoutSubtreeIfNeeded()
                let headerRect = header.bounds
                let pixels = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(headerRect.width)*3,
                    pixelsHigh: Int(headerRect.height)*3, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                pixels.size = headerRect.size
                header.cacheDisplay(in: headerRect, to: pixels)
                let topLeft = try XCTUnwrap(pixels.cgImage?.cropping(to: CGRect(x: 0, y: 0,
                    width: headerRect.width * 1.5, height: board.headerHeight * 3)))
                let headerOCR = VNRecognizeTextRequest()
                headerOCR.usesLanguageCorrection = false
                try VNImageRequestHandler(cgImage: topLeft).perform([headerOCR])
                let summary = (headerOCR.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                    .joined().replacingOccurrences(of: " ", with: "")
                XCTAssertTrue(summary.contains("DSH") && summary.contains(balance.replacingOccurrences(of: " ", with: "")))
                board.openUsage()
            } else {
                XCTAssertNil(board.officialBalance)
                XCTAssertEqual(board.display?.remainingPercent, board.displayedQuota.summary(at: board.floatingUsageClock.now, lowest: false)?.remainingPercent)
            }
            let expected = index == 1 ? [balance] : magpie.accounts.map { $0.balance ?? $0.name }
            for value in expected {
                XCTAssertTrue(visible.contains { $0.contains(value.replacingOccurrences(of: " ", with: "")) })
            }
            if index != 1 {
                let percentages = lines.compactMap { line -> Int? in
                    guard let box = try? line.boundingBox(for: line.string.startIndex..<line.string.endIndex),
                          box.boundingBox.minX < 0.4, line.string.contains("%") else { return nil }
                    return Int(line.string.prefix(while: { $0.isNumber }))
                }
                let windows = magpie.accounts.flatMap(\.windows).filter { ($0.resetsAt ?? .distantFuture) > board.floatingUsageClock.now }
                print("Compared windows", percentages.count, windows.count)
                XCTAssertTrue(percentages == windows.map(\.remaining))
            }
            guard index != 2 else { break }
            // Hit the middle of the DSH and Magpie buttons at this fixed host width.
            let point = NSPoint(x: index == 0 ? 159 : 270, y: rect.height - 22)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                window.sendEvent(event)
            }
        }
    }
}

private struct UsageHost: View {
    @ObservedObject var board: IslandBoardState
    var body: some View {
        IslandUsageBento(snapshot: nil, usageState: .current, english: false,
            contentWidth: 660, options: .init(), privacy: false, playbackEnabled: false,
            hidesTicket: false, onReset: {}, utilities: IslandUtilityActions(state: board),
            onHeightChange: { _ in }, agentQuotas: board.display?.agentQuotas ?? [:],
            provider: Binding(get: { board.usageProvider }, set: { board.chooseUsageProvider($0) }))
    }
}
