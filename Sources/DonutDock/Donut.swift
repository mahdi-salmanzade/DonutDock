import AppKit
import SwiftUI

/// The donut menu: what's in it, where it is, and what the pointer or keyboard is doing to it.
@Observable
final class Donut {
    private(set) var isOpen = false
    /// Whether it's the whole donut, or only the quarter ring. It stays as it was while the donut closes.
    private(set) var isFull = false
    private(set) var isAnimated = true
    private(set) var corner = Corner.bottomLeft
    private(set) var quarter = DonutLayout.quarter([], corner: .bottomLeft, metrics: Metrics(diagonal: 16))
    private(set) var full = DonutLayout.quarter([], corner: .bottomLeft, metrics: Metrics(diagonal: 16))
    private(set) var items: [String: DockItem] = [:]
    private(set) var icons: [String: NSImage] = [:]
    let badges: Badges

    private(set) var selection: DonutLayout.Target?
    /// What the icons swell around: the pointer, or the selected item when it's the keyboard.
    private(set) var spot: DonutLayout.Spot?
    private(set) var isPressed = false
    /// The item that was picked, while the donut closes.
    private(set) var picked: String?
    private(set) var isShowingMenu = false

    var layout: DonutLayout { isFull ? full : quarter }

    @ObservationIgnored var showSettings: () -> Void = {}
    /// Whether the user has yet to let us near other apps' windows, and what helps them with that.
    @ObservationIgnored var needsPermission: () -> Bool = { false }
    @ObservationIgnored var guideToPermission: () -> Void = {}
    @ObservationIgnored private let usage: Usage
    @ObservationIgnored private let contents: () -> DockContents
    @ObservationIgnored private let animates: () -> Bool
    @ObservationIgnored private let launch: (DockItem) -> Void
    @ObservationIgnored private let panel = DonutPanel()
    @ObservationIgnored private var screenCorner = CGPoint.zero
    @ObservationIgnored private var pointerHasArrived = false
    @ObservationIgnored private var lastToggle = Date.distantPast
    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored private var watchingBadges: Task<Void, Never>?
    @ObservationIgnored private var escape: HotKey?

    init(usage: Usage, badges: Badges, contents: @escaping () -> DockContents = { .current() }, animates: @escaping () -> Bool,
         launch: @escaping (DockItem) -> Void = { $0.open() }) {
        self.usage = usage
        self.badges = badges
        self.contents = contents
        self.animates = animates
        self.launch = launch
    }

    // MARK: Opening and closing

    /// Does the slow parts ahead of time, so the donut opens as quickly the first time as it does later.
    func warmUp() {
        guard let screen = NSScreen.main else { return }
        prepare(for: screen)
        fillPanel()
        emptyPanel()
    }

