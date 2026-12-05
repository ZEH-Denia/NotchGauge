import AppKit
import SwiftUI
import XCTest
@testable import QuotaView

@MainActor
final class CompactTitleLayoutSmokeTests: XCTestCase {
    func testStatusFitsCurrentCompactHostAndIgnoresTaskTitle() {
        _ = NSApplication.shared
        let board = IslandBoardState()
        board.setGeometry(.init(frame: CGRect(x: 0, y: 0, width: 1400, height: 900)))
        var display = CodexMultitaskDisplay(state: .init(tasks: [
            .init(id: 1, renderState: .init(visualState: .compactingContext, approximateProgressFraction: nil,
                windowTitle: String(repeating: "QuotaView 0.7.3 继续开发 ", count: 12),
                statusTitle: "Compacting Context", operation: "", accessibilityLabel: "Task"), hasPendingRequest: true)
        ], selectedID: 1, allCompleted: false, compact: true, receiptStartedAt: nil),
            english: false, effect: .dropField, playbackEnabled: false, totalTokens: nil, remainingPercent: 75)
        display.automaticPopupEnabled = false
        board.update(display, reduceMotion: true)
        board.collapse()

        let size = CGSize(width: board.surfaceWidth, height: board.geometry.bandHeight)
        let host = NSHostingView(rootView: IslandBoardView(state: board, compactContent: true)
            .frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize.width, size.width, accuracy: 1)
        XCTAssertEqual(host.fittingSize.height, size.height, accuracy: 1)
        XCTAssertEqual(board.compactStatusText, "待确认")
        XCTAssertEqual(board.attentionCount, 1)
        XCTAssertEqual(board.statusCounts.first(where: { $0.state == .compactingContext })?.count, 1)
    }

    func testStatusCentersWhenItFitsAndUsesSpaceBetweenSideItemsWhenItOverflows() {
        let layout = IslandCompactContentLayout()
        let inset = IslandVibeLayout.compactHorizontalInset
        let bounds = CGRect(x: inset, y: 0, width: 240 - 2 * inset, height: 32)

        let short = layout.titleFrame(in: bounds, orbWidth: 30, titleWidth: 36, statisticsWidth: 24)
        XCTAssertEqual(short.midX, bounds.midX)
        XCTAssertEqual(short.width, 36)

        let long = layout.titleFrame(in: bounds, orbWidth: 30, titleWidth: 300, statisticsWidth: 24)
        XCTAssertEqual(long.minX, bounds.minX + 30 + layout.gap)
        XCTAssertEqual(long.maxX, bounds.maxX - 24 - layout.gap)
    }
}
