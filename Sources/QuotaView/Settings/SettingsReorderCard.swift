import AppKit
import SwiftUI
import UniformTypeIdentifiers

private struct SettingsReorderDragItem: Codable, Transferable {
    let id: String
    static let contentType = UTType(exportedAs: "com.zeh.notchgauge.settings-reorder-item", conformingTo: .data)

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: contentType)
            .visibility(.ownProcess)
    }
}

/// Hovering moves an empty slot. Only the final drop writes the user's order.
struct SettingsReorderPreview<Item: Hashable>: Equatable {
    let item: Item
    let original: [Item]
    private(set) var order: [Item]

    init(item: Item, order: [Item]) {
        self.item = item
        self.original = order
        self.order = order
    }

    mutating func update(at y: CGFloat, heights: [Item: CGFloat]) {
        guard let current = order.firstIndex(of: item) else { return }
        var top: CGFloat = 0
        var destination = 0
        for row in order {
            let height = heights[row] ?? SettingsLayoutMetrics.rowMinHeight
            if row != item && y >= top + height / 2 { destination += 1 }
            top += height + 1 // NativeSettingsDivider
        }
        if current != destination {
            order.remove(at: current)
            order.insert(item, at: destination)
        }
    }

    var target: Item? {
        order.firstIndex(of: item).map { original[$0] }
    }
}

private struct SettingsReorderDropDelegate<Item: Hashable>: DropDelegate {
    @Binding var source: Item?
    @Binding var preview: SettingsReorderPreview<Item>?
    let savedOrder: () -> [Item]
    let move: (Item, Item) -> Void
    let heights: [Item: CGFloat]

    func validateDrop(info: DropInfo) -> Bool {
        source != nil && info.hasItemsConforming(to: [SettingsReorderDragItem.contentType])
    }

    func dropEntered(info: DropInfo) { update(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: .move)
    }

    private func update(_ info: DropInfo) {
        guard let source else { return }
        var next = preview ?? SettingsReorderPreview(item: source, order: savedOrder())
        next.update(at: info.location.y, heights: heights)
        if next != preview { preview = next }
    }

    func dropExited(info: DropInfo) { preview = nil }

    func performDrop(info: DropInfo) -> Bool {
        defer { preview = nil; source = nil }
        guard validateDrop(info: info) else { return false }
        update(info)
        guard let preview, preview.original == savedOrder(), let target = preview.target else { return false }
        move(preview.item, target)
        return true
    }
}

struct SettingsReorderCard<Item: Hashable & RawRepresentable, Row: View>: View where Item.RawValue == String {
    let savedOrder: () -> [Item]
    let move: (Item, Item) -> Void
    let hint: String
    let title: (Item) -> String
    var movable: (Item) -> Bool = { _ in true }
    @ViewBuilder let content: (Item) -> Row

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragSource: Item?
    @State private var dragPreview: SettingsReorderPreview<Item>?
    @State private var rowHeights: [Item: CGFloat] = [:]

    var body: some View {
        let order = dragPreview?.order ?? savedOrder()
        NativeSettingsCard {
            ForEach(order, id: \.self) { item in
                VStack(spacing: 0) {
                    if item != order.first { NativeSettingsDivider() }
                    let isGap = dragPreview?.item == item
                    row(item)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowHeights[item] = $0 }
                        .opacity(isGap ? 0 : 1)
                        .background {
                            if isGap {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.accentColor.opacity(0.08))
                                    .padding(.horizontal, 4).padding(.vertical, 2)
                            }
                        }
                }
            }
        }
        .animation(reduceMotion ? nil : .interactiveSpring(response: 0.30, dampingFraction: 0.78), value: order)
        .onDrop(of: [SettingsReorderDragItem.contentType], delegate: SettingsReorderDropDelegate(
            source: $dragSource, preview: $dragPreview, savedOrder: savedOrder, move: move, heights: rowHeights))
        .task(id: dragSource) {
            if #available(macOS 26.0, *) { return }
            guard let source = dragSource else { return }
            // Earlier SwiftUI has no source-end callback for a cancelled native drag.
            do {
                while NSEvent.pressedMouseButtons & 1 != 0 {
                    try await Task.sleep(for: .milliseconds(120))
                }
                // Let the destination receive mouse-up before discarding its preview.
                try await Task.sleep(for: .milliseconds(120))
                if dragSource == source { clearDrag() }
            } catch { return }
        }
        .onDisappear(perform: clearDrag)
    }

    @ViewBuilder private func row(_ item: Item) -> some View {
        if movable(item) {
            draggableRow(item)
        } else {
            HStack(spacing: 8) {
                Color.clear.frame(width: 22, height: SettingsLayoutMetrics.rowMinHeight).accessibilityHidden(true)
                content(item)
            }
            .padding(.leading, SettingsLayoutMetrics.iconInset)
            .padding(.trailing, SettingsLayoutMetrics.cardInset)
        }
    }

    private func draggableRow(_ item: Item) -> some View {
        HStack(spacing: 8) {
            dragHandle(item)
            content(item)
        }
        .padding(.leading, SettingsLayoutMetrics.iconInset)
        .padding(.trailing, SettingsLayoutMetrics.cardInset)
        .background {
            // Include the row surface in the native drag image, inside the card's border.
            SettingsPalette.group.padding(1).allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onDrag {
            let provider = NSItemProvider()
            provider.register(SettingsReorderDragItem(id: item.rawValue))
            dragPreview = nil
            dragSource = item
            return provider
        }
        .modifier(SettingsReorderCancellation {
            if dragSource == item { clearDrag() }
        })
    }

    private func dragHandle(_ item: Item) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 22, height: SettingsLayoutMetrics.rowMinHeight)
            .contentShape(Rectangle())
            .help(hint)
            .accessibilityLabel(Text(title(item) + " · " + hint))
            .accessibilityAdjustableAction { direction in
                let order = savedOrder()
                guard let index = order.firstIndex(of: item) else { return }
                let destination: Int
                switch direction {
                case .increment: destination = index + 1
                case .decrement: destination = index - 1
                @unknown default: return
                }
                if order.indices.contains(destination) { move(item, order[destination]) }
            }
    }

    private func clearDrag() {
        dragPreview = nil
        dragSource = nil
    }
}

private struct SettingsReorderCancellation: ViewModifier {
    let onCancel: () -> Void

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.onDragSessionUpdated { session in
                if case let .ended(operation) = session.phase, operation != .move { onCancel() }
            }
        } else {
            content
        }
    }
}
