import AppKit
import Combine
import ImageIO
import SwiftUI
import NotchGaugeCore

// Measured from the visible native Vibe Island reference, in logical points.
// Shared metrics keep row layout, hit regions and the fixed canvas consistent.
enum IslandVibeLayout {
    static let expandedWidth: CGFloat = 680
    static let compactWidth: CGFloat = 340
    static let compactHorizontalInset: CGFloat = 20
    static let compactCameraClearance: CGFloat = 16
    static let compactOrbWidth: CGFloat = 30
    static let compactTaskGap: CGFloat = 10
    static let compactArtworkWidth: CGFloat = 20
    static let compactMediaLeadingGap: CGFloat = 7
    static let compactMediaTrailingGap: CGFloat = 9
    static let compactMediaPillWidth: CGFloat = 14
    static let compactWaveformWidth: CGFloat = 18
    static let compactMediaFontSize: CGFloat = 9.5
    static let headerHeight: CGFloat = 36
    static let footerHeight: CGFloat = IslandChromeMetrics.footerHeight
    static let outerEffectInset = CodexActivityIslandProgressBarGeometry.effectInset
    static let screenBottomClearance = outerEffectInset
    static let rowHeight: CGFloat = contentInset * 2 + textRowHeight * 2 + lineGap
    static let subagentRowHeight: CGFloat = textRowHeight + contentInset
    static let rowSpacing: CGFloat = 8
    static let rowPitch: CGFloat = rowHeight + rowSpacing
    static let minimumDetailHeight: CGFloat = rowHeight
    static let minimumTaskListViewportHeight: CGFloat = 60
    static let maximumDetailViewportHeight: CGFloat = rowHeight * 2 + rowSpacing
    static let listInset: CGFloat = 28
    static let listVerticalInset: CGFloat = 12
    static let maximumNotchLip: CGFloat = 16
    static let scrollRailWidth: CGFloat = 14
    static let scrollThumbWidth: CGFloat = 6
    static let scrollRailGap: CGFloat = 8
    // Equal visible spacing on both sides of the thumb, inside the notch lip.
    static let scrollRailTrailingInset = maximumNotchLip + scrollRailGap - (scrollRailWidth - scrollThumbWidth) / 2
    static let scrollingListTrailingInset = maximumNotchLip + scrollRailGap * 2 + scrollThumbWidth
    static let rowRadius: CGFloat = 16
    static var rowShape: RoundedRectangle { RoundedRectangle(cornerRadius: rowRadius, style: .continuous) }
    static func continuousContour(in rect: CGRect, radius: CGFloat) -> CGPath {
        RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect).cgPath
    }
    static let iconSlot: CGFloat = 34
    static let orbDiameter: CGFloat = 28
    static let contentGap: CGFloat = 12
    static let contentInset: CGFloat = 10
    static let textRowHeight: CGFloat = 18
    static let lineGap: CGFloat = 6
    static let titleFont: CGFloat = 13
    static let operationFont: CGFloat = 11
    static let metadataFont: CGFloat = 10
    static let taskActionSize: CGFloat = 24
    static let taskActionIconSize: CGFloat = 16
    static let taskActionOpticalInset = (taskActionSize - taskActionIconSize) / 2
}

struct IslandCompactLayout {
    let gap: CGFloat
    let leading: CGFloat
    let trailing: CGFloat

    var width: CGFloat { gap + leading + trailing + 2 * IslandVibeLayout.compactHorizontalInset }
    var cameraOffset: CGFloat { (leading - trailing) / 2 }

    func rect(centerX: CGFloat, y: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: centerX - gap / 2 - leading - IslandVibeLayout.compactHorizontalInset,
               y: y, width: width, height: height)
    }
}

struct IslandCompactActivitySymbol: View {
    @ObservedObject var state: IslandBoardState

    var body: some View {
        IslandSmallActivityOrb(visualState: state.compactVisualState,
            playback: state.playback && state.compact && state.focusedTask.map(IslandBoardState.playsOrb) == true)
            .frame(width: IslandVibeLayout.compactOrbWidth)
            .accessibilityHidden(true)
    }
}

