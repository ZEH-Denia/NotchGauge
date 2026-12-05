import AppKit
import SwiftUI

struct IslandHiddenMenuBarLayout {
    static let buttonSize: CGFloat = 28
    static let iconSize: CGFloat = 16
    static let gap: CGFloat = 4
    static let horizontalInset: CGFloat = 8
    static let verticalInset: CGFloat = 6
    static let bottomSpacing: CGFloat = 8

    let count: Int
    let columns: Int
    let visibleRowCount: Int
    let stripWidth: CGFloat

    init(count: Int, width: CGFloat, availableHeight: CGFloat) {
        self.count = count
        stripWidth = width.isFinite ? max(0, width) : 0
        guard count > 0, width.isFinite, availableHeight.isFinite,
              width >= 2 * Self.horizontalInset + Self.buttonSize,
              availableHeight >= Self.bottomSpacing + 2 * Self.verticalInset + Self.buttonSize else {
            columns = 0
            visibleRowCount = 0
            return
        }
        columns = Int(min(CGFloat(count), (width - 2 * Self.horizontalInset + Self.gap) / (Self.buttonSize + Self.gap)))
        let rowCapacity = Int(min(3, (availableHeight - Self.bottomSpacing - 2 * Self.verticalInset + Self.gap) / (Self.buttonSize + Self.gap)))
        visibleRowCount = min(1 + (count - 1) / columns, rowCapacity)
    }

    var rows: [Range<Int>] {
        guard columns > 0 else { return [] }
        return stride(from: 0, to: count, by: columns).map { $0..<($0 + min(columns, count - $0)) }
    }

    var scrolls: Bool { visibleRowCount > 0 && 1 + (count - 1) / columns > visibleRowCount }
    var viewportHeight: CGFloat { CGFloat(visibleRowCount) * Self.buttonSize + CGFloat(max(0, visibleRowCount - 1)) * Self.gap }
    var height: CGFloat { visibleRowCount == 0 ? 0 : viewportHeight + 2 * Self.verticalInset + Self.bottomSpacing }
}

struct IslandHiddenMenuBarItem: Identifiable {
    let owner: SystemMenuBar.Owner
    let index: Int
    let icon: NSImage?

    var id: String { "\(owner.bundleID):\(index)" }
}

struct IslandHiddenMenuBarStrip: View {
    let items: [IslandHiddenMenuBarItem]
    let layout: IslandHiddenMenuBarLayout
    let copy: AppCopy
    let open: (IslandHiddenMenuBarItem) -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Group {
            if layout.scrolls {
                ScrollView { rows }.scrollIndicators(.automatic)
            } else {
                rows
            }
        }
        .frame(height: layout.viewportHeight)
        .padding(.vertical, IslandHiddenMenuBarLayout.verticalInset)
        .frame(width: layout.stripWidth)
        .background {
            ZStack {
                if !reduceTransparency { shape.fill(.ultraThinMaterial) }
                shape.fill(Color(red: 9 / 255, green: 7 / 255, blue: 10 / 255).opacity(reduceTransparency ? 1 : 0.88))
            }
            .shadow(color: .black.opacity(0.65), radius: 15, x: 0, y: 18)
        }
        .overlay {
            shape.strokeBorder(Color(red: 90 / 255, green: 88 / 255, blue: 90 / 255).opacity(0.38))
                .allowsHitTesting(false)
        }
        .padding(.bottom, IslandHiddenMenuBarLayout.bottomSpacing)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(copy.text("隐藏的菜单栏图标", "Hidden Menu Bar Icons"))
    }

    private var rows: some View {
        VStack(spacing: IslandHiddenMenuBarLayout.gap) {
            ForEach(layout.rows, id: \.lowerBound) { row in
                HStack(spacing: IslandHiddenMenuBarLayout.gap) {
                    ForEach(items[row]) { item in
                        let title = item.owner.itemCount == 1 ? item.owner.name
                            : copy.text("\(item.owner.name) · 图标 \(item.index + 1)", "\(item.owner.name) · Icon \(item.index + 1)")
                        IslandHiddenMenuBarButton(item: item, title: title) { open(item) }
                            .accessibilityHint(copy.text("打开原菜单", "Open original menu"))
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, IslandHiddenMenuBarLayout.horizontalInset)
    }
}

private struct IslandHiddenMenuBarButton: View {
    let item: IslandHiddenMenuBarItem
    let title: String
    let open: () -> Void

    @State private var hovered = false
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: open) {
            Group {
                if let icon = item.icon { Image(nsImage: icon).resizable().scaledToFit() }
                else { Image(systemName: "app").font(.system(size: IslandHiddenMenuBarLayout.iconSize)) }
            }
            .frame(width: IslandHiddenMenuBarLayout.iconSize, height: IslandHiddenMenuBarLayout.iconSize)
            .accessibilityHidden(true)
        }
        .buttonStyle(IslandHiddenMenuBarButtonStyle(hovered: hovered, focused: focused))
        .focused($focused)
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct IslandHiddenMenuBarButtonStyle: ButtonStyle {
    let hovered: Bool
    let focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let fill = configuration.isPressed ? Color(red: 23 / 255, green: 21 / 255, blue: 24 / 255)
            : (hovered || focused) ? Color(red: 33 / 255, green: 31 / 255, blue: 34 / 255) : .clear
        return configuration.label
            .foregroundStyle(Color(white: hovered || focused ? 238 / 255 : 204 / 255))
            .frame(width: IslandHiddenMenuBarLayout.buttonSize, height: IslandHiddenMenuBarLayout.buttonSize)
            .background(fill, in: shape)
            .overlay { if focused { shape.strokeBorder(Color(white: 0.39), lineWidth: 1.5).allowsHitTesting(false) } }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
    }
}
