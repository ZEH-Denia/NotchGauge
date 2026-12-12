import AppKit
import Combine
import SwiftUI
import NotchGaugeCore

// Geometry uses NSScreen's public safe/auxiliary regions, not model-specific sizes.
struct IslandNotchGeometry: Equatable {
    let screenFrame: CGRect
    let usableBottomY: CGFloat
    let cameraWidth: CGFloat
    let centerX: CGFloat
    let bandHeight: CGFloat
    let isSimulated: Bool
    var hasCamera: Bool { cameraWidth > 0 }
    var compactWidth: CGFloat { hasCamera && !isSimulated ? cameraWidth + 280 : IslandVibeLayout.compactWidth }
    var maximumExpandedWidth: CGFloat {
        min(max(IslandVibeLayout.expandedWidth, compactWidth + 64), screenFrame.width - 48)
    }
    var minimumExpandedWidth: CGFloat {
        // 144 pt of usable toolbar space on each side, plus insets and camera clearance.
        min(maximumExpandedWidth, max(CGFloat(AppPreferences.IslandExpandedWidth.range.lowerBound), cameraWidth + 360))
    }
    func expandedWidth(preferred: Double) -> CGFloat {
        let requested = AppPreferences.IslandExpandedWidth.normalized(preferred)
        if requested == AppPreferences.IslandExpandedWidth.defaultValue { return maximumExpandedWidth }
        return min(maximumExpandedWidth, max(minimumExpandedWidth, CGFloat(requested)))
    }
    var maximumExpandedHeight: CGFloat { max(0, screenFrame.maxY - usableBottomY - IslandVibeLayout.screenBottomClearance) }
    init(frame: CGRect, safeTop: CGFloat = 0, left: CGRect? = nil, right: CGRect? = nil, simulated: Bool = false, visibleFrame: CGRect? = nil) {
        screenFrame = frame
        // Keep the top attached to the display edge, reserving only the Dock/bottom clearance.
        usableBottomY = max(frame.minY, min(frame.maxY, visibleFrame?.minY ?? frame.minY))
        isSimulated = simulated
        if safeTop > 0, let left, let right, right.minX > left.maxX {
            cameraWidth = right.minX - left.maxX
            centerX = (left.maxX + right.minX) / 2
            bandHeight = simulated ? safeTop : max(32, safeTop)
        } else {
            cameraWidth = 0; centerX = frame.midX; bandHeight = 30
        }
    }
    static func simulated(in frame: CGRect, visibleFrame: CGRect? = nil) -> Self {
        // Fit the mock camera inside the existing 340 x 30 compact island.
        let halfWidth = (frame.width - 96) / 2
        return Self(frame: frame, safeTop: 30,
            left: CGRect(x: frame.minX, y: frame.maxY - 30, width: halfWidth, height: 30),
            right: CGRect(x: frame.midX + 48, y: frame.maxY - 30, width: halfWidth, height: 30),
            simulated: true, visibleFrame: visibleFrame)
    }
}

// One continuous silhouette grows from the display edge. Hardware avoidance
// belongs to the content layout, not a narrow neck above a separate wide tray.
struct IslandNotchShape: Shape {
    var bottomRadius: CGFloat
    var animatableData: CGFloat {
        get { bottomRadius }
        set { bottomRadius = newValue }
    }
    func radii(in rect: CGRect) -> (lip: CGFloat, bottom: CGFloat) {
        let w = rect.width, h = rect.height
        // Vibe Island's visible reference uses small concave top corners and
        // larger convex bottom corners. Scale both continuously on expansion.
        let lip = min(bottomRadius * 2 / 3, min(IslandVibeLayout.maximumNotchLip, min(w / 6, h / 3)))
        let bottom = min(bottomRadius, min((w - lip * 2) / 2, h / 2))
        return (lip, bottom)
    }
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let (lip, bottom) = radii(in: rect)
        let arc: CGFloat = 0.5522847498
        var p = Path()
        p.move(to: CGPoint(x: 0, y: 0))
        p.addLine(to: CGPoint(x: w, y: 0))
        // Small concave upper corners join the screen, with no horizontal shelf.
        p.addCurve(to: CGPoint(x: w - lip, y: lip), control1: CGPoint(x: w - lip * arc, y: 0), control2: CGPoint(x: w - lip, y: lip * (1 - arc)))
        p.addLine(to: CGPoint(x: w - lip, y: h - bottom))
        p.addCurve(to: CGPoint(x: w - lip - bottom, y: h), control1: CGPoint(x: w - lip, y: h - bottom * (1 - arc)), control2: CGPoint(x: w - lip - bottom * (1 - arc), y: h))
        p.addLine(to: CGPoint(x: lip + bottom, y: h))
        p.addCurve(to: CGPoint(x: lip, y: h - bottom), control1: CGPoint(x: lip + bottom * (1 - arc), y: h), control2: CGPoint(x: lip, y: h - bottom * (1 - arc)))
        p.addLine(to: CGPoint(x: lip, y: lip))
        p.addCurve(to: CGPoint(x: 0, y: 0), control1: CGPoint(x: lip, y: lip * (1 - arc)), control2: CGPoint(x: lip * arc, y: 0))
        p.closeSubpath(); return p
    }
}

enum IslandSurfaceMotion {
    static var timingFunction: CAMediaTimingFunction {
        CAMediaTimingFunction(name: .linear)
    }

    // Let the outgoing text clear first. Geometry and masks keep the same linear clock.
    static func contentTiming(appearing: Bool) -> CAMediaTimingFunction {
        appearing ? CAMediaTimingFunction(controlPoints: 0.44, 0, 0.38, 1)
                  : CAMediaTimingFunction(controlPoints: 0.20, 0.72, 0.34, 1)
    }
}

// Only this lightweight backdrop tree animates its layout. Task/approval content
// and the native window keep their final frames throughout a transition.
@MainActor
private final class IslandGlassGeometry: ObservableObject {
    struct Value: Equatable {
        var rect: CGRect
        var radius: CGFloat
        var compact: Bool
    }
    @Published private(set) var value: Value
    @Published private(set) var degree: Double
    @Published private(set) var generation = 0
    private var animationDeadline: CFTimeInterval = 0

    init(value: Value, degree: Double) {
        self.value = value
        self.degree = degree
    }