    private func fillPanel() {
        panel.contentView = DonutHostingView(rootView: DonutView(donut: self))
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    /// Glass in shapes of our own takes hundreds of megabytes, so it's only there while the donut is.
    private func emptyPanel() { panel.contentView = nil }

    /// Opens the quarter ring. With `keyboard`, it takes the keyboard too, so the arrow keys work.
    /// Otherwise the pointer is taken to be in the corner already.
    func open(in corner: Corner, of screen: NSScreen, keyboard: Bool = false) {
        guard !isOpen else { return }
        self.corner = corner
        isAnimated = animates()
        isFull = false
        (selection, spot, picked) = (nil, nil, nil)
        prepare(for: screen)

        panel.takesKeyboard = keyboard
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        fillPanel()  // tucked into the corner, for it to grow out of
        isOpen = true
        panel.fade(to: 1, duration: 0.12)

        pointerHasArrived = false
        if keyboard {
            panel.makeKey()
            panel.makeFirstResponder(panel.contentView)
            select(quarter.slots.first.map { .item($0.id) })
        } else {
            pointerMoved(to: screenCorner)  // so that a click counts even if the pointer stays put
        }
        listenForEscape()
        watchBadges()
    }

    /// Messages may come in while the donut is open.
    private func watchBadges() {
        watchingBadges = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                badges.refresh()
            }
        }
    }

    /// Without the keyboard, Esc has to be asked for separately.
    private func listenForEscape() {
        if !panel.takesKeyboard { escape = HotKey(.escape) { [weak self] in self?.close() } }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        stay()
        watchingBadges?.cancel()
        escape = nil
        isPressed = false
        panel.ignoresMouseEvents = picked == nil  // or the second half of a double click would go to whatever is underneath
        // The icon that was picked leaps out first.
        let leaps = picked != nil && isAnimated
        panel.fade(to: 0, duration: leaps ? 0.34 : 0.16, timing: leaps ? .easeIn : .default) { [weak self] in
            guard let self, !isOpen else { return }
            panel.orderOut(nil)
            emptyPanel()
        }
    }

    /// Swaps between the quarter ring and the full donut.
    func toggleFull() {
        guard isOpen else { return }
        if !isAnimated {
            let crossFade = CATransition()
            crossFade.duration = 0.2
            panel.contentView?.layer?.add(crossFade, forKey: nil)
        }
        isFull.toggle()
        lastToggle = .now
        pointerHasArrived = false
        select(nil)
        stay()
        // Back in the corner, the donut is no longer under the pointer. Give the user a moment to follow it there.
        if !isFull, !panel.takesKeyboard { leave(after: .seconds(1.5)) }
    }

    private func leave(after delay: Duration) {
        guard leaving == nil else { return }
        leaving = Task { [weak self] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { self?.close() }
        }
    }

    private func stay() {
        leaving?.cancel()
        leaving = nil
    }

    private func prepare(for screen: NSScreen) {
        let contents = contents()
        usage.seed(contents.apps)
        let known = Set(contents.apps.map(\.id))
        let elsewhere = usage.mostUsed(20).filter { !known.contains($0) }.compactMap(DockItem.init(bundleIdentifier:))
        let ranked = (contents.apps + elsewhere).sorted { usage.score($0.id) > usage.score($1.id) }

        let metrics = Metrics(diagonal: screen.diagonal)
        let arcs = DockContents.arcs(ranked: ranked, capacities: DonutLayout.quarterCapacities(metrics))
        let rings = contents.rings(of: metrics.perRing)
        let menuBar = corner.isBottom ? 0 : screen.frame.maxY - screen.visibleFrame.maxY
        quarter = .quarter(arcs.map { $0.map(\.id) }, corner: corner, metrics: metrics)
        full = .full(rings.map { $0.map(\.id) }, corner: corner, metrics: metrics, space: screen.frame.size,
                     inset: CGSize(width: 0, height: menuBar))

        items = Dictionary((contents.pinned + contents.others + arcs.joined()).map { ($0.id, $0) }) { first, _ in first }
        icons = items.mapValues(\.icon)
        badges.refresh()

        // Room for the donut, plus the names of the apps around its edge.
        let side = max(quarter.reach, full.reach) + 90
        screenCorner = corner.point(in: screen.frame)
        panel.setFrame(CGRect(x: corner.isLeft ? screenCorner.x : screenCorner.x - side,
                              y: corner.isBottom ? screenCorner.y : screenCorner.y - side, width: side, height: side), display: false)
    }

    // MARK: Pointer and keyboard

    func pointerMoved(to location: CGPoint) {
        guard isOpen, !isShowingMenu else { return }
        let point = CGPoint(x: location.x - screenCorner.x, y: location.y - screenCorner.y)
        let target = layout.target(at: point)
        // Everything outside the glass belongs to whatever is underneath, except the second half of a double click on the arrow.
        let isDoubleClick = -lastToggle.timeIntervalSinceNow < NSEvent.doubleClickInterval
        panel.ignoresMouseEvents = target == nil && !isPressed && !isDoubleClick
        if target != nil { pointerHasArrived = true }
        if pointerHasArrived { select(target, at: layout.spot(at: point)) }

        // The quarter ring goes away by itself, like the Dock. The full donut was asked for, so it stays.
        if isFull || hypot(point.x, point.y) < quarter.outerRadius + 40 {
            stay()
        } else if pointerHasArrived {
            leave(after: .milliseconds(300))
        }
    }

    func pointerPressed() { setPressed(isOpen && selection != nil) }

    func pointerReleased() {
        let wasPressed = isPressed
        setPressed(false)
        if wasPressed, let selection { choose(selection) }
    }

    private func setPressed(_ pressed: Bool) {
        withAnimation(isAnimated ? .easeOut(duration: 0.1) : nil) { isPressed = pressed }
    }

    func moveSelection(_ direction: CGVector) { select(layout.next(from: selection, toward: direction)) }

    func chooseSelection() { if let selection { choose(selection) } }

    /// `pointer` is where on the ring the pointer is, if that's what is selecting.
    private func select(_ target: DonutLayout.Target?, at pointer: DonutLayout.Spot? = nil) {
        var spot: DonutLayout.Spot?
        if case .item(let id) = target {
            spot = pointer ?? layout.slots.first { $0.id == id }.map { DonutLayout.Spot(ring: $0.ring, angle: $0.angle) }
        }
        guard target != selection || spot != self.spot else { return }
        // Follow the pointer closely, but spring up when it arrives.
        let motion: Animation? = if !isAnimated {
            nil
        } else if target == selection || spot?.ring == self.spot?.ring {
            .spring(duration: 0.16, bounce: 0)
        } else {
            .spring(duration: 0.3, bounce: 0.35)
        }
        withAnimation(motion) { (selection, self.spot) = (target, spot) }
    }

    func choose(_ target: DonutLayout.Target) {
        guard isOpen else { return }
        switch target {
        case .arrow: toggleFull()
        case .item(let id):
            if let item = items[id] { if item.kind == .donutDock { showSettings() } else { launch(item) } }
            picked = id
            close()
        }
    }

    func showMenu(in view: NSView) {
        guard isOpen, !isShowingMenu, let selection else { return }
        isShowingMenu = true
        escape = nil  // it belongs to the menu for now
        let item: DockItem? = if case .item(let id) = selection { items[id] } else { nil }
        Task { [weak self] in
            let (windows, recents) = await item?.lists() ?? ([], [])
            let open: @MainActor () -> Void = { self?.openMenu(for: item, windows: windows, recents: recents, in: view) }
            // If the menu opened right here, on the main queue, nothing else on that queue would get its turn until it closes.
            RunLoop.main.perform(inModes: [.common]) { MainActor.assumeIsolated(open) }
        }
    }

    private func openMenu(for item: DockItem?, windows: [AppWindow], recents: [RecentItem], in view: NSView) {
        defer { isShowingMenu = false }
        guard isOpen, let selection, let middle = layout.position(of: selection), let window = view.window, let screen = window.screen else { return }
        let menu = NSMenu()
        if let item, item.kind == .app, item.isRunning, needsPermission() {
            menu.addItem("Allow Window List…") { [weak self] in
                self?.close()
                self?.guideToPermission()
            }
            menu.addItem(.separator())
        }
        if let item, item.kind != .donutDock {
            item.addActions(to: menu, windows: windows, recents: recents) { [weak self] in self?.close() }
            badges.addAction(to: menu, for: item.id)
        } else {
            menu.addItem("DonutDock Settings…") { [weak self] in
                self?.close()
                self?.showSettings()
            }
            menu.addItem(.separator())
            menu.addItem("Quit DonutDock") { NSApp.terminate(nil) }
        }

        let size = layout.metrics.icon * (1 + DonutView.magnification)
        let icon = CGRect(x: screenCorner.x + middle.x - size / 2, y: screenCorner.y + middle.y - size / 2, width: size, height: size)
        let place = corner.place(menu: menu.sizeWhenOpen, from: icon, in: screen.visibleFrame)
        // AppKit wants to know where the first item goes, which is below the menu's margin. An empty menu is nothing but margins.
        let start = CGPoint(x: place.minX, y: place.maxY - NSMenu().size.height / 2)
        menu.popUp(positioning: nil, at: view.convert(window.convertPoint(fromScreen: start), from: nil), in: view)
        isShowingMenu = false
        if isOpen { listenForEscape() }
        pointerMoved(to: NSEvent.mouseLocation)
    }
}