// One optical alignment and hit region for every expanded-page toolbar.
enum IslandChromeMetrics {
    static let horizontalInset: CGFloat = 28
    static let labelInset: CGFloat = 8
    static let buttonSize: CGFloat = 24
    static let fontSize: CGFloat = 12
    static let iconFont = Font.system(size: 11, weight: .semibold)
    static let quotaRingDiameter: CGFloat = 12
    static let quotaRingLineWidth: CGFloat = 2
    static let quotaRingLeadingInset = (buttonSize - quotaRingDiameter) / 2
    static let bottomInset: CGFloat = 12
    static let footerHeight = buttonSize + bottomInset
    static let font = Font.system(size: fontSize, weight: .medium)
    static let navigationFont = Font.system(size: fontSize, weight: .regular)
    static let providerIconDiameter: CGFloat = 16
    static let providerLeadingInset = (buttonSize - providerIconDiameter) / 2
    static let providerTrailingInset: CGFloat = 12
}

private struct IslandGlassActiveKey: EnvironmentKey {
    static let defaultValue = true
}
private struct IslandLiquidGlassEnabledKey: EnvironmentKey {
    static let defaultValue = true
}
private struct IslandGlassColorSchemeKey: EnvironmentKey {
    static let defaultValue = ColorScheme.dark
}
extension EnvironmentValues {
    var islandGlassColorScheme: ColorScheme {
        get { self[IslandGlassColorSchemeKey.self] }
        set { self[IslandGlassColorSchemeKey.self] = newValue }
    }
    var islandLiquidGlassEnabled: Bool {
        get { self[IslandLiquidGlassEnabledKey.self] }
        set { self[IslandLiquidGlassEnabledKey.self] = newValue }
    }
    var islandGlassActive: Bool {
        get { self[IslandGlassActiveKey.self] }
        set { self[IslandGlassActiveKey.self] = newValue }
    }
}

/// Follow the application's system appearance, independently of the dark settings
/// window. One public AppKit observation, with no polling or preference writes.
@MainActor
final class IslandSystemAppearance: ObservableObject {
    static let shared = IslandSystemAppearance()
    @Published private(set) var colorScheme: ColorScheme
    private var observation: NSKeyValueObservation?

    private init() {
        colorScheme = NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
        observation = NSApplication.shared.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                let scheme: ColorScheme = NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
                if self?.colorScheme != scheme { self?.colorScheme = scheme }
            }
        }
    }
}

struct IslandGlassAppearanceContext: ViewModifier {
    var appearance: AppPreferences.IslandGlassAppearance
    var material: AppPreferences.IslandMaterial
    @ObservedObject private var system = IslandSystemAppearance.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    func body(content: Content) -> some View {
        content.environment(\.islandGlassColorScheme,
            appearance.colorScheme(system: system.colorScheme, material: material, reduceTransparency: reduceTransparency))
    }
}

/// Apply the scoped glass appearance to exposed controls.
struct IslandGlassColorScheme: ViewModifier {
    @Environment(\.islandGlassColorScheme) private var scheme
    func body(content: Content) -> some View { content.environment(\.colorScheme, scheme) }
}

/// Explicit foreground for nonactivating panels; the scoped appearance is still
/// resolved from the system, but foreground brightness never depends on focus.
struct IslandGlassForeground: ViewModifier {
    @Environment(\.islandGlassColorScheme) private var scheme
    func body(content: Content) -> some View {
        content.foregroundStyle((scheme == .light ? Color.black : .white).opacity(0.86))
    }
}