    func update(value: Value, degree: Double, duration: Double?) {
        if self.degree != degree { self.degree = degree }
        if let duration {
            guard self.value != value else { return }
            // Stable identity lets SwiftUI retarget from the current interpolated
            // geometry, including an immediate reversal before the first ends.
            animationDeadline = CACurrentMediaTime() + duration
            withAnimation(.linear(duration: duration)) { self.value = value }
        } else {
            let wasAnimating = animationDeadline > CACurrentMediaTime()
            guard self.value != value || wasAnimating else { return }
            animationDeadline = 0
            var transaction = Transaction(animation: nil)
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                self.value = value
                // Snap only when motion is explicitly disabled or the window
                // geometry changes; normal page changes never reset identity.
                if wasAnimating { generation &+= 1 }
            }
        }
    }

    func stop() {
        guard animationDeadline > CACurrentMediaTime() else { return }
        animationDeadline = 0
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { generation &+= 1 }
    }

}

/// Uses the existing snapshot and session clock; never issues a quota request.
struct IslandFloatingQuotaPeriods {
    static func windows(_ windows: [CodexQuotaWindowPresentation]) -> [CodexQuotaWindowPresentation?] {
        guard !windows.isEmpty else { return [nil] }
        return windows.sorted {
            ($0.windowDurationMinutes ?? Int.max) < ($1.windowDurationMinutes ?? Int.max)
        }.map(Optional.some)
    }
}

private struct IslandFloatingUsageCapsule: View {
    @ObservedObject var state: IslandBoardState
    @ObservedObject var geometry: IslandGlassGeometry

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let notice = state.usageInsights.notice, state.display?.privacyMode == false {
                IslandUsageNoticeView(notice: notice, copy: AppCopy(language: state.language))
                    .position(x: geometry.value.rect.midX, y: geometry.value.rect.maxY + 24)
            } else if state.showsFloatingUsage {
                let source = state.displayedQuota
                IslandUsageCapsuleContent(windows: source.windows,
                    current: source.isCurrent,
                    english: state.english, now: state.floatingUsageClock.now,
                    weeklyOnly: source.weeklyOnly)
                    .environment(\.appLanguage, state.language)
                .position(x: geometry.value.rect.midX, y: geometry.value.rect.maxY + 24)
            }
        }
        .id(geometry.generation)
        .modifier(IslandGlassColorScheme())
        .modifier(IslandGlassAppearanceContext(appearance: state.display?.islandGlassAppearance ?? .dark,
            material: state.display?.islandMaterial ?? .liquidGlass))
        .environment(\.islandLiquidGlassEnabled, state.display?.islandMaterial == .liquidGlass)
        .allowsHitTesting(false)
    }

}

/// Shared artwork; callers supply either live usage or isolated settings illustration data.
struct IslandUsageCapsuleContent: View {
    @Environment(\.appLanguage) private var appLanguage
    let windows: [CodexQuotaWindowPresentation]
    let current: Bool
    let english: Bool
    let now: Date
    var weeklyOnly = false
    @Environment(\.colorScheme) private var colorScheme
    private var ink: Color { colorScheme == .light ? .black : .white }
    private var solid: Color { Color(white: colorScheme == .dark ? 0.12 : 0.92) }

    var body: some View {
        let periods = IslandFloatingQuotaPeriods.windows(windows)
        HStack(spacing: 12) {
            ForEach(periods.indices, id: \.self) { index in
                if index > 0 { Capsule().fill(ink.opacity(0.22)).frame(width: 1, height: 12) }
                period(periods[index])
            }
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(ink)
        .padding(.horizontal, 12).frame(height: 32).fixedSize()
        .modifier(IslandNativeBackdropMaterial(shape: Capsule(), solidTint: solid))
    }

    private func period(_ window: CodexQuotaWindowPresentation?) -> some View {
        let percent = current && window?.resetsAt.map({ $0 > now }) != false ? window?.remainingPercent : nil
        let copy = AppCopy(language: appLanguage ?? (english ? .english : .simplifiedChinese))
        let countdown = copy.quotaResetStatus(until: current ? window?.resetsAt : nil, now: now)
        let title = window?.quotaTitle(copy: copy)
            ?? (weeklyOnly ? copy.text("周额度", "Weekly") : copy.text("额度剩余", "Quota remaining"))
        let value = percent.map { "\(min(100, max(0, $0)))%" } ?? "—"
        return HStack(spacing: 6) {
            IslandQuotaRing(remainingPercent: percent)
            Text(title)
            Text(value).monospacedDigit()
            Text(countdown)
                .foregroundStyle(ink.opacity(0.78)).monospacedDigit()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(copy.text("\(title)，剩余 \(value)，\(countdown)", "\(title), \(value) remaining, \(countdown)"))
    }
}

struct IslandGlassContour: Equatable {
    let rect: CGRect
    let radius: CGFloat
    let compactOpacity: Double

    // The upper plateau is fully black. Keep the native glass's top
    // corners and highlight behind that plateau, with room for refraction.
    // Both visible bottom arcs share the exact inset and radius of the shell.
    func glassBand(degree: Double, maximumHeight: CGFloat) -> (frame: CGRect, radius: CGFloat) {
        let (lip, bottom) = IslandNotchShape(bottomRadius: radius).radii(in: rect)
        let clearHeight = ceil(max(rect.height, maximumHeight) * AppPreferences.IslandGlassDegree.normalized(degree))
        let height = min(rect.height, max(2 * bottom, clearHeight + bottom + 16))
        return (CGRect(x: rect.minX + lip, y: rect.maxY - height, width: rect.width - 2 * lip, height: height), bottom)
    }
}

struct IslandGlassContourMotion: Equatable {
    let from: IslandGlassContour
    let to: IslandGlassContour
    let start: CFTimeInterval
    let duration: CFTimeInterval

    func sample(at time: CFTimeInterval) -> IslandGlassContour {
        guard duration > 0, time < start + duration else { return to }
        let progress = max(0, (time - start) / duration)
        func lerp(_ source: CGFloat, _ target: CGFloat) -> CGFloat {
            source + (target - source) * progress
        }
        return IslandGlassContour(
            rect: CGRect(x: lerp(from.rect.minX, to.rect.minX), y: lerp(from.rect.minY, to.rect.minY),
                         width: lerp(from.rect.width, to.rect.width), height: lerp(from.rect.height, to.rect.height)),
            radius: lerp(from.radius, to.radius), compactOpacity: lerp(from.compactOpacity, to.compactOpacity))
    }
}

@MainActor
private final class IslandGlassBackdropGeometry: ObservableObject {
    @Published var motion: IslandGlassContourMotion
    @Published var degree: Double

    init(contour: IslandGlassContour, degree: Double) {
        motion = .init(from: contour, to: contour, start: 0, duration: 0)
        self.degree = degree
    }
}

// Commit the native viewport and hit-test path with the same sample that lays out the glass.
private struct IslandGlassContourBridge: NSViewRepresentable {
    // Keep the shade on the compositor instead of rasterizing each clipped
    // gradient into a differently sized texture during a page transition.
    final class Shade: NSView {
        override var isFlipped: Bool { true }
        private let gradient = CAGradientLayer()
        private let outline = CAShapeLayer()
        private var degree: Double?
        private var lastContour: IslandGlassContour?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            gradient.startPoint = CGPoint(x: 0.5, y: 0)
            gradient.endPoint = CGPoint(x: 0.5, y: 1)
            gradient.mask = outline
            layer?.addSublayer(gradient)
        }
        required init?(coder: NSCoder) { fatalError() }

        func update(_ contour: IslandGlassContour, degree: Double) {
            guard contour != lastContour || self.degree != degree else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if lastContour?.compactOpacity != contour.compactOpacity || self.degree != degree {
                let stops = AppPreferences.IslandGlassDegree.shadeStops(degree)
                gradient.locations = stops.map { NSNumber(value: $0.location) }
                gradient.colors = stops.map {
                    // Black gradient followed by the compact black overlay.
                    CGColor(gray: 0, alpha: $0.opacity + (1 - $0.opacity) * contour.compactOpacity)
                }
            }
            gradient.frame = contour.rect
            outline.frame = gradient.bounds
            outline.path = IslandNotchShape(bottomRadius: contour.radius).path(in: gradient.bounds).cgPath
            CATransaction.commit()
            self.degree = degree
            lastContour = contour
        }
    }

    let degree: Double
    let contour: IslandGlassContour
    let motion: IslandGlassContourMotion
    let finished: Bool
    let present: (IslandGlassContour, IslandGlassContourMotion, Bool) -> Void

    func makeNSView(context: Context) -> Shade { Shade(frame: .zero) }

    func updateNSView(_ nsView: Shade, context: Context) {
        nsView.update(contour, degree: degree)
        present(contour, motion, finished)
    }
}

private struct IslandExpandedGlassBackdrop: View {
    @ObservedObject var geometry: IslandGlassBackdropGeometry
    @ObservedObject var state: IslandBoardState
    let present: (IslandGlassContour, IslandGlassContourMotion, Bool) -> Void