extension NSScreen {
    /// In inches. Displays that don't say how big they are, such as projectors, are judged by their resolution.
    var diagonal: Double {
        let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
        let size = CGDisplayScreenSize(id)
        return size.width > 0 ? hypot(size.width, size.height) / 25.4 : (frame.height >= 1050 ? 16 : 14)
    }
}

/// The window the donut is drawn in. It only takes focus if the donut was opened with the keyboard.
final class DonutPanel: GlassPanel {
    var takesKeyboard = false
    private weak var previousKeyWindow: NSWindow?
    /// Whether another app is getting the keyboard back. AppKit would sooner pass it on to the settings, if they're open.
    private(set) static var isReturningKeyboard = false

    init() { super.init(level: .popUpMenu) }

    override var canBecomeKey: Bool { takesKeyboard }

    override func makeKey() {
        previousKeyWindow = NSApp.keyWindow
        super.makeKey()
    }

    override func orderOut(_ sender: Any?) {
        Self.isReturningKeyboard = previousKeyWindow == nil
        super.orderOut(sender)
        Self.isReturningKeyboard = false
    }
}

/// A window with nothing but what's drawn in it, which floats over the others without taking focus from the app in use.
class GlassPanel: NSPanel {
    init(level: Level) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { false }

    func fade(to alpha: CGFloat, duration: TimeInterval, timing: CAMediaTimingFunctionName = .default,
              then finish: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: timing)
            animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated(finish)
        }
    }

    /// AppKit draws Liquid Glass flat and grey in windows that aren't active, and this one never is. There's no public way
    /// to ask for the lively version, so this answers the private question AppKit asks itself. If a future macOS stops
    /// asking, the glass just looks flat.
    @objc(_hasActiveAppearance) private func hasActiveAppearance() -> Bool { true }
}

