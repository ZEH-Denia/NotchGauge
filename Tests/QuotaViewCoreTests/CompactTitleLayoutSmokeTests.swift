import AppKit
import SwiftUI
import XCTest
@testable import NotchGauge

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

    func testCompactStatusHasAFloorAndLongLabelsHaveACeiling() {
        _ = NSApplication.shared
        let board = IslandBoardState()
        var display = IslandLiveStore().display(english: true, remaining: 100, enabled: true, privacy: false)
        display.automaticPopupEnabled = false
        func layout(for title: String) -> IslandCompactLayout {
            display.state.tasks = [.init(id: 1, renderState: .init(visualState: .thinking,
                approximateProgressFraction: nil, windowTitle: "Task", statusTitle: "Thinking", operation: "",
                accessibilityLabel: "Task"), compactStatusTitle: title)]
            board.update(display, reduceMotion: true)
            return board.compactLayout
        }
        let empty = layout(for: "")
        let short = layout(for: "A")
        let long = layout(for: String(repeating: "A long status ", count: 40))
        XCTAssertEqual(empty.leading, short.leading)
        XCTAssertGreaterThanOrEqual(short.leading, 30 + 10 + 36)
        XCTAssertGreaterThanOrEqual(short.trailing, 36)
        XCTAssertGreaterThan(long.leading, short.leading)
        XCTAssertLessThan(long.leading, 150)
        XCTAssertEqual(long.trailing, short.trailing)
    }
}