// Shared native material: static styling, system batching, no per-frame work.
// Applied to cards and controls; chart cells and task archive icons stay plain.
struct IslandGlassSurface<Outline: InsettableShape>: ViewModifier {
    let outline: Outline
    var tint: Color = .black.opacity(0.28)
    var solidTint: Color = Color(white: 0.14)
    var clearSurface = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.islandGlassActive) private var active
    @Environment(\.islandLiquidGlassEnabled) private var liquidGlassEnabled
    @Environment(\.islandMinimal) private var minimal
    @Environment(\.self) private var environment
    private var usesSolidFill: Bool { reduceTransparency || !liquidGlassEnabled }
    @available(macOS 26.0, *)
    private var material: Glass {
        guard active && !usesSolidFill else { return .identity }
        // Discard charcoal backings, preserving selection and action colors.
        let color = tint.resolve(in: environment)
        if max(color.red, color.green, color.blue) <= 0.2 { return .clear }
        return Glass.clear.tint(tint)
    }
    @ViewBuilder func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            // Keep the content/anchor identity when a page becomes hidden.
            // Identity disables the material without replacing the card subtree.
            content
                .glassEffect(material, in: outline)
                .background {
                    if active && usesSolidFill { outline.fill(solidTint) }
                }
                .overlay {
                    if active && !usesSolidFill {
                        // Keep the center clear. Catch light only along the rim.
                        outline.strokeBorder(
                            LinearGradient(stops: [
                                .init(color: .white.opacity(0.68), location: 0),
                                .init(color: .white.opacity(0.16), location: 0.29),
                                .init(color: .clear, location: 0.46),
                                .init(color: .black.opacity(0.13), location: 0.72),
                                .init(color: .white.opacity(0.50), location: 1)
                            ], startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false).accessibilityHidden(true)
                    } else if active {
                        outline.strokeBorder(.white.opacity(reduceTransparency ? 0.30 : (minimal ? 0.035 : 0.12)), lineWidth: 0.5).allowsHitTesting(false)
                    }
                }
        } else {
            content.background {
                if active {
                    if usesSolidFill { outline.fill(solidTint) }
                    else if clearSurface { outline.fill(.ultraThinMaterial) }
                    else { outline.fill(.ultraThinMaterial).overlay(outline.fill(tint.opacity(0.12))) }
                }
            }
            .overlay {
                if active {
                    outline.strokeBorder(.white.opacity(reduceTransparency ? 0.30 : (minimal ? 0.035 : 0.24)), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

extension View {
    func islandGlass<Outline: InsettableShape>(_ outline: Outline, tint: Color = .black.opacity(0.28), solidTint: Color = Color(white: 0.14), clearSurface: Bool = false) -> some View {
        modifier(IslandGlassSurface(outline: outline, tint: tint, solidTint: solidTint, clearSurface: clearSurface))
    }

    func islandControlPanelGlass() -> some View {
        let fill = Color(white: 0.075)
        return islandGlass(RoundedRectangle(cornerRadius: 14, style: .continuous),
            tint: .clear, solidTint: fill)
    }
}

// Footer controls share the clear material of the board.
struct IslandFooterLabel: ViewModifier {
    @Environment(\.islandGlassActive) private var active
    @Environment(\.islandLiquidGlassEnabled) private var liquidGlassEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let label = content.padding(.horizontal, IslandChromeMetrics.labelInset)
        if #available(macOS 26.0, *), liquidGlassEnabled && !reduceTransparency {
            label.foregroundStyle(Color.islandInk(.white)).frame(height: IslandChromeMetrics.buttonSize)
                .glassEffect(active ? .clear : .identity, in: Capsule())
        } else {
            label.modifier(IslandGlassForeground())
        }
    }
}

struct IslandChromeFooter<Leading: View, Trailing: View>: View {
    let leading: Leading
    let trailing: Trailing
    init(@ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.leading = leading(); self.trailing = trailing()
    }
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            leading.modifier(IslandFooterLabel())
            Spacer(minLength: 8)
            trailing
        }.font(IslandChromeMetrics.font)
            .frame(height: IslandChromeMetrics.buttonSize)
            .padding(.horizontal, IslandChromeMetrics.horizontalInset)
            .padding(.bottom, IslandChromeMetrics.bottomInset)
            .modifier(IslandGlassColorScheme())
    }
}