    var body: some View {
        let motion = geometry.motion
        TimelineView(.animation(paused: motion.duration == 0)) { _ in
            let time = CACurrentMediaTime()
            let contour = motion.sample(at: time)
            let band = contour.glassBand(degree: geometry.degree, maximumHeight: max(motion.from.rect.height, motion.to.rect.height))
            ZStack(alignment: .topLeading) {
                Color.clear
                Color.clear
                    .frame(width: band.frame.width, height: band.frame.height)
                    .modifier(IslandNativeBackdropMaterial(shape: RoundedRectangle(cornerRadius: band.radius, style: .circular)))
                    .position(x: band.frame.midX, y: band.frame.midY)
            }
            .overlay {
                IslandGlassContourBridge(degree: geometry.degree, contour: contour, motion: motion,
                    finished: motion.duration > 0 && time >= motion.start + motion.duration, present: present)
            }
            .transaction {
                $0.animation = nil
                $0.disablesAnimations = true
            }
        }
        .modifier(IslandGlassColorScheme())
        .modifier(IslandGlassAppearanceContext(appearance: state.display?.islandGlassAppearance ?? .dark,
            material: state.display?.islandMaterial ?? .liquidGlass))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Shared untinted material for the island shell, floating capsule and settings preview.
struct IslandNativeBackdropMaterial<Outline: Shape>: ViewModifier {
    var shape: Outline
    var solidTint: Color = .black
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.islandLiquidGlassEnabled) private var liquidGlassEnabled

    func body(content: Content) -> some View {
        if reduceTransparency || !liquidGlassEnabled {
            content.background(solidTint, in: shape)
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.clear, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

/// Fixed window and content frames; the backdrop and viewport share a contour.
@MainActor
final class IslandNotchSurface: NSView {
    override var isFlipped: Bool { true }
    private let state: IslandBoardState
    private let shouldReduceTransparency: @MainActor () -> Bool
    let confirmationGlow = ActivityIslandCompletionGlowView(frame: .zero)
    private let shell = CAShapeLayer()
    private let clipping = CAShapeLayer()
    private let glassContainer = NSView()
    private var glassMaterial: NSHostingView<IslandExpandedGlassBackdrop>?
    private var glassGeometry: IslandGlassBackdropGeometry?
    private var presentedGlassContour: IslandGlassContour?
    private let floatingUsageGeometry = IslandGlassGeometry(value: .init(rect: .zero, radius: 0, compact: true), degree: 0)
    private var floatingUsageHost: NSHostingView<IslandFloatingUsageCapsule>?
    private let content = NSView()
    private let expandedViewport = NSView()
    private let compactContent = NSView()
    private let compactClip = CAShapeLayer()
    private let mediaLeading: NSHostingView<IslandCompactMediaSide>
    private let mediaTrailing: NSHostingView<IslandCompactMediaSide>
    private let compactHost: NSHostingView<IslandBoardView>
    private let expandedHost: NSHostingView<IslandBoardView>
    private let taskScrollLink: IslandTaskScrollLink
    private(set) var targetRect = CGRect.zero
    private var lastCompact: Bool?
    private var lastShowsUsage = false
    private var lastUsageProvider: IslandAgentProvider?
    private var usageTransitionEnd: CFTimeInterval = 0
    private var lastExpandedSectionOrder: [IslandExpandedSection]?
    private var expandedFadeSerial: UInt64 = 0
    private var contourSerial: UInt64 = 0
    var onContourSettled: (() -> Void)?
    private(set) var transitionCount = 0
    private(set) var layoutCommitCount = 0


    init(state: IslandBoardState, shouldReduceTransparency: @escaping @MainActor () -> Bool = {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    }) {
        self.state = state
        self.shouldReduceTransparency = shouldReduceTransparency
        taskScrollLink = state.taskScrollLink
        mediaLeading = NSHostingView(rootView: IslandCompactMediaSide(state: state, leading: true))
        mediaTrailing = NSHostingView(rootView: IslandCompactMediaSide(state: state, leading: false))
        compactHost = NSHostingView(rootView: IslandBoardView(state: state, compactContent: true))
        expandedHost = NSHostingView(rootView: IslandBoardView(state: state, compactContent: false))
        super.init(frame: .zero)
        wantsLayer = true; content.wantsLayer = true
        compactHost.wantsLayer = true; expandedHost.wantsLayer = true
        compactHost.sizingOptions = []; expandedHost.sizingOptions = []
        shell.fillColor = NSColor.black.cgColor
        shell.shadowColor = NSColor.black.cgColor
        shell.shadowOpacity = 0.26; shell.shadowRadius = 10
        shell.shadowOffset = CGSize(width: 0, height: 4)
        // Restore the full reminder fill; attenuate its parent so the pulse
        // cannot animate the original full brightness back in.
        confirmationGlow.drawsOnlyEdge = false
        confirmationGlow.alphaValue = 0.28
        addSubview(confirmationGlow)
        confirmationGlow.layer?.zPosition = -1
        layer?.addSublayer(shell)
        // One native backdrop for the whole island. Cards retain their own material.
        glassContainer.wantsLayer = true
        addSubview(glassContainer)
        addSubview(content); content.layer?.mask = clipping
        // The rectangle clips at the moving bottom edge without masking the
        // native glass layers or resizing the hosted pages on every frame.
        expandedViewport.wantsLayer = true
        expandedViewport.clipsToBounds = true
        expandedViewport.layer?.masksToBounds = true
        content.addSubview(expandedViewport)
        expandedViewport.addSubview(expandedHost)
        compactContent.wantsLayer = true
        compactContent.layer?.mask = compactClip
        content.addSubview(compactContent)
        for host in [mediaLeading, mediaTrailing] {
            host.sizingOptions = []
            host.wantsLayer = true
            host.layer?.opacity = 0
            compactContent.addSubview(host)
        }
        compactContent.addSubview(compactHost)
        let usageHost = NSHostingView(rootView: IslandFloatingUsageCapsule(state: state, geometry: floatingUsageGeometry))
        usageHost.sizingOptions = []
        floatingUsageHost = usageHost
        addSubview(usageHost)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func synchronizeGlassMaterial(enabled: Bool, contour: IslandGlassContour, degree: Double,
                                          changed: Bool, duration: Double?, now: CFTimeInterval) {
        guard enabled else {
            glassMaterial?.removeFromSuperview()
            glassMaterial = nil
            glassGeometry = nil
            presentedGlassContour = nil
            return
        }
        if let glassMaterial, let glassGeometry {
            if glassMaterial.frame != glassContainer.bounds { glassMaterial.frame = glassContainer.bounds }
            if glassGeometry.degree != degree { glassGeometry.degree = degree }
            guard changed else { return }
            if let duration, let presentedGlassContour {
                transitionCount += 1
                glassGeometry.motion = .init(from: presentedGlassContour, to: contour, start: now, duration: duration)
            } else {
                glassGeometry.motion = .init(from: contour, to: contour, start: now, duration: 0)
                applyGlassContour(contour, force: true)
            }
        } else {
            let geometry = IslandGlassBackdropGeometry(contour: contour, degree: degree)
            let host = NSHostingView(rootView: IslandExpandedGlassBackdrop(geometry: geometry, state: state) { [weak self] in
                self?.presentGlassContour($0, for: $1, finished: $2)
            })
            host.sizingOptions = []
            host.frame = glassContainer.bounds
            glassGeometry = geometry
            glassMaterial = host
            applyGlassContour(contour)
            glassContainer.addSubview(host)
            host.layoutSubtreeIfNeeded()
        }
    }

    var glassContourMotion: IslandGlassContourMotion? { glassGeometry?.motion }

    func presentGlassContour(_ contour: IslandGlassContour, for motion: IslandGlassContourMotion, finished: Bool) {
        guard glassGeometry?.motion == motion else { return }
        applyGlassContour(contour)
        if finished {
            // TimelineView is rendering. Publish the settled state after this pass.
            DispatchQueue.main.async { [weak self] in
                guard let self, let geometry = self.glassGeometry, geometry.motion == motion else { return }
                geometry.motion = .init(from: motion.to, to: motion.to, start: motion.start, duration: 0)
                self.contourDidSettle()
            }
        }
    }

    private func applyGlassContour(_ contour: IslandGlassContour, force: Bool = false) {
        guard force || presentedGlassContour != contour else { return }
        presentedGlassContour = contour
        applyContour(contour, glass: true, glowDuration: nil)
    }

    private func contourDidSettle() {
        usageTransitionEnd = 0
        if state.usageTransitionActive { state.usageTransitionActive = false }
        onContourSettled?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() }
    }

    override func viewWillDraw() {
        // Final pre-display boundary, including a late clamp within the same
        // native layout pass. No frame is drawn at the temporary top position.
        taskScrollLink.finishLayoutChange()
        super.viewWillDraw()
    }

    func update(state: IslandBoardState, animated: Bool) {
        let animated = animated && !state.reduceMotion
        let speed = state.expansionSpeed.duration
        let provider = state.showsUsage && !state.compact && !state.showsReset && state.display?.privacyMode == false
            ? state.effectiveUsageProvider : nil
        let switchesProvider = provider != nil && lastUsageProvider != nil && provider != lastUsageProvider
        lastUsageProvider = provider
        let usageSizing = lastCompact == false && !state.compact
            && (lastShowsUsage || state.showsUsage || state.usageTransitionActive)
            && !state.resetTransitionInFlight
        let changesUsagePage = usageSizing && lastShowsUsage != state.showsUsage
        let now = CACurrentMediaTime()
        var contourDuration: Double? = animated ? speed : nil
        if !animated || !usageSizing {
            let opensOnUsage = animated && lastCompact == true && provider != nil
            usageTransitionEnd = opensOnUsage ? now + speed : 0
            if state.usageTransitionActive { state.usageTransitionActive = false }
        } else if changesUsagePage {
            usageTransitionEnd = now + speed
            if !state.usageTransitionActive { state.usageTransitionActive = true }
        } else {
            // The binding changes before SwiftUI reports the new height. Reserve one
            // deadline without remounting the task page or restarting on every update.
            if switchesProvider && !state.usageTransitionActive { usageTransitionEnd = now + speed }
            let remaining = usageTransitionEnd - now
            contourDuration = remaining > 0 ? remaining : nil
        }
        if animated && state.resetTransitionInFlight {
            contourDuration = AppPreferences.IslandExpansionSpeed.medium.duration
        }
        let fadingExpandedContent = animated && lastCompact == false && state.compact
        if fadingExpandedContent {
            expandedFadeSerial &+= 1
            state.expandedContentFadingOut = true
        } else if (!animated || !state.compact) && state.expandedContentFadingOut {
            state.expandedContentFadingOut = false
        }
        let compactLayout = state.compactLayout
        let newRect = state.compact ? compactLayout.rect(centerX: bounds.midX, y: 0, height: state.height)
            : CGRect(x: (bounds.width - state.surfaceWidth) / 2, y: 0, width: state.surfaceWidth, height: state.height)
        let usesGlass = state.display?.islandMaterial == .liquidGlass && !shouldReduceTransparency()
        let materialChanged = glassContainer.isHidden == usesGlass
        let changed = targetRect != newRect || lastCompact != state.compact || changesUsagePage || content.frame != bounds
            || materialChanged
        if materialChanged { contourDuration = nil }
        let glassDuration = contourDuration ?? (animated && !changed ? speed : nil)
        let radius: CGFloat = state.compact ? 13 : 24
        let compactFrame = compactLayout.rect(centerX: bounds.midX,
            y: bounds.height - state.geometry.bandHeight, height: state.geometry.bandHeight)
        let contour = IslandGlassContour(rect: newRect, radius: radius, compactOpacity: state.compact ? 1 : 0)
        // content is unflipped. Its hosted views are laid out once at final size.
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if confirmationGlow.frame != bounds { confirmationGlow.frame = bounds }
        if content.frame != bounds { content.frame = bounds }
        if compactContent.frame != content.bounds { compactContent.frame = content.bounds }
        if glassContainer.frame != bounds { glassContainer.frame = bounds }
        glassContainer.isHidden = !usesGlass
        // The native material owns each card's outline. Do not flatten these
        // backdrop-sampling descendants through the whole-island mask either.
        content.layer?.mask = usesGlass ? nil : clipping
        shell.fillColor = usesGlass ? NSColor.clear.cgColor : NSColor.black.cgColor
        if compactHost.frame != compactFrame { compactHost.frame = compactFrame; layoutCommitCount += 1 }
        // Keep the outgoing page at the frame the user saw. Lay out a new page on reopening.
        if !state.compact || expandedHost.frame.isEmpty {
            let height = state.usageTransitionActive
                ? max(expandedHost.frame.height, state.expandedCanvasHeight) : state.expandedCanvasHeight
            let expandedFrame = CGRect(x: (bounds.width - state.expandedWidth) / 2,
                y: bounds.height - height, width: state.expandedWidth, height: height)
            if expandedHost.frame != expandedFrame { expandedHost.frame = expandedFrame; layoutCommitCount += 1 }
            if !state.compact {
                let orderChanged = lastExpandedSectionOrder != state.expandedSectionOrder
                if orderChanged {
                    // The total height can stay the same when the sections move.
                    lastExpandedSectionOrder = state.expandedSectionOrder
                    expandedHost.needsLayout = true
                }
                if orderChanged || taskScrollLink.isChangingLayout { expandedHost.layoutSubtreeIfNeeded() }
            }
        }
        CATransaction.commit()
        if floatingUsageHost?.frame != bounds { floatingUsageHost?.frame = bounds }
        floatingUsageGeometry.update(value: .init(rect: newRect, radius: radius, compact: state.compact), degree: 0, duration: glassDuration)
        if !animated || changed && contourDuration == nil { cancelAnimations() }
        confirmationGlow.confirmationColor = state.showsResetConfirmationGlow ? .systemRed : nil
        confirmationGlow.update(
            edgeEmphasis: state.showsResetConfirmationGlow || state.tasks.contains { IslandBoardState.needsAttention($0) }
                ? .confirmationReminder : .none,
            reduceMotion: state.reduceMotion || state.display?.playbackEnabled != true,
            playbackVisible: state.display?.visible == true && window != nil)
        confirmationGlow.updateIslandConfirmationPulse(animated: state.playback)
        synchronizeCompactMedia(state: state, frame: compactFrame, layout: compactLayout,
            duration: animated && state.display?.privacyMode != true ? speed : nil)
        synchronizeGlassMaterial(enabled: usesGlass, contour: contour,
            degree: state.display?.islandGlassDegree ?? AppPreferences.IslandGlassDegree.defaultValue,
            changed: changed || !animated, duration: contourDuration, now: now)
        guard changed else { return }
        if !usesGlass { updateClassicContour(contour, duration: contourDuration, now: now) }
        if lastCompact != state.compact {
            CATransaction.begin()
            if fadingExpandedContent {
                let serial = expandedFadeSerial
                CATransaction.setCompletionBlock { [weak self] in
                    DispatchQueue.main.async {
                        guard let self, self.expandedFadeSerial == serial, self.state.expandedContentFadingOut else { return }
                        self.state.expandedContentFadingOut = false
                    }
                }
            }
            setContent(compactHost, visible: state.compact, duration: animated ? speed : nil)
            setContent(expandedHost, visible: !state.compact, duration: animated ? speed : nil)
            CATransaction.commit()
        }
        targetRect = newRect; lastCompact = state.compact; lastShowsUsage = state.showsUsage
        compactHost.setAccessibilityHidden(!state.compact)
        expandedHost.setAccessibilityHidden(state.compact)
    }

    private func applyContour(_ contour: IslandGlassContour, glass: Bool, glowDuration: Double?) {
        let rect = contour.rect
        let radius = contour.radius
        let path = shapePath(rect: rect, radius: radius)
        // The clip and viewport live in the unflipped content coordinate space.
        var mirror = CGAffineTransform(translationX: 0, y: bounds.height).scaledBy(x: 1, y: -1)
        let maskPath = path.copy(using: &mirror)!
        let viewportFrame = rect.applying(mirror)
        let sourceInset = CodexActivityIslandCompletionGlowGeometry.sourceInset
        let glowPath = shapePath(rect: rect.insetBy(dx: sourceInset, dy: sourceInset), radius: radius - sourceInset)
        confirmationGlow.setIslandContour(glowPath.copy(using: &mirror)!, duration: glowDuration)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if expandedViewport.frame != viewportFrame { expandedViewport.frame = viewportFrame }
        if expandedViewport.bounds != viewportFrame { expandedViewport.bounds = viewportFrame }
        shell.path = path; shell.shadowPath = path; clipping.path = maskPath
        compactClip.path = maskPath
        // Native glass already supplies depth. Keep the classic shadow out of its backing.
        let compact = contour.compactOpacity == 1
        shell.shadowOpacity = glass ? 0 : (compact ? 0.10 : 0.26)
        shell.shadowRadius = compact ? 5 : 10
        CATransaction.commit()
    }

    private func updateClassicContour(_ contour: IslandGlassContour, duration: Double?, now: CFTimeInterval) {
        let oldPath = shell.presentation()?.path ?? shell.path
        let oldMask = clipping.presentation()?.path ?? clipping.path
        let oldCompactMask = compactClip.presentation()?.path ?? compactClip.path
        let viewport = expandedViewport.layer
        let oldViewportBounds = viewport.map { $0.presentation()?.bounds ?? $0.bounds }
        let oldViewportPosition = viewport.map { $0.presentation()?.position ?? $0.position }
        applyContour(contour, glass: false, glowDuration: confirmationGlow.isHidden ? nil : duration)
        if let duration, let oldPath, let oldMask, let path = shell.path, let maskPath = clipping.path {
            transitionCount += 1
            contourSerial &+= 1
            let serial = contourSerial
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak self] in
                DispatchQueue.main.async {
                    guard let self, self.contourSerial == serial else { return }
                    self.contourDidSettle()
                }
            }
            animate(layer: shell, key: "path", from: oldPath, to: path, duration: duration, beginTime: now)
            animate(layer: shell, key: "shadowPath", from: oldPath, to: path, duration: duration, beginTime: now)
            animate(layer: clipping, key: "path", from: oldMask, to: maskPath, duration: duration, beginTime: now)
            if let oldCompactMask {
                animate(layer: compactClip, key: "path", from: oldCompactMask, to: maskPath, duration: duration, beginTime: now)
            }
            if let viewport, let oldViewportBounds, let oldViewportPosition {
                animate(layer: viewport, key: "bounds", from: NSValue(rect: oldViewportBounds),
                        to: NSValue(rect: viewport.bounds), duration: duration, beginTime: now)
                animate(layer: viewport, key: "position", from: NSValue(point: oldViewportPosition),
                        to: NSValue(point: viewport.position), duration: duration, beginTime: now)
            }
            CATransaction.commit()
        }
    }
    private func synchronizeCompactMedia(state: IslandBoardState, frame: CGRect, layout: IslandCompactLayout, duration: Double?) {
        let hasMediaLayout = state.compactMediaTrack != nil && state.compactSystemFeedback == nil
        let opacity: Float = state.compact && hasMediaLayout ? 1 : 0
        let inset = IslandVibeLayout.compactHorizontalInset
        // Keep the outgoing media at its last content width while it fades under the moving clip.
        let leadingWidth = hasMediaLayout ? layout.leading : mediaLeading.frame.width
        let trailingWidth = hasMediaLayout ? layout.trailing : mediaTrailing.frame.width
        for (host, x, width) in [(mediaLeading, frame.minX + inset, leadingWidth),
                                 (mediaTrailing, frame.maxX - inset - trailingWidth, trailingWidth)] {
            guard let layer = host.layer else { continue }
            let next = CGRect(x: x, y: frame.minY, width: width, height: frame.height)
            guard next != host.frame || layer.opacity != opacity else {
                if duration == nil { layer.removeAllAnimations() }
                continue
            }
            let priorPosition = layer.presentation()?.position ?? layer.position
            let priorOpacity = layer.presentation()?.opacity ?? layer.opacity
            let moved = host.frame.origin != next.origin || host.frame.size != next.size
            let faded = layer.opacity != opacity
            CATransaction.begin(); CATransaction.setDisableActions(true)
            host.frame = next
            layer.opacity = opacity
            if let duration {
                if moved {
                    animate(layer: layer, key: "position", from: NSValue(point: priorPosition),
                        to: NSValue(point: layer.position), duration: duration)
                }
                if faded {
                    animate(layer: layer, key: "opacity", from: priorOpacity, to: opacity,
                        duration: duration, timing: IslandSurfaceMotion.contentTiming(appearing: opacity > 0))
                }
            } else {
                layer.removeAllAnimations()
            }
            CATransaction.commit()
        }
    }
    private func shapePath(rect: CGRect, radius: CGFloat) -> CGPath {
        var transform = CGAffineTransform(translationX: rect.minX, y: rect.minY)
        return IslandNotchShape(bottomRadius: radius).path(in: CGRect(origin: .zero, size: rect.size)).cgPath.copy(using: &transform)!
    }
    private func animate(layer: CALayer, key: String, from: Any, to: Any, duration: Double,
                         beginTime: CFTimeInterval? = nil, timing: CAMediaTimingFunction = IslandSurfaceMotion.timingFunction) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from; animation.toValue = to; animation.duration = duration
        animation.timingFunction = timing
        if let beginTime { animation.beginTime = layer.convertTime(beginTime, from: nil) }
        layer.add(animation, forKey: key)
    }
    private func setContent(_ host: NSView, visible: Bool, duration: Double?) {
        guard let layer = host.layer else { return }
        let previous = layer.presentation()?.opacity ?? layer.opacity
        let oldTransform = layer.presentation()?.transform ?? layer.transform
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.opacity = visible ? 1 : 0
        layer.transform = visible ? CATransform3DIdentity : CATransform3DMakeTranslation(0, 5, 0)
        CATransaction.commit()
        if let duration {
            animate(layer: layer, key: "opacity", from: previous, to: layer.opacity,
                    duration: duration, timing: IslandSurfaceMotion.contentTiming(appearing: visible))
            animate(layer: layer, key: "transform", from: NSValue(caTransform3D: oldTransform),
                    to: NSValue(caTransform3D: layer.transform), duration: duration)
        }
    }
    func containsSurfacePoint(_ point: CGPoint) -> Bool {
        let path = shell.animation(forKey: "path") == nil ? shell.path : shell.presentation()?.path ?? shell.path
        return path?.contains(point) ?? false
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // AppKit supplies hitTest points in the superview's coordinates. This
        // surface is flipped; using the raw point mirrors the clickable areas.
        let local = convert(point, from: superview)
        guard containsSurfacePoint(local) else { return nil }
        let host: NSView = lastCompact == true ? compactHost : expandedHost
        return host.hitTest(convert(local, to: host.superview))
    }
    var hasActiveAnimations: Bool {
        (glassGeometry?.motion.duration ?? 0) > 0
        || [shell, clipping, compactClip, expandedViewport.layer, mediaLeading.layer, mediaTrailing.layer,
         compactHost.layer, expandedHost.layer].compactMap { $0 }
            .contains { !($0.animationKeys() ?? []).isEmpty }
            || (confirmationGlow.layer?.sublayers ?? []).contains { !($0.animationKeys() ?? []).isEmpty }
    }
    func cancelAnimations() {
        contourSerial &+= 1
        usageTransitionEnd = 0
        if state.usageTransitionActive { state.usageTransitionActive = false }
        if let geometry = glassGeometry, geometry.motion.duration > 0 {
            let target = geometry.motion.to
            geometry.motion = .init(from: target, to: target, start: 0, duration: 0)
            applyGlassContour(target)
        }
        [shell, clipping, compactClip, expandedViewport.layer, mediaLeading.layer, mediaTrailing.layer,
         compactHost.layer, expandedHost.layer].compactMap { $0 }.forEach { $0.removeAllAnimations() }
        confirmationGlow.cancelIslandContourAnimations()
    }
    func stop() {
        if state.expandedContentFadingOut { state.expandedContentFadingOut = false }
        cancelAnimations()
        floatingUsageGeometry.stop()
        confirmationGlow.update(edgeEmphasis: .none, reduceMotion: true, playbackVisible: false)
    }
}

private final class IslandNotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    // AppKit compatibility hooks, NOT public SDK API; approved 2026-10-11.
    // Keep only this island's material active, including its first hover open.
    // Actual key status, first responder and event routing remain untouched.
    // These constant appearance queries are safe off the main thread too.
    @objc(hasKeyAppearance)
    private nonisolated func islandKeyAppearance() -> Bool { true }