private final class DonutHostingView: NSHostingView<DonutView> {
    private var donut: Donut { rootView.donut }

    // The donut works out what's under the pointer itself, so everything comes here.
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self && $0.options.contains(.mouseMoved) }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { donut.pointerMoved(to: event.screenLocation) }
    override func mouseDragged(with event: NSEvent) { donut.pointerMoved(to: event.screenLocation) }
    override func mouseUp(with event: NSEvent) { donut.pointerReleased() }

    override func mouseDown(with event: NSEvent) {
        donut.pointerMoved(to: event.screenLocation)
        if event.modifierFlags.contains(.control) { donut.showMenu(in: self) } else { donut.pointerPressed() }
    }

    override func rightMouseDown(with event: NSEvent) {
        donut.pointerMoved(to: event.screenLocation)
        donut.showMenu(in: self)
    }

    override func keyDown(with event: NSEvent) {
        switch event.specialKey {
        case .leftArrow: donut.moveSelection(CGVector(dx: -1, dy: 0))
        case .rightArrow: donut.moveSelection(CGVector(dx: 1, dy: 0))
        case .upArrow: donut.moveSelection(CGVector(dx: 0, dy: 1))
        case .downArrow: donut.moveSelection(CGVector(dx: 0, dy: -1))
        case .carriageReturn, .enter: donut.chooseSelection()
        case .tab: donut.toggleFull()
        default:
            switch event.characters {
            case " ": donut.chooseSelection()
            case "\u{1B}": donut.close()
            default: super.keyDown(with: event)
            }
        }
    }
}