// Keep the toolbar reachable when restored cards exceed the display height.
struct IslandPageLayout<Content: View, Footer: View>: View {
    let maximumHeight: CGFloat?
    let onHeightChange: (CGFloat) -> Void
    let content: Content
    let footer: Footer
    @State private var contentHeight: CGFloat = 400
    init(maximumHeight: CGFloat?, onHeightChange: @escaping (CGFloat) -> Void,
         @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.maximumHeight = maximumHeight; self.onHeightChange = onHeightChange
        self.content = content(); self.footer = footer()
    }
    private var measuredContent: some View {
        content.fixedSize(horizontal: false, vertical: true)
            .background { GeometryReader { proxy in
                Color.clear.preference(key: IslandPageContentHeightKey.self, value: proxy.size.height)
            } }
            .onPreferenceChange(IslandPageContentHeightKey.self) {
                if $0.isFinite && $0 > 0 { contentHeight = ceil($0) }
            }
    }
    var body: some View {
        VStack(spacing: 10) {
            if let maximumHeight {
                ScrollView(.vertical) { measuredContent }
                    .scrollIndicators(.automatic)
                    .frame(height: min(contentHeight, max(0, maximumHeight - IslandChromeMetrics.footerHeight - 10)))
            } else { measuredContent }
            footer
        }.fixedSize(horizontal: false, vertical: true)
            .background { GeometryReader { proxy in
                Color.clear.preference(key: IslandPageHeightKey.self, value: proxy.size.height)
            } }
            .onPreferenceChange(IslandPageHeightKey.self, perform: onHeightChange)
    }
}
private struct IslandPageContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
private struct IslandPageHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

@MainActor
enum IslandProviderIcon {
    private static var bundle: Bundle {
        #if SWIFT_PACKAGE
        Bundle.module
        #else
        Bundle.main
        #endif
    }
    // The bundled 2048px artwork only appears in small task/settings tiles.
    // Decode a reusable thumbnail without retaining the full bitmap.
    static let image: NSImage? = {
        guard let url = bundle.url(forResource: "CodexProviderIcon", withExtension: "png") else { return nil }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let icon = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: 128
              ] as CFDictionary) else { return NSImage(contentsOf: url) }
        return NSImage(cgImage: icon, size: .zero)
    }()
    private static func catalogImage(_ name: NSImage.Name) -> NSImage? {
        // Local builds may keep the compiled catalog in the main app bundle.
        bundle.image(forResource: name) ?? Bundle.main.image(forResource: name)
    }
    static let codexMark = catalogImage("CodexProviderMark")
    static let claudeImage = catalogImage("ClaudeProviderIcon")
    static let claudeApplicationIcon = catalogImage("ClaudeApplicationIcon")
    private static let dshBrandMark = catalogImage("DSHProviderMark")
    private static let kimiApplicationIcon = catalogImage("KimiCodeProviderIcon")
    private static let antigravityIcon = catalogImage("AntigravityApplicationIcon")
    static func settingsMark(for provider: IslandAgentProvider) -> NSImage? {
        switch provider {
        case .codex: image
        case .claudeCode: claudeApplicationIcon
        case .dsh: dshBrandMark
        case .magpie: magpieIcon
        case .kimiCode: kimiApplicationIcon
        case .cursor: catalogImage("CursorProviderMark")
        case .geminiCLI: catalogImage("GeminiCLIProviderMark")
        case .antigravity: antigravityIcon
        case .openCode: catalogImage("OpenCodeProviderMark")
        case .copilotCLI: catalogImage("CopilotCLIProviderMark")
        case .devinDesktop, .devinCLI: catalogImage("DevinProviderMark")
        }
    }
    private static let magpieIcon: NSImage? = {
        let app = "/Applications/magpie.app"
        if FileManager.default.fileExists(atPath: app) { return NSWorkspace.shared.icon(forFile: app) }
        return NSImage(systemSymbolName: "bird.fill", accessibilityDescription: "Magpie")
    }()
    static let dshImage = NSImage(systemSymbolName: "terminal.fill", accessibilityDescription: "DSH")
    static let kimiImage = NSImage(systemSymbolName: "k.circle.fill", accessibilityDescription: "Kimi Code")
    static func image(for provider: IslandAgentProvider) -> NSImage? {
        switch provider { case .codex: image; case .claudeCode: claudeApplicationIcon; case .dsh: dshImage; case .kimiCode: kimiImage
        case .magpie, .cursor, .geminiCLI, .openCode, .antigravity, .copilotCLI, .devinDesktop, .devinCLI: settingsMark(for: provider)
        }
    }
    static func usageMark(for provider: IslandAgentProvider) -> NSImage? {
        provider == .codex ? codexMark : claudeImage
    }
}