    @objc(_hasKeyAppearance)
    private nonisolated func islandInternalKeyAppearance() -> Bool { true }

    @objc(_hasActiveAppearance)
    private nonisolated func islandActiveAppearance() -> Bool { true }

    @objc(_hasActiveAppearanceIgnoringKeyFocus)
    private nonisolated func islandActiveAppearanceIgnoringKeyFocus() -> Bool { true }
}

@MainActor
final class IslandBoardController {
    let state = IslandBoardState()
    private let panel: NSPanel
    let surface: IslandNotchSurface
    private let presentsWindows: Bool
    private var monitors: [Any] = []
    private var menuTracking: AnyCancellable?
    private var trackingMenus: Set<ObjectIdentifier> = []
    private var lastMenuDismissal: TimeInterval?
    private var screenObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private var occlusionObserver: NSObjectProtocol?
    private var deferredSpaceVisibilityCheck: DispatchWorkItem?
    private var hiddenMenuBarObservation: AnyCancellable?
    private var shortcutObservation: AnyCancellable?
    private var systemFeedbackObservation: AnyCancellable?
    private var hoverOpen: DispatchWorkItem?
    private var hoverClose: DispatchWorkItem?
    private var pointerInside = false
    private var suppressHoverUntilExit = false
    private var lastPresentation: IslandBoardState.Presentation = .resting
    var screen: NSScreen?
    private var simulateHardwareNotch = false
    var onSelect: ((Int) -> Void)?
    var onConfirmation: ((Int, UUID, IslandConfirmationDecision) -> Void)?
    var onClaimConfirmation: ((Int, UUID) -> Void)?
    var onDismissConfirmation: ((Int, UUID) -> Void)?
    var isVisible: Bool { panel.isVisible }
    var frame: CGRect { panel.frame }
    func bindMenuBar(_ controller: IslandMenuBarController) {
        state.onOpenHiddenMenuBarItem = { [weak self, weak controller] item in
            guard let controller else { return }
            let screen = self?.screen ?? NSScreen.main
            let number = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
            let display = CGDisplayBounds(number?.uint32Value ?? CGMainDisplayID())
            controller.perform(.open(item.owner, item.index), on: display)
        }
        shortcutObservation = controller.$openingShortcut.removeDuplicates().sink { [weak state] id in
            state?.openingShortcut = id
        }
        hiddenMenuBarObservation = controller.$hidden.removeDuplicates().sink { [weak state] owners in
            state?.updateHiddenMenuBarItems(owners)
        }
    }
    var blocksPointerScreenSwitch: Bool {
        guard panel.isVisible else { return false }
        if containsPointer() || (panel.isKeyWindow && panel.firstResponder is NSTextView) { return true }
        if case .submitting = state.approval?.request.phase { return true }
        return false
    }
    func move(to destination: NSScreen) {
        guard screen != destination else { return }
        hoverOpen?.cancel(); hoverClose?.cancel(); hoverOpen = nil; hoverClose = nil
        pointerInside = false; suppressHoverUntilExit = false
        screen = destination
        syncGeometry(); refresh()
    }
    init(presentsWindows: Bool = true) {
        self.presentsWindows = presentsWindows
        panel = IslandNotchPanel(contentRect: .init(x: 0, y: 0, width: 468, height: 352),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        surface = IslandNotchSurface(state: state)
        panel.isReleasedWhenClosed = false; panel.isFloatingPanel = true
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.canHide = false
        panel.hidesOnDeactivate = false; panel.level = .init(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenNone]
        panel.animationBehavior = .none; panel.contentView = surface
        panel.title = (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "NotchGauge")
            + " · " + state.text("任务", "Tasks")
        panel.isExcludedFromWindowsMenu = false
        panel.acceptsMouseMovedEvents = true
        state.onSelect = { [weak self] in self?.onSelect?($0) }
        state.onConfirmation = { [weak self] id, requestID, decision in self?.onConfirmation?(id, requestID, decision) }
        state.onClaimConfirmation = { [weak self] id, requestID in self?.onClaimConfirmation?(id, requestID) }
        state.onDismissConfirmation = { [weak self] id, requestID in self?.onDismissConfirmation?(id, requestID) }
        state.onChange = { [weak self] in self?.refresh() }
        state.verifyWindowOnScreen = { [weak self] in self?.syncIslandVisibility() == true }
        surface.onContourSettled = { [weak self] in
            self?.trackPointer(allowsOpening: false)
        }
        state.media.onPlaybackChange = { [weak self] in
            guard let self, state.display?.visible == true, state.display?.privacyMode != true else { return }
            if !state.compact && !state.showsUsage && state.approval == nil {
                state.taskScrollLink.prepareLayoutChange()
            }
            refresh()
        }
        systemFeedbackObservation = state.systemControls.$feedback
            .map { $0 != nil }
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, state.compact else { return }
                refresh()
            }
        let center = NotificationCenter.default
        menuTracking = center.publisher(for: NSMenu.didBeginTrackingNotification)
            .merge(with: center.publisher(for: NSMenu.didEndTrackingNotification))
            .sink { [weak self] note in
                guard let self, let menu = note.object as? NSMenu else { return }
                let id = ObjectIdentifier(menu)
                if note.name == NSMenu.didBeginTrackingNotification { trackingMenus.insert(id) }
                else {
                    trackingMenus.remove(id)
                    lastMenuDismissal = ProcessInfo.processInfo.systemUptime
                }
            }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] event in
            guard let self, panel.isVisible else { return event }
            if event.type == .keyDown {
                // The first Escape belongs to an open menu or dialog. A key press
                // alone must not trigger the pointer exit timer.
                guard trackingMenus.isEmpty, RunLoop.current.currentMode != .eventTracking,
                      NSApp.modalWindow == nil else { return event }
                if IslandGlobalShortcuts.shared.handleLocalKey(event) { return nil }
                if event.keyCode == 53, panel.isKeyWindow, !(panel.firstResponder is NSTextView) {
                    if Self.shouldRouteEscape(pressedAt: event.timestamp, repeatPress: event.isARepeat,
                                              menuDismissedAt: lastMenuDismissal) {
                        state.escape()
                    }
                    return nil
                }
                return event
            }
            trackPointer()
            if event.type == .leftMouseDown || event.type == .rightMouseDown { dismissOutside() }
            return event
        }) { monitors.append(local) }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            self?.trackPointer()
            if event.type == .leftMouseDown || event.type == .rightMouseDown { self?.dismissOutside() }
        }) { monitors.append(global) }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncGeometry(); self?.refresh() }
            }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.activeSpaceChanged() }
        }
        occlusionObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
            object: panel, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { _ = self?.syncIslandVisibility() }
            }
    }
    deinit {
        monitors.forEach(NSEvent.removeMonitor)
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        if let spaceObserver { NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver) }
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        deferredSpaceVisibilityCheck?.cancel()
        hoverOpen?.cancel(); hoverClose?.cancel()
    }
    // AppKit may end menu tracking before dispatching the key that closed it.
    // Use the event's original uptime and cover a single dispatch handoff. Holding
    // Escape must never dismiss a second layer or unpin the island.
    static func shouldRouteEscape(pressedAt: TimeInterval, repeatPress: Bool,
                                  menuDismissedAt: TimeInterval?) -> Bool {
        guard !repeatPress else { return false }
        guard let menuDismissedAt else { return true }
        return pressedAt > menuDismissedAt + 0.05
    }

    private func syncGeometry() {
        let target = screen.flatMap { requested in NSScreen.screens.first { $0 == requested } } ?? NSScreen.main
        state.systemControls.setDisplay((target?.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value)
        guard let target else { return }
        if simulateHardwareNotch {
            state.setGeometry(.simulated(in: target.frame, visibleFrame: target.visibleFrame))
            return
        }
        state.setGeometry(IslandNotchGeometry(frame: target.frame, safeTop: target.safeAreaInsets.top,
            left: target.auxiliaryTopLeftArea, right: target.auxiliaryTopRightArea, visibleFrame: target.visibleFrame))
    }
    func update(model: CodexMultitaskDisplay, reduceMotion: Bool, simulateHardwareNotch: Bool = false) {
        self.simulateHardwareNotch = simulateHardwareNotch
        syncGeometry(); state.update(model, reduceMotion: reduceMotion)
    }
    private func refresh() {
        if !state.opensOnHover {
            hoverOpen?.cancel(); hoverClose?.cancel(); hoverOpen = nil; hoverClose = nil
        }
        if state.presentation == .resting && lastPresentation != .resting {
            suppressHoverUntilExit = pointerInside
            hoverOpen?.cancel(); hoverOpen = nil
        }
        let becamePinned = state.presentation == .pinned && lastPresentation != .pinned
        lastPresentation = state.presentation
        let area = state.geometry.screenFrame
        // Reserve the usable display height once, allowing confirmation content
        // to grow without resizing the native window on each request or animation frame.
        let width = state.maximumExpandedWidth + IslandVibeLayout.outerEffectInset * 2
        let height = min(area.height, state.geometry.maximumExpandedHeight + IslandVibeLayout.screenBottomClearance)
        // Anchor to the actual display edge, never the menu-bar-excluding visibleFrame.
        let next = CGRect(x: state.geometry.centerX - width / 2, y: area.maxY - height, width: width, height: height)
        let geometryChanged = panel.frame != next
        if geometryChanged { panel.setFrame(next, display: false) }
        surface.update(state: state, animated: panel.isVisible && !geometryChanged && !state.reduceMotion && state.display?.visible == true)
        if state.display?.visible == true && presentsWindows {
            if !panel.isVisible {
                panel.orderFrontRegardless()
                NSApp.addWindowsItem(panel, title: panel.title, filename: false)
            }
            if becamePinned { panel.makeKey() }
        } else {
            hoverOpen?.cancel(); hoverClose?.cancel(); hoverOpen = nil; hoverClose = nil
            pointerInside = false; suppressHoverUntilExit = false
            panel.orderOut(nil)
        }
        syncIslandVisibility()
        // Do not synthesize a hover entry on launch/resize; only real mouse events
        // drive the dwell timer. This also prevents collapse/reopen loops.
        trackPointer(allowsOpening: false)
    }
    private func containsPointer() -> Bool {
        let point = NSEvent.mouseLocation
        let local = CGPoint(x: point.x - panel.frame.minX, y: panel.frame.maxY - point.y)
        return surface.containsSurfacePoint(local)
    }
    private func activeSpaceChanged() {
        deferredSpaceVisibilityCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            self?.deferredSpaceVisibilityCheck = nil
            self?.syncIslandVisibility()
        }
        deferredSpaceVisibilityCheck = check
        state.setIslandOnScreen(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: check)
    }
    @discardableResult private func syncIslandVisibility() -> Bool {
        let isOnScreen = windowIsOnScreen()
        state.setIslandOnScreen(isOnScreen)
        return isOnScreen
    }
    private func windowIsOnScreen() -> Bool {
        guard deferredSpaceVisibilityCheck == nil, panel.isVisible,
              let windowID = CGWindowID(exactly: panel.windowNumber) else { return false }
        let entries = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID)
            as? [[String: Any]]
        return Self.isWindowOnScreen(windowID, entries: entries)
    }
    static func isWindowOnScreen(_ windowID: CGWindowID, entries: [[String: Any]]?) -> Bool {
        let window = entries?.first { $0[kCGWindowNumber as String] as? CGWindowID == windowID }
        return window?[kCGWindowIsOnscreen as String] as? Bool == true
    }
    private func trackPointer(allowsOpening: Bool = true) {
        guard panel.isVisible else { return }
        let inside = containsPointer()
        panel.ignoresMouseEvents = !inside
        updateHover(inside: inside, allowsOpening: allowsOpening)
    }
    func updateHover(inside: Bool, allowsOpening: Bool) {
        guard inside != pointerInside else { return }
        // A resting contour moving under a stationary pointer is not an entry.
        guard !inside || !state.compact || allowsOpening else { return }
        pointerInside = inside
        hoverOpen?.cancel(); hoverClose?.cancel(); hoverOpen = nil; hoverClose = nil
        if !inside { suppressHoverUntilExit = false }
        guard state.opensOnHover else { return }
        if inside && allowsOpening && state.compact && !suppressHoverUntilExit {
            let work = DispatchWorkItem { [weak self] in
                guard let self, pointerInside, panel.isVisible, !suppressHoverUntilExit else { return }
                hoverOpen = nil; state.previewFromHover()
            }
            hoverOpen = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        } else if !inside {
            if state.presentation == .preview {
                let work = DispatchWorkItem { [weak self] in
                    guard let self, !pointerInside, !(panel.firstResponder is NSTextView), state.approval?.request.phase.canSubmit != false else { return }
                    hoverClose = nil; state.endPreview()
                }
                hoverClose = work; DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
            }
        }
    }
    private func dismissOutside() {
        if panel.isVisible && !containsPointer() && !state.compact { state.dismissFromOutside() }
    }
    func stop() {
        surface.stop()
        deferredSpaceVisibilityCheck?.cancel(); deferredSpaceVisibilityCheck = nil
        hoverOpen?.cancel(); hoverClose?.cancel(); hoverOpen = nil; hoverClose = nil
        if var display = state.display { display.visible = false; state.update(display, reduceMotion: state.reduceMotion) }
        panel.orderOut(nil)
        NSApp.removeWindowsItem(panel)
    }
}
