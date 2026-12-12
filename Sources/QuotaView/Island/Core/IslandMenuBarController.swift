import AppKit
import ApplicationServices
import Combine
import SwiftUI

enum MenuBarManagementPolicy {
    static func canNavigateSettings(hasExistingApp: Bool, windowCount: Int?, isActive: Bool, userConfirmed: Bool) -> Bool {
        userConfirmed || !hasExistingApp || (windowCount == 0 && !isActive)
    }

    static func switchIndex(names: [String], appNames: [String]) -> Int? {
        let matches = names.indices.filter { appNames.contains(names[$0]) }
        return matches.count == 1 ? matches.first : nil
    }

    static func dropPoint(from source: CGRect, beside target: CGRect, direction: Int) -> CGPoint? {
        guard !source.isEmpty, !target.isEmpty, abs(source.midY - target.midY) < 8 else { return nil }
        let edgeInset = min(3, target.width / 4)
        switch direction {
        case -1 where target.maxX <= source.minX + 1:
            return CGPoint(x: target.minX + edgeInset, y: source.midY)
        case 1 where target.minX >= source.maxX - 1:
            return CGPoint(x: target.maxX - edgeInset, y: source.midY)
        default:
            return nil
        }
    }

    static func overlaps(_ frame: CGRect, _ other: CGRect) -> Bool {
        frame.intersection(other).width > 3 && frame.intersection(other).height > 3
    }

    struct MenuWatch {
        enum Decision { case wait, rehide, manual }

        private var sawMenu: Bool

        init(isOpen: Bool? = nil) {
            sawMenu = isOpen == true
        }

        mutating func poll(isOpen: Bool?, elapsed: Duration, canRehide: Bool) -> Decision {
            if isOpen == true { sawMenu = true }
            if sawMenu { return isOpen == false && canRehide ? .rehide : .wait }
            return elapsed >= .milliseconds(1400) ? .manual : .wait
        }
    }
}

@MainActor
enum SystemMenuBar {
    struct Owner: Codable, Equatable {
        let bundleID: String
        let name: String
        let settingsNames: [String]
        var itemCount: Int

        @MainActor var appIcon: NSImage? {
            if let icon = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.icon { return icon }
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
            return NSWorkspace.shared.icon(forFile: url.path)
        }
    }

    struct Item {
        var owner: Owner
        let frame: CGRect
        let element: AXUIElement
        let isVisible: Bool
    }

    struct ItemSnapshot {
        private(set) var visible: [Item] = []
        private(set) var overflow: [Item] = []
        let canExpandOverflow: Bool

        init(items: [Item] = [], canExpandOverflow: Bool = false) {
            self.canExpandOverflow = canExpandOverflow
            let counts = Dictionary(grouping: items, by: \.owner.bundleID).mapValues(\.count)
            for var item in items {
                item.owner.itemCount = counts[item.owner.bundleID, default: 1]
                if item.isVisible { visible.append(item) }
                else { overflow.append(item) }
            }
        }
    }

    enum VisibilityResult {
        case changed, unchanged, unavailable, unconfirmed, settingsInUse

        var confirmed: Bool { self == .changed || self == .unchanged }
    }

    enum HiddenPressResult: Equatable {
        case opened, unavailable, unconfirmed
    }

    enum ShortcutOpenResult: Equatable {
        case appUnavailable, notReady, needsReveal
        case pressed(HiddenPressResult)
    }

    enum ShortcutProbe {
        case hiddenItemNotExposed
        case resolved(ShortcutOpenResult)
    }

    enum ShortcutTargetStartup {
        case running, starting
    }

    struct SettingsTitles {
        private(set) var heading: Set<String> = ["Menu Bar Controls", "菜单栏控制", "選單列控制項目", "選單列控制"]
        private(set) var open: Set<String>
        private(set) var close: Set<String> = ["Done", "完成"]

        init(bundle: Bundle?) {
            open = Set(heading.flatMap { [$0, $0 + "…", $0 + "..."] })
            guard #available(macOS 15.4, *), let bundle else { return }
            // Settings can use a different language from NotchGauge. Match exact titles from its own resources.
            for localization in bundle.localizations {
                let language = [Locale.Language(identifier: localization)]
                let title = bundle.localizedString(forKey: "Menu Bar Controls", value: nil, table: nil, localizations: language)
                heading.insert(title)
                open.insert(title)
                open.insert(bundle.localizedString(forKey: "Menu Bar Controls…", value: nil, table: nil, localizations: language))
                close.insert(bundle.localizedString(forKey: "Done", value: nil, table: nil, localizations: language))
            }
        }
    }

    private static let settingsID = "com.apple.systempreferences"
    private static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!
    static let settingsTitles = SettingsTitles(bundle: Bundle(path: "/System/Library/ExtensionKit/Extensions/ControlCenterSettings.appex"))
    private static let overflowID = "menu-bar-overflow-indicator"