// Estimate the area behind the island from the local desktop image only.
struct IslandWallpaperRegion: Equatable {
    let screen: CGRect
    let centerX: CGFloat
    let size: CGSize
    let shade: Double

    func crop(image: CGSize) -> CGRect {
        guard screen.width > 0, screen.height > 0 else { return .zero }
        let scale = min(image.width / screen.width, image.height / screen.height)
        let center = image.width / 2 + (centerX - screen.midX) * scale
        return CGRect(x: center - size.width * scale / 2, y: (image.height - screen.height * scale) / 2,
                      width: size.width * scale, height: size.height * scale)
            .integral.intersection(CGRect(origin: .zero, size: image))
    }

    static func prefersBlack(red: Double, green: Double, blue: Double) -> Bool {
        func linear(_ x: Double) -> Double { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let y = 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        return (y + 0.05) / 0.05 >= 1.05 / (y + 0.05)
    }
}

actor IslandWallpaperInk {
    static let shared = IslandWallpaperInk()
    private var cached: (url: URL, date: Date?, image: CGImage)?

    func prefersBlack(url: URL, region: IslandWallpaperRegion) -> Bool? {
        guard url.isFileURL else { return nil }
        let date = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if cached?.url != url || cached?.date != date {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 160
                  ] as CFDictionary) else { return nil }
            cached = (url, date, image)
        }
        guard let image = cached?.image,
              let crop = image.cropping(to: region.crop(image: CGSize(width: image.width, height: image.height))),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: 12, height: 8, bitsPerComponent: 8, bytesPerRow: 48,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 12, height: 8))
        var bright = 0
        for i in 0..<96 {
            let factor = (1 - region.shade * (Double(i / 12) + 0.5) / 8) / 255
            if IslandWallpaperRegion.prefersBlack(red: Double(data[i*4]) * factor,
                green: Double(data[i*4+1]) * factor, blue: Double(data[i*4+2]) * factor) { bright += 1 }
        }
        return bright >= 48
    }
}

extension EnvironmentValues {
    @Entry var islandAdaptiveInk: ColorScheme? = nil
}

struct IslandBoardInk: ViewModifier {
    let expandedGlass: Bool
    var region: IslandWallpaperRegion? = nil
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject private var system = IslandSystemAppearance.shared
    @State private var black: Bool?

    func body(content: Content) -> some View {
        let active = expandedGlass && !reduceTransparency
        let light = active && (black ?? (system.colorScheme == .light))
        let scheme: ColorScheme = light ? .light : .dark
        content.foregroundStyle(light ? Color.black : .white)
            .environment(\.colorScheme, scheme)
            .environment(\.islandGlassColorScheme, scheme)
            .environment(\.islandAdaptiveInk, active ? scheme : nil)
            .task(id: active ? region : nil) {
                guard active, let region else { return }
                while !Task.isCancelled {
                    let screen = NSScreen.screens.first { $0.frame == region.screen }
                    var next: Bool?
                    if let screen, let url = NSWorkspace.shared.desktopImageURL(for: screen) {
                        next = await IslandWallpaperInk.shared.prefersBlack(url: url, region: region)
                    }
                    guard !Task.isCancelled else { return }
                    if next != black { black = next }
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                }
            }
    }
}

extension Color {
    static func islandInk(_ dark: Color) -> Color {
        islandContrast(light: .black, dark: dark)
    }

    static func islandContrast(light: NSColor, dark: Color) -> Color {
        let fallback = NSColor(dark)
        return Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? light : fallback
        })
    }
}

