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
    /// The one that's open, with its files in place of the apps.
    private(set) var folder: Folder?

    private(set) var selection: DonutLayout.Target?
    /// What the icons swell around: the pointer, or the selected item when it's the keyboard.
    private(set) var spot: DonutLayout.Spot?
    private(set) var isPressed = false
    /// What was picked, while the donut closes.
    private(set) var picked: DonutLayout.Target?
    private(set) var isShowingMenu = false

    var layout: DonutLayout { isFull ? full : quarter }

    /// The button that goes back to the apps while a folder is open: the first one, which is Downloads if it's there.
    var wayBack: QuickAction? {
        if folder == nil { nil } else if isFull { .downloads } else { plan.actions.first ?? .downloads }
    }

    @ObservationIgnored var downloads = DockItem.downloads
    @ObservationIgnored var read: (DockItem) async throws -> Folder = { try await Folder.read($0) }
    @ObservationIgnored var showSettings: () -> Void = {}
    /// Whether going back to the corner rolls out the full donut.
    @ObservationIgnored var rollsOutFromCorner: () -> Bool = { true }
    /// Whether the user has yet to let us near other apps' windows, and what helps them with that.
    @ObservationIgnored var needsPermission: () -> Bool = { false }
    @ObservationIgnored var guideToPermission: () -> Void = {}
    @ObservationIgnored private let usage: Usage
    @ObservationIgnored private let contents: () -> DockContents
    @ObservationIgnored private let animates: () -> Bool
    @ObservationIgnored private let actions: () -> [QuickAction]
    @ObservationIgnored private let launch: (DockItem) -> Void
    @ObservationIgnored private let run: (QuickAction) -> Void
    @ObservationIgnored private let panel = DonutPanel()
    @ObservationIgnored private var plan = Plan()
    @ObservationIgnored private var iconCache = IconCache()
    @ObservationIgnored private var firstFile = 0
    @ObservationIgnored private var reading: Task<Void, Never>?
    /// What there's a thumbnail of, or will be.
    @ObservationIgnored private var pictured: Set<String> = []
    @ObservationIgnored private var screen: NSScreen?
    @ObservationIgnored private var screenCorner = CGPoint.zero
    @ObservationIgnored private var pointer = CGPoint.zero
    @ObservationIgnored private var pointerHasArrived = false
    @ObservationIgnored private var cornerReturn = CornerReturn()
    @ObservationIgnored private var lastToggle = Date.distantPast
    @ObservationIgnored private var leaving: Task<Void, Never>?
    @ObservationIgnored private var watchingBadges: Task<Void, Never>?
    @ObservationIgnored private var escape: HotKey?

    init(usage: Usage, badges: Badges, contents: @escaping () -> DockContents = { .current() }, actions: @escaping () -> [QuickAction] = { [] },
         animates: @escaping () -> Bool, launch: @escaping (DockItem) -> Void = { $0.open() }, run: @escaping (QuickAction) -> Void = { $0.run() }) {
        self.usage = usage
        self.badges = badges
        self.contents = contents
        self.actions = actions
        self.animates = animates
        self.launch = launch
        self.run = run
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

    /// The pointer has come to rest in the corner. The first time that opens the quarter ring, and going back there rolls it out.
    func pointerRested(in corner: Corner, of screen: NSScreen) {
        guard isOpen else { return open(in: corner, of: screen) }
        guard corner.point(in: screen.frame) == screenCorner, !isShowingMenu else { return }
        if cornerReturn.pointerArrived(), !isFull, rollsOutFromCorner() { toggleFull() }
    }

    /// Opens the quarter ring. With `keyboard`, it takes the keyboard too, so the arrow keys work.
    /// Otherwise the pointer is taken to be in the corner already.
    func open(in corner: Corner, of screen: NSScreen, keyboard: Bool = false) {
        guard !isOpen else { return }
        self.corner = corner
        isAnimated = animates()
        isFull = false
        (selection, spot, picked) = (nil, nil, nil)
        self.screen = screen
        stopReading()
        prepare(for: screen)

        panel.takesKeyboard = keyboard
        panel.ignoresMouseEvents = true
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        fillPanel()  // tucked into the corner, for it to grow out of
        isOpen = true
        panel.fade(to: 1, duration: 0.12)

        pointerHasArrived = false
        cornerReturn = CornerReturn()
        if keyboard {
            panel.makeKey()
            panel.makeFirstResponder(panel.contentView)
            select(quarter.slots.first.map { .item($0.id) })
        } else {
            _ = cornerReturn.pointerArrived()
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
        if !isAnimated { crossFade() }
        isFull.toggle()
        lastToggle = .now
        pointerHasArrived = false
        cornerReturn = CornerReturn()  // following the donut back into the corner isn't asking for it to roll out again
        select(nil)
        stay()
        // Back in the corner, the donut is no longer under the pointer. Give the user a moment to follow it there.
        if !isFull, !panel.takesKeyboard { leave(after: .seconds(1.5)) }
        drawThumbnails()
    }

    private func crossFade() {
        let crossFade = CATransition()
        crossFade.duration = 0.2
        panel.contentView?.layer?.add(crossFade, forKey: nil)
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

    /// What the donut is made of while no folder is open.
    private struct Plan {
        var arcs: [[String]] = []
        var rings: [[String]] = []
        /// The user's choice. It's for the quarter; the full donut has them all.
        var actions: [QuickAction] = []
        var metrics = Metrics(diagonal: 16)
        var space = CGSize.zero
        var inset = CGSize.zero
        /// How many files fit in each ring, in the order they're filled. The apps run the same way.
        var quarterPlaces: [Int] { arcs.indices.map { DonutLayout.quarterCapacity($0, metrics) } }
        var fullPlaces: [Int] { DonutLayout.fullCapacities(rings, hasActions: true, metrics: metrics) }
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
        plan = Plan(arcs: arcs.map { $0.map(\.id) }, rings: rings.map { $0.map(\.id) }, actions: actions(), metrics: metrics,
                    space: screen.frame.size, inset: CGSize(width: 0, height: menuBar))
        (folder, firstFile, pictured) = (nil, 0, [])
        arrange()

        items = Dictionary((contents.pinned + contents.others + arcs.joined()).map { ($0.id, $0) }) { first, _ in first }
        icons = iconCache.icons(of: items)
        badges.refresh()

        // Room for the donut with or without a folder open, plus the names around its edge.
        let side = max(quarter.reach, full.reach, fullLayout(files: ["file"]).reach) + 90
        screenCorner = corner.point(in: screen.frame)
        panel.setFrame(CGRect(x: corner.isLeft ? screenCorner.x : screenCorner.x - side,
                              y: corner.isBottom ? screenCorner.y : screenCorner.y - side, width: side, height: side), display: false)
    }

    private func quarterLayout(files: [String]) -> DonutLayout {
        // Something has to close the folder, even if the user wants no quick actions here.
        let actions = files.isEmpty || !plan.actions.isEmpty ? plan.actions : [.downloads]
        return .quarter(files.isEmpty ? plan.arcs : DonutLayout.fill(plan.quarterPlaces, with: files), actions: actions, corner: corner, metrics: plan.metrics)
    }

    private func fullLayout(files: [String]) -> DonutLayout {
        .full(plan.rings, files: files, actions: QuickAction.allCases, corner: corner, metrics: plan.metrics, space: plan.space, inset: plan.inset)
    }

    /// Puts everything in its place.
    private func arrange() {
        func files(_ places: [Int]) -> [String] { folder?.shown(from: firstFile, places: places.reduce(0, +)).map(\.id) ?? [] }
        quarter = quarterLayout(files: files(plan.quarterPlaces))
        full = fullLayout(files: files(plan.fullPlaces))
    }

    // MARK: Folders

    /// Shows what's in a folder in place of the apps.
    private func open(_ item: DockItem) {
        stopReading()
        // macOS may ask the user whether DonutDock may look inside, and the donut shouldn't be in the way of that.
        panel.level = .floating
        let start = ContinuousClock.now
        reading = Task { [weak self, read] in
            let folder = try? await read(item)
            // The answer was a click outside the donut, so that has closed it. It would close again as soon as the app that was in
            // use is back in front.
            let hasAnswered = self?.isOpen == false && start.duration(to: .now) > .seconds(1)
            if hasAnswered { try? await Task.sleep(for: .milliseconds(400)) }
            guard !Task.isCancelled, let self, isOpen || hasAnswered else { return }
            stopReading()
            if let folder {
                if hasAnswered { reopen() }
                show(folder)
            } else {  // the Finder may look inside
                launch(item)
                picked = .item(item.id)
                close()
            }
        }
    }

    /// As it was, but without the pointer, which is elsewhere. It stays until that has been here.
    private func reopen() {
        guard let screen else { return }
        let wasFull = isFull
        open(in: corner, of: screen, keyboard: panel.takesKeyboard)
        if wasFull { toggleFull() }
        pointerHasArrived = false
        cornerReturn = CornerReturn()
        if !panel.takesKeyboard { select(nil) }
    }

    private func stopReading() {
        reading?.cancel()
        reading = nil
        panel.level = .popUpMenu
    }

    private func show(_ folder: Folder?) {
        if let folder {
            for item in [folder.finder] + folder.files { items[item.id] = item }
            icons[folder.finder.id] = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder").map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
        if !isAnimated { crossFade() }
        firstFile = 0
        withAnimation(isAnimated ? .roll : nil) {
            self.folder = folder
            addIcons()
            arrange()
        }
        if panel.takesKeyboard {
            if let folder {
                select(.item(folder.shown(from: 0, places: 2)[0].id))
            } else if selection.flatMap(layout.position(of:)) == nil {  // it went along with the files
                select(layout.slots.first.map { .item($0.id) })
            }
        } else if pointerHasArrived {
            pointerMoved(to: pointer)  // there's something else under it now
        }
        drawThumbnails()
    }

    /// Goes to the files further on, or back if it's negative.
    func scroll(by files: Int) {
        guard isOpen, let folder, !isShowingMenu else { return }
        let first = min(max(firstFile + files, 0), folder.furthest(places: (isFull ? plan.fullPlaces : plan.quarterPlaces).reduce(0, +)))
        guard first != firstFile else { return }
        firstFile = first
        withAnimation(isAnimated ? .spring(duration: 0.25, bounce: 0) : nil) {
            addIcons()
            arrange()
        }
        if pointerHasArrived { pointerMoved(to: pointer) }  // there's another file under it now
        drawThumbnails()
    }

    private var shownFiles: [DockItem] {
        folder?.shown(from: firstFile, places: max(plan.quarterPlaces.reduce(0, +), plan.fullPlaces.reduce(0, +))).dropLast() ?? []
    }

    private func addIcons() {
        for file in shownFiles where icons[file.id] == nil { icons[file.id] = file.icon }
    }

    /// The icons are there from the start, and these take their place as soon as they're ready.
    private func drawThumbnails() {
        let size = plan.metrics.icon * (1 + DonutView.magnification), scale = panel.backingScaleFactor
        for file in shownFiles where pictured.insert(file.id).inserted {
            Task { [weak self] in
                guard let thumbnail = await file.thumbnail(size: size, scale: scale), let self, items[file.id] == file else { return }
                icons[file.id] = thumbnail
            }
        }
    }

    /// If it's one from the open folder. Those can be dragged out.
    var selectedFile: (url: URL, image: NSImage?)? {
        guard isOpen, case .item(let id) = selection, let folder, id != folder.finder.id, let file = folder.files.first(where: { $0.id == id }) else { return nil }
        return (file.url, icons[id])
    }

    // MARK: Pointer and keyboard

    func pointerMoved(to location: CGPoint) {
        pointer = location
        guard isOpen, !isShowingMenu else { return }
        let point = CGPoint(x: location.x - screenCorner.x, y: location.y - screenCorner.y)
        let target = layout.target(at: point)
        if !isFull { cornerReturn.pointerMoved(to: hypot(point.x, point.y), circle: quarter.hub) }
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
            guard let item = items[id] else { return }
            switch item.kind {
            case .folder: return open(item)
            case .donutDock: showSettings()
            case .app, .file, .trash: launch(item)
            }
            picked = target
            close()
        case .action(wayBack): show(nil)
        case .action(.downloads):
            // The same as in the Dock, if it's there, so it's sorted the same.
            open(items.values.first { $0.url.standardizedFileURL == downloads.url.standardizedFileURL } ?? downloads)
        case .action(let action):
            picked = target
            close()
            if action.needsPermission { guideToPermission() } else { run(action) }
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
        }

        let size = layout.size(of: selection) * (1 + DonutView.magnification)
        let icon = CGRect(x: screenCorner.x + middle.x - size / 2, y: screenCorner.y + middle.y - size / 2, width: size, height: size)
        let place = corner.place(menu: menu.sizeWhenOpen, from: icon, in: screen.visibleFrame)
        // AppKit wants to know where the first item goes, which is below the menu's margin. An empty menu is nothing but margins.
        // In languages that start on the right, it goes by the right side.
        let start = CGPoint(x: menu.userInterfaceLayoutDirection == .rightToLeft ? place.maxX : place.minX, y: place.maxY - NSMenu().size.height / 2)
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

/// A file on its way out of the donut. This outlives the donut's own views, which are gone soon after it starts.
private final class FileDrag: NSObject, NSDraggingSource {
    static var current: FileDrag?

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        [.copy, .move, .link, .generic]
    }

    func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { Self.current = nil }
}

private final class DonutHostingView: NSHostingView<DonutView> {
    private var donut: Donut { rootView.donut }
    /// What a drag would take along, and the click it starts with.
    private var draggable: (file: URL, image: NSImage?, start: NSEvent)?
    private var scrolled: CGFloat = 0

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
    override func mouseUp(with event: NSEvent) {
        draggable = nil
        donut.pointerReleased()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let (file, image, start) = draggable else { return donut.pointerMoved(to: event.screenLocation) }
        guard hypot(event.locationInWindow.x - start.locationInWindow.x, event.locationInWindow.y - start.locationInWindow.y) > 4 else { return }
        draggable = nil
        let item = NSDraggingItem(pasteboardWriter: file as NSURL)
        let point = convert(start.locationInWindow, from: nil), size = donut.layout.metrics.icon
        item.setDraggingFrame(CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size), contents: image)
        FileDrag.current = FileDrag()
        beginDraggingSession(with: [item], event: start, source: FileDrag.current!)
        donut.close()  // it would be in the way
    }

    override func mouseDown(with event: NSEvent) {
        donut.pointerMoved(to: event.screenLocation)
        if event.modifierFlags.contains(.control) {
            donut.showMenu(in: self)
        } else if event.clickCount == 1 {  // the first click may have put something else here
            draggable = donut.selectedFile.map { ($0.url, $0.image, event) }
            donut.pointerPressed()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if event.phase == .began { scrolled = 0 }
        // Either way will do on a ring. A notch of a wheel is a file, and so is a bit of a swipe.
        let delta = abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        scrolled -= event.hasPreciseScrollingDeltas ? delta / 24 : delta.sign == .minus ? -1 : delta == 0 ? 0 : 1
        let files = Int(scrolled)
        scrolled -= CGFloat(files)
        if files != 0 { donut.scroll(by: files) }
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