    static func value<T>(_ element: AXUIElement, _ key: String, as type: T.Type = T.self) -> T? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value as? T
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) ?? []
    }

    private static func tree(_ root: AXUIElement, depth: Int = 12) -> [AXUIElement] {
        guard depth > 0 else { return [root] }
        return [root] + children(root).flatMap { tree($0, depth: depth - 1) }
    }

    private static func process(_ app: NSRunningApplication) -> AXUIElement {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        return element
    }

    private static func pid(_ element: AXUIElement) -> pid_t? {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success ? pid : nil
    }

    static func rect(_ element: AXUIElement) -> CGRect? {
        guard let position: AXValue = value(element, kAXPositionAttribute),
              let size: AXValue = value(element, kAXSizeAttribute) else { return nil }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(size, .cgSize, &dimensions),
              !CGRect(origin: point, size: dimensions).isNull else { return nil }
        return CGRect(origin: point, size: dimensions)
    }

    private static var agent: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent").first
    }

    private static func bar(on display: CGRect) -> AXUIElement? {
        guard let agent, let windows: [AXUIElement] = value(process(agent), kAXWindowsAttribute) else { return nil }
        return windows.first {
            guard let bounds = rect($0) else { return false }
            return abs(bounds.minY - display.minY) < 4 && abs(bounds.minX - display.minX) < 4
        }
    }

    static func overflow(on display: CGRect, expanded: Bool) -> AXUIElement? {
        guard let bar = bar(on: display) else { return nil }
        let identifier = expanded ? overflowID + "-expanded" : overflowID
        return children(bar).first { (value($0, kAXIdentifierAttribute) as String?) == identifier }
    }

    static func drawOverflow(on display: CGRect) -> Bool {
        guard let icon = overflow(on: display, expanded: false) else { return false }
        return AXUIElementPerformAction(icon, kAXPressAction as CFString) == .success
    }

    static func itemSnapshot(on display: CGRect) -> ItemSnapshot {
        guard let agent, let window = bar(on: display) else { return ItemSnapshot() }
        let groups = children(window)
        let overflowControl = groups.first { (value($0, kAXIdentifierAttribute) as String?) == overflowID }
        let collapsedArrow = overflowControl.flatMap(rect)

        let framed = groups.compactMap { group -> (AXUIElement, CGRect)? in
            guard let frame = rect(group), (8...400).contains(frame.width), (10...65).contains(frame.height),
                  display.insetBy(dx: -1, dy: -1).contains(frame),
                  abs(frame.minY - display.minY) < 12 else { return nil }
            return (group, frame)
        }
        let items = framed.compactMap { element, frame -> Item? in
            guard let child = children(element).first, let ownerPID = pid(child), ownerPID != agent.processIdentifier,
                  let app = NSRunningApplication(processIdentifier: ownerPID), let bundleID = app.bundleIdentifier,
                  !bundleID.hasPrefix("com.apple."),
                  bundleID != Bundle.main.bundleIdentifier else { return nil }
            let bundle = app.bundleURL.flatMap(Bundle.init(url:))
            let name = app.localizedName ?? bundleID
            let variants = [name, bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
                            bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String,
                            app.bundleURL?.deletingPathExtension().lastPathComponent].compactMap { $0 }
            let isVisible = (collapsedArrow.map { frame.minX >= $0.maxX - 1 } ?? true)
                && !framed.contains { other, bounds in
                    !CFEqual(element, other) && MenuBarManagementPolicy.overlaps(frame, bounds)
                }
            return Item(owner: Owner(bundleID: bundleID, name: name, settingsNames: variants, itemCount: 1),
                        frame: frame, element: element, isVisible: isVisible)
        }.sorted { $0.frame.minX < $1.frame.minX }
        return ItemSnapshot(items: items, canExpandOverflow: overflowControl != nil)
    }

    private static func extras(_ app: NSRunningApplication) -> [AXUIElement] {
        guard let bar = extrasBar(app).element else { return [] }
        return menuItems(in: bar)
    }

    private static func extrasBar(_ app: NSRunningApplication) -> (error: AXError, element: AXUIElement?) {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(process(app), kAXExtrasMenuBarAttribute as CFString, &value)
        guard result == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return (result, nil)
        }
        let element = value as! AXUIElement
        return (result, element)
    }

    private static func menuItems(in bar: AXUIElement) -> [AXUIElement] {
        children(bar).filter {
            let role: String? = value($0, kAXRoleAttribute)
            return role == kAXMenuBarItemRole || role == kAXMenuItemRole || role == kAXButtonRole
        }
    }

    static func openShortcut(
        startIfNeeded: () async -> ShortcutTargetStartup?,
        probe: () -> ShortcutProbe?,
        timeout: Duration = .seconds(7),
        now: () -> ContinuousClock.Instant = { .now },
        pause: () async throws -> Void = { try await Task.sleep(for: .milliseconds(175)) }
    ) async -> ShortcutOpenResult {
        guard !Task.isCancelled, let startup = await startIfNeeded() else { return .appUnavailable }
        let deadline = now() + timeout
        var firstAbsent: ContinuousClock.Instant?
        while !Task.isCancelled {
            let observation = probe()
            let observed = now()
            switch observation {
            case .resolved(let result):
                return result
            case .hiddenItemNotExposed:
                let first = firstAbsent ?? observed
                firstAbsent = first
                if observed >= deadline || (startup == .running && first.duration(to: observed) >= .milliseconds(2500)) {
                    return .needsReveal
                }
            case nil:
                firstAbsent = nil
            }
            guard observed < deadline else { break }
            do { try await pause() } catch { break }
        }
        return .notReady
    }

    static func startShortcutTarget(bundleID: String) async -> ShortcutTargetStartup? {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            let recentlyStarted = app.launchDate.map { Date().timeIntervalSince($0) < 7 } ?? false
            return !app.isFinishedLaunching || recentlyStarted ? .starting : .running
        }
        let workspace = NSWorkspace.shared
        guard let url = workspace.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        guard let app = try? await workspace.openApplication(at: url, configuration: configuration),
              app.bundleIdentifier == bundleID, !app.isTerminated else { return nil }
        return .starting
    }

    static func readyShortcutTarget(bundleID: String) -> NSRunningApplication? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard apps.count == 1, let app = apps.first, app.isFinishedLaunching, !app.isTerminated else { return nil }
        return app
    }

    static func probeHiddenShortcut(owner: Owner, index: Int) -> ShortcutProbe? {
        guard let app = readyShortcutTarget(bundleID: owner.bundleID) else { return nil }
        let (error, bar) = extrasBar(app)
        if error == .noValue || error == .attributeUnsupported { return .hiddenItemNotExposed }
        guard let bar else { return nil }
        let items = menuItems(in: bar)
        guard items.count == owner.itemCount, items.indices.contains(index),
              items.allSatisfy({ pid($0) == app.processIdentifier }) else { return nil }
        // Hidden items have no reliable on-screen ordering. Resolve a multi-item app by geometry after revealing it.
        guard items.count == 1 else { return .resolved(.needsReveal) }
        let item = items[index]
        guard let actions = menuActions(on: item) else { return nil }
        guard let action = preferredMenuAction(in: actions) else { return .resolved(.needsReveal) }
        guard let result = press(action, on: item, owner: owner) else { return nil }
        return .resolved(.pressed(result))
    }

    static func pressOriginal(owner: Owner, index: Int, display: CGRect) async -> HiddenPressResult {
        var expandedHere = false
        var outcome = HiddenPressResult.unavailable
        defer {
            if expandedHere, outcome == .unavailable, let button = overflow(on: display, expanded: true) {
                AXUIElementPerformAction(button, kAXPressAction as CFString)
            }
        }
        for attempt in 0..<14 {
            let apps = NSRunningApplication.runningApplications(withBundleIdentifier: owner.bundleID)
            guard apps.count == 1, let app = apps.first else { return .unavailable }
            let drawn = itemSnapshot(on: display).visible.filter { $0.owner.bundleID == owner.bundleID }
            guard drawn.count == owner.itemCount, drawn.indices.contains(index) else {
                if attempt == 4 { expandedHere = drawOverflow(on: display) }
                try? await Task.sleep(for: .milliseconds(125))
                continue
            }
            let target = drawn[index]
            let items = extras(app).sorted { (rect($0)?.minX ?? 0) < (rect($1)?.minX ?? 0) }
            if items.count == owner.itemCount, items.indices.contains(index),
               let frame = rect(items[index]), !frame.isEmpty,
               target.frame.contains(CGPoint(x: frame.midX, y: frame.midY)),
               let result = press(items[index], owner: owner) {
                outcome = result
                return outcome
            }
            if owner.itemCount == 1, let agent,
               let extras: AXUIElement = value(process(agent), kAXExtrasMenuBarAttribute) {
                let proxies = children(extras).filter { pid($0) == app.processIdentifier }
                if proxies.count == 1, let proxy = proxies.first,
                   let frame = rect(proxy), !frame.isEmpty,
                   target.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) {
                    for element in children(proxy) + [proxy] {
                        if let result = press(element, owner: owner) {
                            outcome = result
                            return outcome
                        }
                    }
                }
            }
            if let result = press(target.element, owner: owner) {
                outcome = result
                return outcome
            }
            try? await Task.sleep(for: .milliseconds(125))
        }
        return outcome
    }

    private static func menuActions(on element: AXUIElement) -> [String]? {
        AXUIElementSetMessagingTimeout(element, 0.3)
        var actions: CFArray?
        guard AXUIElementCopyActionNames(element, &actions) == .success else { return nil }
        return actions as? [String] ?? []
    }

    private static func preferredMenuAction(in actions: [String]) -> String? {
        [kAXShowMenuAction as String, kAXPressAction as String].first(where: actions.contains)
    }

    private static func press(_ element: AXUIElement, owner: Owner) -> HiddenPressResult? {
        guard let actions = menuActions(on: element), let action = preferredMenuAction(in: actions) else { return nil }
        return press(action, on: element, owner: owner)
    }

    private static func press(_ action: String, on element: AXUIElement, owner: Owner) -> HiddenPressResult? {
        switch AXUIElementPerformAction(element, action as CFString) {
        case .success: return .opened
        case .cannotComplete: return menuIsOpen(for: owner) == true ? .opened : .unconfirmed
        default: return nil
        }
    }

    static func menuIsOpen(for owner: Owner) -> Bool? {
        let owners = Set(NSRunningApplication.runningApplications(withBundleIdentifier: owner.bundleID).map(\.processIdentifier))
        guard !owners.isEmpty else { return false }
        guard let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] else { return nil }
        let popupMenuLayer = CGWindowLevelForKey(.popUpMenuWindow)
        return windows.contains { window in
            (window[kCGWindowLayer as String] as? Int32) == popupMenuLayer
                && (window[kCGWindowOwnerPID as String] as? pid_t).map(owners.contains) == true
        }
    }

    static func move(_ item: Item, past target: Item, direction: Int, display: CGRect) async -> Bool {
        guard CGPreflightPostEventAccess(), item.owner.bundleID != target.owner.bundleID else { return false }
        let items = itemSnapshot(on: display).visible
        let sources = items.filter { $0.owner.bundleID == item.owner.bundleID }
        let targets = items.filter { $0.owner.bundleID == target.owner.bundleID }
        guard sources.count == 1, targets.count == 1, let source = sources.first, let neighbor = targets.first,
              source.owner.itemCount == 1, neighbor.owner.itemCount == 1,
              let point = MenuBarManagementPolicy.dropPoint(from: source.frame, beside: neighbor.frame, direction: direction) else { return false }
        guard await postDrag(from: CGPoint(x: source.frame.midX, y: source.frame.midY), to: point) else { return false }
        for _ in 0..<10 {
            try? await Task.sleep(for: .milliseconds(100))
            let current = itemSnapshot(on: display).visible
            guard let a = current.firstIndex(where: { $0.owner.bundleID == source.owner.bundleID }),
                  let b = current.firstIndex(where: { $0.owner.bundleID == neighbor.owner.bundleID }) else { continue }
            if direction == -1 ? a < b : a > b { return true }
        }
        return false
    }

    private static func postDrag(from start: CGPoint, to end: CGPoint) async -> Bool {
        guard !CGEventSource.buttonState(.combinedSessionState, button: .left),
              !CGEventSource.buttonState(.hidSystemState, button: .left) else { return false }
        let originalFlags = CGEventSource.flagsState(.combinedSessionState)
        let heldModifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
        guard CGEventSource.flagsState(.hidSystemState).intersection(heldModifiers).isEmpty,
              originalFlags.intersection(heldModifiers).isEmpty,
              let source = CGEventSource(stateID: .combinedSessionState) else { return false }
        let originalPointer = CGEvent(source: nil)?.location
        let commandKey: CGKeyCode = 55
        let commandFlags = originalFlags.union(.maskCommand)
        let eventNumber = Int64.random(in: 1...Int64(UInt16.max))
        guard let commandDown = CGEvent(keyboardEventSource: source, virtualKey: commandKey, keyDown: true),
              let commandUp = CGEvent(keyboardEventSource: source, virtualKey: commandKey, keyDown: false) else { return false }
        commandDown.type = .flagsChanged
        commandDown.flags = commandFlags
        commandUp.type = .flagsChanged
        commandUp.flags = originalFlags

        func mouse(_ type: CGEventType, at point: CGPoint, flags: CGEventFlags) -> CGEvent? {
            let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
            event?.flags = flags
            event?.setIntegerValueField(.mouseEventClickState, value: 1)
            event?.setIntegerValueField(.mouseEventNumber, value: eventNumber)
            return event
        }
        guard let move = mouse(.mouseMoved, at: start, flags: originalFlags),
              let down = mouse(.leftMouseDown, at: start, flags: commandFlags),
              let up = mouse(.leftMouseUp, at: end, flags: commandFlags) else { return false }
        let drag = (1...10).compactMap { step in
            let point = CGPoint(x: start.x + (end.x - start.x) * CGFloat(step) / 10, y: start.y)
            return mouse(.leftMouseDragged, at: point, flags: commandFlags)
        }
        guard drag.count == 10, CGWarpMouseCursorPosition(start) == .success else { return false }
        defer {
            commandUp.post(tap: .cghidEventTap)
            if let originalPointer { CGWarpMouseCursorPosition(originalPointer) }
        }

        // MenuBarAgent requires a real modifier transition before pickup in addition to flags on the mouse events.
        move.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(100))
        commandDown.post(tap: .cghidEventTap)
        try? await Task.sleep(for: .milliseconds(100))
        guard CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand), !Task.isCancelled else { return false }
        down.post(tap: .cghidEventTap)
        var released = false
        defer { if !released { up.post(tap: .cghidEventTap) } }
        try? await Task.sleep(for: .milliseconds(120))
        for event in drag {
            guard !Task.isCancelled else { return false }
            event.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(35))
        }
        try? await Task.sleep(for: .milliseconds(200))
        up.post(tap: .cghidEventTap)
        released = true
        try? await Task.sleep(for: .milliseconds(125))
        return !Task.isCancelled
    }

    static func setAllowed(
        _ allowed: Bool, for owner: Owner, closeOpenedWindow: Bool = false,
        allowSettingsNavigation: Bool = true, beforeChange: () -> Void = {}
    ) async -> VisibilityResult {
        let front = NSWorkspace.shared.frontmostApplication
        let before = NSRunningApplication.runningApplications(withBundleIdentifier: settingsID).first
        let existingWindows = before.flatMap { value(process($0), kAXWindowsAttribute, as: [AXUIElement].self) }
        let canCloseWindow = closeOpenedWindow && (before == nil || (existingWindows?.isEmpty == true && before?.isActive == false))
        var ownedWindow: AXUIElement?
        var openedSheet = false
        var attemptedSheet = false
        let existingSheet = before.flatMap { controlsSheet(in: process($0)) }
        if existingSheet == nil, existingWindows?.contains(where: { !sheets(in: $0).isEmpty }) == true {
            return allowSettingsNavigation ? .unavailable : .settingsInUse
        }
        let atMenuBar = existingSheet != nil || existingWindows?.contains {
            button(in: $0, names: settingsTitles.open) != nil
        } == true
        if !atMenuBar {
            guard MenuBarManagementPolicy.canNavigateSettings(hasExistingApp: before != nil,
                windowCount: existingWindows?.count, isActive: before?.isActive == true,
                userConfirmed: allowSettingsNavigation) else { return .settingsInUse }
            let workspace = NSWorkspace.shared
            guard let appURL = workspace.urlForApplication(withBundleIdentifier: settingsID) else { return .unavailable }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            configuration.addsToRecentItems = false
            if closeOpenedWindow { configuration.promptsUserIfNeeded = false }
            guard (try? await workspace.open([settingsURL], withApplicationAt: appURL, configuration: configuration)) != nil else {
                return .unavailable
            }
        }
        defer {
            if front?.bundleIdentifier != settingsID,
               NSWorkspace.shared.frontmostApplication?.bundleIdentifier == settingsID { _ = front?.activate() }
        }

        var result = VisibilityResult.unavailable
        for _ in 0..<30 {
            if let settings = NSRunningApplication.runningApplications(withBundleIdentifier: settingsID).first {
                let ax = process(settings)
                let windows = settingsWindows(ax)
                if canCloseWindow, windows.count == 1 { ownedWindow = windows.first }
                if let sheet = controlsSheet(in: ax) {
                    result = await setSwitch(in: sheet, names: owner.settingsNames, allowed: allowed, beforeChange: beforeChange)
                    break
                }
                if !attemptedSheet, let window = windows.first,
                   let control = button(in: window, names: settingsTitles.open) {
                    attemptedSheet = true
                    let result = AXUIElementPerformAction(control, kAXPressAction as CFString)
                    openedSheet = result == .success || result == .cannotComplete
                }
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        if let settings = NSRunningApplication.runningApplications(withBundleIdentifier: settingsID).first {
            if openedSheet, let sheet = controlsSheet(in: process(settings)),
               let close = button(in: sheet, names: settingsTitles.close) {
                AXUIElementPerformAction(close, kAXPressAction as CFString)
            }
            if let ownedWindow {
                for _ in 0..<8 {
                    guard !settings.isActive else { break }
                    if sheets(in: ownedWindow).isEmpty,
                       let close: AXUIElement = value(ownedWindow, kAXCloseButtonAttribute) {
                        AXUIElementPerformAction(close, kAXPressAction as CFString)
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
        }
        return result
    }

    private static func settingsWindows(_ root: AXUIElement) -> [AXUIElement] { value(root, kAXWindowsAttribute) ?? [] }
    private static func sheets(in root: AXUIElement) -> [AXUIElement] {
        children(root).filter { (value($0, kAXRoleAttribute) as String?) == kAXSheetRole }
    }

    private static func name(_ element: AXUIElement) -> String {
        if let title: String = value(element, kAXTitleAttribute), !title.isEmpty { return title }
        if let description: String = value(element, kAXDescriptionAttribute), !description.isEmpty { return description }
        let label: AXUIElement? = value(element, kAXTitleUIElementAttribute)
        return label.flatMap { value($0, kAXValueAttribute) as String? } ?? ""
    }

    private static func controlsSheet(in root: AXUIElement) -> AXUIElement? {
        let matches = settingsWindows(root).flatMap { sheets(in: $0) }.filter { sheet in
            tree(sheet).contains { entry in
                (value(entry, kAXRoleAttribute) as String?) == kAXHeadingRole
                    && settingsTitles.heading.contains((value(entry, kAXValueAttribute) as String?) ?? name(entry))
            }
        }
        return matches.count == 1 ? matches.first : nil
    }

    private static func button(in root: AXUIElement, names: Set<String>) -> AXUIElement? {
        let matches = tree(root).filter { element in
            (value(element, kAXRoleAttribute) as String?) == kAXButtonRole && names.contains(name(element))
        }
        return matches.count == 1 ? matches.first : nil
    }

    private static func setSwitch(in sheet: AXUIElement, names: [String], allowed: Bool,
                                  beforeChange: () -> Void) async -> VisibilityResult {
        let switches = tree(sheet).filter { (value($0, kAXSubroleAttribute) as String?) == "AXSwitch" }
        let labels = switches.map(name)
        guard let index = MenuBarManagementPolicy.switchIndex(names: labels, appNames: names),
              let current: NSNumber = value(switches[index], kAXValueAttribute) else { return .unavailable }
        let control = switches[index]
        if current.boolValue == allowed { return .unchanged }
        beforeChange()
        let result = AXUIElementPerformAction(control, kAXPressAction as CFString)
        guard result == .success || result == .cannotComplete else { return .unavailable }
        for _ in 0..<10 {
            if (value(control, kAXValueAttribute) as NSNumber?)?.boolValue == allowed { return .changed }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return .unconfirmed
    }
}

@MainActor
final class IslandMenuBarController: ObservableObject {
    enum Action {
        case grant, systemSettings, showOverflow
        case hide(SystemMenuBar.Owner), show(SystemMenuBar.Owner), open(SystemMenuBar.Owner, Int)
        case move(SystemMenuBar.Item, SystemMenuBar.Item, Int)
    }

    struct AppRow: Identifiable {
        let owner: SystemMenuBar.Owner
        let moveLeft: Action?
        let moveRight: Action?

        var id: String { owner.bundleID }
    }

    struct Layout {
        var visible: [AppRow] = []
        var overflow: [AppRow] = []
        var canExpandOverflow = false
    }

    private let hiddenKey = "menuBarManagement.hiddenApps"
    private let revealedKey = "menuBarManagement.temporarilyShown"
    private let preferences: AppPreferences
    private let defaults: UserDefaults
    @Published private(set) var hidden: [SystemMenuBar.Owner] = []
    @Published private(set) var temporarilyShown: Set<String> = []
    @Published private(set) var working = false
    @Published private(set) var openingShortcut: String?
    private var menuAccessPrompt: NSPanel?
    private var watching: [String: UUID] = [:]

    init(preferences: AppPreferences, defaults: UserDefaults = .standard,
         bundleIdentifier: String? = Bundle.main.bundleIdentifier,
         developmentDefaults: () -> UserDefaults? = {
             UserDefaults(suiteName: ActivityChannelIdentity.developmentBundleIdentifier)
         }) {
        self.preferences = preferences
        self.defaults = defaults
        if let data = defaults.data(forKey: hiddenKey) {
            hidden = (try? JSONDecoder().decode([SystemMenuBar.Owner].self, from: data)) ?? []
        } else if defaults.object(forKey: hiddenKey) == nil,
                  bundleIdentifier == ActivityChannelIdentity.distributionBundleIdentifier,
                  let data = developmentDefaults()?.data(forKey: hiddenKey),
                  let previous = try? JSONDecoder().decode([SystemMenuBar.Owner].self, from: data) {
            hidden = previous
            defaults.set(data, forKey: hiddenKey)
        }
        temporarilyShown = Set(defaults.stringArray(forKey: revealedKey) ?? [])
    }

    var hasAccess: Bool { AXIsProcessTrusted() }

    func layout(on display: CGRect) -> Layout {
        guard #available(macOS 27.0, *), hasAccess else { return Layout() }
        let snapshot = SystemMenuBar.itemSnapshot(on: display)
        return Layout(
            visible: rows(from: snapshot.visible, sortable: true),
            overflow: rows(from: snapshot.overflow, sortable: false),
            canExpandOverflow: snapshot.canExpandOverflow
        )
    }

    func perform(_ action: Action, on display: CGRect) {
        guard !working, #available(macOS 27.0, *) else { return }
        working = true
        Task { @MainActor in
            // Fast paths should never flash a spinner.
            let indicator = Task { @MainActor in
                guard case .open(let owner, let index) = action else { return }
                do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
                self.openingShortcut = "\(owner.bundleID):\(index)"
            }
            defer {
                indicator.cancel()
                openingShortcut = nil
                working = false
            }
            await execute(action, display: display)
        }
    }

    private var localized: AppCopy { preferences.copy }

    private func rows(from items: [SystemMenuBar.Item], sortable: Bool) -> [AppRow] {
        let hiddenIDs = Set(hidden.map(\.bundleID))
        let candidates = items.filter { !hiddenIDs.contains($0.owner.bundleID) }
        var seen: Set<String> = []
        return candidates.enumerated().compactMap { index, row in
            guard seen.insert(row.owner.bundleID).inserted else { return nil }
            func move(_ direction: Int) -> Action? {
                let neighbor = index + direction
                guard sortable, row.owner.itemCount == 1, candidates.indices.contains(neighbor),
                      candidates[neighbor].owner.itemCount == 1 else { return nil }
                return .move(row, candidates[neighbor], direction)
            }
            return AppRow(owner: row.owner, moveLeft: move(-1), moveRight: move(1))
        }
    }

    private func execute(_ action: Action, display: CGRect) async {
        switch action {
        case .grant:
            await openAccessibilitySettings(requestAccess: true)
        case .systemSettings:
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")!)
        case .showOverflow:
            guard SystemMenuBar.drawOverflow(on: display) else { return reportFailure() }
        case .hide(let requested):
            let existing = hidden.first { $0.bundleID == requested.bundleID }
            let owner: SystemMenuBar.Owner
            if let existing { owner = existing }
            else {
                let snapshot = SystemMenuBar.itemSnapshot(on: display)
                owner = (snapshot.visible + snapshot.overflow).first { $0.owner.bundleID == requested.bundleID }?.owner ?? requested
            }
            let result = await SystemMenuBar.setAllowed(false, for: owner) { self.rememberHidden(owner) }
            if result == .unavailable, existing == nil {
                hidden.removeAll { $0.bundleID == owner.bundleID }
                save()
            }
            guard result.confirmed else { return reportFailure() }
            rememberHidden(owner)
            temporarilyShown.remove(owner.bundleID)
            watching.removeValue(forKey: owner.bundleID)
            save()
        case .show(let owner):
            guard await SystemMenuBar.setAllowed(true, for: owner).confirmed else { return reportFailure() }
            hidden.removeAll { $0.bundleID == owner.bundleID }
            temporarilyShown.remove(owner.bundleID)
            watching.removeValue(forKey: owner.bundleID)
            save()
        case .open(let owner, let index):
            guard hasAccess else { return reportMissingMenuAccess() }
            let opening = await SystemMenuBar.openShortcut(startIfNeeded: {
                await SystemMenuBar.startShortcutTarget(bundleID: owner.bundleID)
            }, probe: {
                SystemMenuBar.probeHiddenShortcut(owner: owner, index: index)
            })
            guard !Task.isCancelled else { return }
            guard hasAccess else { return reportMissingMenuAccess() }
            var allowSettingsNavigation = false
            switch opening {
            case .pressed(let result):
                return await finishOpening(result, owner: owner)
            case .appUnavailable:
                return reportFailure()
            case .notReady:
                guard SystemMenuBar.readyShortcutTarget(bundleID: owner.bundleID) != nil else { return reportFailure() }
                guard confirmTemporaryReveal(owner) else { return }
                allowSettingsNavigation = true
            case .needsReveal:
                break
            }
            let wasTemporarilyShown = temporarilyShown.contains(owner.bundleID)
            let rememberReveal = {
                self.temporarilyShown.insert(owner.bundleID)
                self.save()
            }
            var result = await SystemMenuBar.setAllowed(true, for: owner, closeOpenedWindow: true,
                allowSettingsNavigation: allowSettingsNavigation, beforeChange: rememberReveal)
            if result == .settingsInUse {
                guard confirmTemporaryReveal(owner, settingsInUse: true) else { return }
                result = await SystemMenuBar.setAllowed(true, for: owner, closeOpenedWindow: true,
                    beforeChange: rememberReveal)
            }
            if result == .unavailable, !wasTemporarilyShown {
                temporarilyShown.remove(owner.bundleID)
                save()
            }
            guard result.confirmed else { return reportFailure() }
            if result == .unchanged, !temporarilyShown.contains(owner.bundleID) {
                hidden.removeAll { $0.bundleID == owner.bundleID }
                save()
            }
            let press = await SystemMenuBar.pressOriginal(owner: owner, index: index, display: display)
            await finishOpening(press, owner: owner)
        case .move(let source, let target, let direction):
            guard await SystemMenuBar.move(source, past: target, direction: direction, display: display) else { return reportFailure() }
        }
    }

    private func finishOpening(_ result: SystemMenuBar.HiddenPressResult, owner: SystemMenuBar.Owner) async {
        if temporarilyShown.contains(owner.bundleID) {
            if result == .unavailable, SystemMenuBar.menuIsOpen(for: owner) == false {
                if await rehide(owner) == .settingsInUse { watchMenu(owner, readyToRehide: true) }
            } else {
                watchMenu(owner)
            }
        }
        if result != .opened { reportFailure() }
    }

    private func watchMenu(_ owner: SystemMenuBar.Owner, readyToRehide: Bool = false) {
        let session = UUID()
        watching[owner.bundleID] = session
        let clock = ContinuousClock()
        let start = clock.now
        let observedMenu = readyToRehide ? true : SystemMenuBar.menuIsOpen(for: owner)
        Task { @MainActor [weak self] in
            var watch = MenuBarManagementPolicy.MenuWatch(isOpen: observedMenu)
            defer {
                if self?.watching[owner.bundleID] == session { self?.watching.removeValue(forKey: owner.bundleID) }
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self, hasAccess, watching[owner.bundleID] == session,
                      temporarilyShown.contains(owner.bundleID) else { return }
                switch watch.poll(isOpen: SystemMenuBar.menuIsOpen(for: owner), elapsed: start.duration(to: clock.now), canRehide: !working) {
                case .wait: break
                case .manual: return
                case .rehide:
                    working = true
                    let result = await rehide(owner)
                    working = false
                    guard result == .settingsInUse else { return }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
    }

    private func rehide(_ owner: SystemMenuBar.Owner) async -> SystemMenuBar.VisibilityResult {
        guard hasAccess else { return .unavailable }
        let result = await SystemMenuBar.setAllowed(false, for: owner, closeOpenedWindow: true,
                                                    allowSettingsNavigation: false)
        if result.confirmed {
            temporarilyShown.remove(owner.bundleID)
            watching.removeValue(forKey: owner.bundleID)
            save()
        }
        return result
    }

    private func rememberHidden(_ owner: SystemMenuBar.Owner) {
        guard !hidden.contains(where: { $0.bundleID == owner.bundleID }) else { return }
        hidden.append(owner)
        save()
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(hidden), forKey: hiddenKey)
        defaults.set(Array(temporarilyShown), forKey: revealedKey)
    }

    private func reportMissingMenuAccess() {
        if menuAccessPrompt?.isVisible != true {
            let title = localized.text("需要辅助功能权限", "Accessibility Permission Required")
            let content = VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 64, height: 64)
                        .padding(.bottom, 6)
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.system(size: 13, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                        .accessibilityAddTraits(.isHeader)
                    Text(localized.text("授权 NotchGauge 后，可直接从隐藏图标打开应用的原菜单。",
                                        "Allow NotchGauge to open an app’s original menu from its hidden icon."))
                        .font(.system(size: 13))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 2)
                }
                .frame(width: 220, alignment: .leading)
                .padding(.horizontal, 4)

                HStack(spacing: 8) {
                    Button { [weak self] in
                        self?.menuAccessPrompt?.close()
                    } label: {
                        Text(localized.text("取消", "Cancel")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.cancelAction)
                    Button { [weak self] in
                        self?.menuAccessPrompt?.close()
                        Task { await openAccessibilitySettings(requestAccess: true) }
                    } label: {
                        Text(localized.text("前往授权", "Grant Access")).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                }
                .controlSize(.large)
            }
            .padding(16)
            .padding(.top, 4)
            .frame(width: 260)
            .background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
            let hostingView = NSHostingView(rootView: content)
            let panel = MenuBarAccessPanel(contentRect: NSRect(origin: .zero, size: hostingView.fittingSize),
                                           styleMask: [.borderless, .closable], backing: .buffered, defer: false)
            panel.title = title
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.contentView = hostingView
            panel.isReleasedWhenClosed = false
            panel.center()
            menuAccessPrompt = panel
        }
        menuAccessPrompt?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func reportFailure() {
        let alert = NSAlert()
        alert.messageText = localized.text("无法完成菜单栏操作", "Couldn’t Complete the Menu Bar Action")
        alert.informativeText = localized.text("请确认应用正在运行，并检查系统菜单栏设置和 NotchGauge 的辅助功能权限。", "Check that the app is running, then check Menu Bar settings and NotchGauge’s Accessibility permission.")
        alert.addButton(withTitle: localized.text("好", "OK"))
        NSApp.activate()
        alert.runModal()
    }

    private func confirmTemporaryReveal(_ owner: SystemMenuBar.Owner, settingsInUse: Bool = false) -> Bool {
        let alert = NSAlert()
        if settingsInUse {
            alert.messageText = localized.text("需要切换系统设置页面", "System Settings Is Open")
            alert.informativeText = localized.text(
                "临时显示“\(owner.name)”会把已打开的系统设置切换到「菜单栏」。",
                "Temporarily showing \(owner.name) will switch the open System Settings window to Menu Bar."
            )
        } else {
            alert.messageText = localized.text("菜单栏图标尚未就绪", "The Menu Bar Icon Isn’t Ready")
            alert.informativeText = localized.text(
                "暂时无法直接打开“\(owner.name)”的菜单。你可以稍后重试，或临时显示图标。临时显示可能会打开系统设置。",
                "Can’t open the menu for \(owner.name) directly right now. Try again later, or temporarily show its icon. This may open System Settings."
            )
        }
        alert.addButton(withTitle: localized.text("稍后重试", "Try Again Later"))
        alert.addButton(withTitle: localized.text("临时显示", "Show Temporarily"))
        NSApp.activate()
        return alert.runModal() == .alertSecondButtonReturn
    }
}

private final class MenuBarAccessPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}