enum IslandBoardStyle {
    static let secondary = Color.islandInk(Color(nsColor: IslandTextPalette.secondary))
    static let muted = Color.islandInk(Color(nsColor: IslandTextPalette.muted))
    static let attention = Color(nsColor: CodexActivityIslandConfirmationReminderContract.approvalColor)
    static let confirmationHighlight = attention
    static let failure = Color(nsColor: .init(srgbRed: 0.95, green: 0.43, blue: 0.42, alpha: 1))
    static func compactStatusColor(_ state: CodexActivityVisualState) -> Color? {
        switch state {
        case .working: Color(red: 0.28, green: 0.94, blue: 0.84)
        case .thinking: Color(red: 0.75, green: 0.65, blue: 1)
        case .awaitingConfirmation: attention
        case .completed: Color(red: 0.36, green: 0.80, blue: 0.55)
        case .error: failure
        case .disconnectedCodex, .unavailable: muted
        default: nil
        }
    }
    static func statusColor(_ state: CodexActivityVisualState) -> Color {
        // Color marks a need for attention; ordinary state names use the text hierarchy.
        switch state {
        case .awaitingConfirmation: attention
        case .error: failure
        case .completed: Color(red: 0.36, green: 0.80, blue: 0.55)
        case .unavailable, .disconnectedCodex, .standby: muted
        case .thinking, .working: compactStatusColor(state) ?? Color(white: 0.92)
        case .compactingContext: Color(white: 0.82)
        }
    }
    static func attentionColor(for tasks: [CodexMultitaskRenderTask]) -> Color {
        if tasks.contains(where: { $0.renderState.visualState == .error }) { return failure }
        if tasks.contains(where: { $0.renderState.visualState == .awaitingConfirmation }) { return attention }
        return secondary
    }
    static func quotaColor(for percent: Int?) -> Color {
        switch CodexActivityQuotaRingContract.riskBand(for: percent) {
        case .healthy: secondary
        case .warning: attention
        case .critical: failure
        case .unavailable: muted
        }
    }
    static func icon(_ state: CodexActivityVisualState) -> String {
        switch state {
        case .completed: "checkmark"
        case .awaitingConfirmation: "hand.raised.fill"
        case .error: "exclamationmark"
        case .unavailable: "questionmark"
        case .compactingContext: "arrow.triangle.2.circlepath"
        default: "sparkle"
        }
    }
}

struct IslandQuotaRing: View {
    let remainingPercent: Int?
    var body: some View {
        let fraction = CGFloat(min(100, max(0, remainingPercent ?? 0))) / 100
        let color = Color(nsColor: CodexActivityQuotaRingContract.color(for: remainingPercent))
        ZStack {
            Circle().stroke(Color(white: 0.18), lineWidth: IslandChromeMetrics.quotaRingLineWidth)
            Circle().trim(from: 0, to: fraction)
                .stroke(color, style: StrokeStyle(lineWidth: IslandChromeMetrics.quotaRingLineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }.padding(IslandChromeMetrics.quotaRingLineWidth / 2)
            .frame(width: IslandChromeMetrics.quotaRingDiameter, height: IslandChromeMetrics.quotaRingDiameter).accessibilityHidden(true)
    }
}

// Shared footer actions avoid the camera safe area and retain one order on every page.
struct IslandUtilityActions: View {
    @ObservedObject var state: IslandBoardState
    var body: some View {
        HStack(spacing: 4) {
            Button {
                Task { await state.refreshUsage() }
            } label: {
                Group {
                    if state.isRefreshingUsage { ProgressView().controlSize(.mini) }
                    else { Image(systemName: "arrow.clockwise").font(IslandChromeMetrics.iconFont) }
                }.frame(width: IslandChromeMetrics.buttonSize, height: IslandChromeMetrics.buttonSize).contentShape(Rectangle())
            }
            .disabled(state.isRefreshingUsage || state.onRefreshUsage == nil)
            .accessibilityLabel(state.isRefreshingUsage ? state.text("刷新中", "Refreshing") : state.text("刷新用量", "Refresh usage"))
            .help(state.text("刷新用量", "Refresh usage"))
            Button { state.onOpenSettings?() } label: {
                Image(systemName: "gearshape").font(IslandChromeMetrics.iconFont).frame(width: IslandChromeMetrics.buttonSize, height: IslandChromeMetrics.buttonSize).contentShape(Rectangle())
            }
            .disabled(state.onOpenSettings == nil)
            .accessibilityLabel(state.text("设置", "Settings"))
            .help(state.text("打开设置，右键切换场景或勿扰", "Open settings. Right-click for scenes and quiet periods."))
            .contextMenu { IslandQuickMenu(state: state) }
        }
        .font(IslandChromeMetrics.font)
        .buttonStyle(IslandGroupedButtonStyle())
        .padding(.horizontal, 2)
        .islandControlPanelGlass()
        .fixedSize(horizontal: true, vertical: false)
    }
}

private struct IslandGroupedButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Circle().fill(.primary.opacity(configuration.isPressed ? 0.18 : hovered && enabled ? 0.10 : 0)))
            .opacity(enabled ? 1 : 0.55)
            .islandPressFeedback(configuration.isPressed, reduceMotion: reduceMotion)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .onHover { hovered = $0 }
    }
}

struct IslandUtilityButtonStyle: ButtonStyle {
    var clearSurface = true
    var adaptsToBackdrop = false
    @Environment(\.islandGlassActive) private var glassActive
    @Environment(\.islandLiquidGlassEnabled) private var liquidGlassEnabled
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        Group {
            if #available(macOS 26.0, *), adaptsToBackdrop && liquidGlassEnabled && !reduceTransparency {
                configuration.label
                    .foregroundStyle(Color.islandInk(.white))
                    .glassEffect(glassActive ? .clear : .identity, in: Capsule())
            } else {
                let ink: Color = colorScheme == .light ? .black : .white
                let glassTint: Color = clearSurface ? .white.opacity(colorScheme == .light ? 0.22 : 0.04) : .black.opacity(0.28)
                configuration.label
                    .foregroundStyle(ink)
                    .tint(ink)
                    .islandGlass(Capsule(), tint: glassTint, clearSurface: clearSurface)
            }
        }
                .islandPressFeedback(configuration.isPressed, reduceMotion: reduceMotion)
            .contentShape(Capsule())
            .brightness(configuration.isPressed ? -0.08 : hovered ? 0.05 : 0)
            .opacity(isEnabled ? 1 : 0.4)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
            .onHover { hovered = isEnabled && $0 }
            .onChange(of: isEnabled) { _, enabled in if !enabled { hovered = false } }
            .onDisappear { hovered = false }
    }
}

extension View {
    func islandPressFeedback(_ pressed: Bool, reduceMotion: Bool) -> some View {
        animation(reduceMotion ? nil : .easeOut(duration: pressed ? 0.07 : 0.13)) {
            $0.scaleEffect(pressed && !reduceMotion ? 0.96 : 1)
        }
    }
}

extension EnvironmentValues {
    @Entry var islandMinimal = false
    @Entry var islandHoveredTaskID: Int? = nil
    @Entry var islandPendingSince: Date? = nil
}

struct IslandQuickMenu: View {
    @ObservedObject var state: IslandBoardState
    @ObservedObject private var attention = IslandAttentionController.shared

    var body: some View {
        let copy = AppCopy(language: state.language)
        Menu(copy.text("场景", "Scene")) {
            ForEach(IslandScene.allCases) { scene in
                Button { state.onSceneChange?(scene) } label: {
                    if scene == state.scene {
                        Label(scene.title(copy), systemImage: "checkmark")
                    } else {
                        Text(scene.title(copy))
                    }
                }
            }
        }
        Menu(copy.text("临时勿扰", "Do not disturb")) {
            if let until = attention.quietUntil, attention.isSnoozed() {
                Text(until.formatted(date: .abbreviated, time: .shortened))
                Button(copy.text("结束勿扰", "End quiet period")) { attention.cancelSnooze() }
                Divider()
            }
            ForEach(IslandQuietPeriod.allCases, id: \.self) { period in
                Button(period.title(copy: copy)) { attention.snooze(period) }
            }
        }
        Divider()
        Button(copy.text("设置", "Settings")) { state.onOpenSettings?() }
    }
}
