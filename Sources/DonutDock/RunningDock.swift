import AppKit

/// Where a hidden Dock waits. Windows still fly there when they're minimized.
nonisolated struct DockPlace: Equatable {
    let edge: DockSpace.Edge
    /// From 0 for the smallest icons to 1 for the largest.
    let size: Float

    /// As near to the corner as the Dock gets. It can't be at the top, is always in the middle of its edge, and has the minimized
    /// windows near its lower end. So with large icons they're close to the bottom, and with small ones as far up as possible.
    init(near corner: Corner) {
        edge = corner.isLeft ? .left : .right
        size = corner.isBottom ? 1 : 0
    }

    /// What the Dock puts in its settings when it moves there.
    var settings: [String: NSObject] {
        Self.settings(for: size).merging(["orientation": edge.rawValue as NSString]) { $1 }
    }

    /// What it puts there for a size.
    static func settings(for size: Float) -> [String: NSObject] { ["tilesize": NSNumber(value: 16 + 112 * size)] }

    /// Icons of two points, which makes the whole Dock a thin line. Anything less than 0 is too small for System Settings, but the
    /// Dock takes it. Nothing at all would be asking for trouble.
    static let tiny: Float = -0.125
}

/// The Dock that's running, as opposed to its settings.
protocol RunningDock {
    /// Changes when it's restarted. Nil if it isn't there yet.
    var process: pid_t? { get }
    /// Whether windows keep clear of it.
    var takesSpace: Bool { get }
    func restart()
    func hide() async
    /// Whether nothing else on screen would have to move.
    func canMove(to place: DockPlace) -> Bool
    /// Stays hidden.
    func move(to place: DockPlace) async
    /// Like the size of a `DockPlace`.
    func size() async -> Float?
    /// Stays hidden, unless it's out already.
    func resize(to size: Float) async
    /// Says when it comes out, and when it's gone again. Call this again if it may have been restarted.
    func watch(_ changed: @escaping (_ isOut: Bool) -> Void)
}

struct SystemDock: RunningDock {
    var process: pid_t? { Self.processes.first }
    var takesSpace: Bool { DockSpace.current != nil }

    /// It only reads its settings when it starts. macOS opens it again by itself.
    func restart() { Self.processes.forEach { kill($0, SIGTERM) } }

    func canMove(to place: DockPlace) -> Bool {
        // Stage Manager's strip of windows goes to the other side if the Dock is on the left.
        if place.edge == .left, UserDefaults.windowManager.bool(forKey: UserDefaults.stageManager) { return false }
        // At the side, the Dock is on the outermost display, and macOS shows the app switcher on the display that has the Dock.
        let screens = NSScreen.screens.map(\.frame)
        return DockSpace(edge: place.edge, size: 0).home(among: screens) == screens.first
    }

    // There's no public way to tell the Dock anything without asking the user for another permission. This is how System Settings
    // does it. It waits for the Dock to answer, so it stays off the main thread.

    @concurrent func hide() async { Self.setHiding?(true) }

    @concurrent func move(to place: DockPlace) async {
        guard let setEdge = Self.setEdge else { return }
        await resize(to: place.size)
        setEdge(place.edge == .left ? 3 : 4, 2)  // 2 is for the middle, the only place on an edge the Dock still knows
        Self.setHiding?(true)
    }

    @concurrent func size() async -> Float? { Self.getSize?() }

    @concurrent func resize(to size: Float) async {
        guard let setHiding = Self.setHiding, let setSize = Self.setSize else { return }
        // It takes this for a slider that's being dragged, so it comes out to show the size until it hears that the dragging is over.
        // And it has to hear that: hiding it doesn't make it forget, so it would come back out when the Mac wakes up, for one.
        // The first call ends a drag that DonutDock 1.3.1 and older left unfinished, and without one it starts a new one itself.
        for isDone in [true, false, true] { setSize(size, isDone) }
        setHiding(true)
    }

    // Window managers use this too. It doesn't need a permission either.

    private static var watched: pid_t?
    private static var changed: (Bool) -> Void = { _ in }

    func watch(_ changed: @escaping (_ isOut: Bool) -> Void) {
        guard let process, process != Self.watched, let (window, isOut) = Self.window(of: process), let connection = Self.connection?(),
              let addListener = Self.addListener, let listenTo = Self.listenTo else { return }
        if Self.watched == nil {
            for event in [Self.appeared, Self.disappeared] {
                _ = addListener(connection, { event, _, _, _, _ in
                    DispatchQueue.main.async { SystemDock.changed(event == SystemDock.appeared) }
                }, event, nil)
            }
        }
        _ = listenTo(connection, [window], 1)
        Self.watched = process
        Self.changed = changed
        changed(isOut)
    }

    /// The Dock has one window for all of itself.
    private static func window(of process: pid_t) -> (id: CGWindowID, isOut: Bool)? {
        let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[CFString: Any]] ?? []
        let window = windows.first {
            $0[kCGWindowOwnerPID] as? pid_t == process && $0[kCGWindowLayer] as? CGWindowLevel == CGWindowLevelForKey(.dockWindow)
        }
        return (window?[kCGWindowNumber] as? CGWindowID).map { ($0, window?[kCGWindowIsOnscreen] as? Bool ?? false) }
    }

    private nonisolated static let appeared: UInt32 = 815, disappeared: UInt32 = 816
    private typealias Listener = @convention(c) (UInt32, UnsafeMutableRawPointer?, Int, UnsafeMutableRawPointer?, Int32) -> Void
    private nonisolated static let connection = function("SLSMainConnectionID", as: (@convention(c) () -> Int32).self)
    private nonisolated static let addListener = function("SLSRegisterConnectionNotifyProc",
                                                          as: (@convention(c) (Int32, Listener, UInt32, UnsafeMutableRawPointer?) -> Int32).self)
    private nonisolated static let listenTo = function("SLSRequestNotificationsForWindows",
                                                       as: (@convention(c) (Int32, UnsafePointer<CGWindowID>, Int32) -> Int32).self)

    private nonisolated static let setHiding = function("CoreDockSetAutoHideEnabled", as: (@convention(c) (Bool) -> Void).self)
    private nonisolated static let setSize = function("CoreDockSetTileSize", as: (@convention(c) (Float, Bool) -> Void).self)
    private nonisolated static let getSize = function("CoreDockGetTileSize", as: (@convention(c) () -> Float).self)
    private nonisolated static let setEdge = function("CoreDockSetOrientationAndPinning", as: (@convention(c) (Int32, Int32) -> Void).self)

    /// Nil if a future macOS takes it away.
    private nonisolated static func function<T>(_ name: String, as type: T.Type) -> T? {
        dlsym(dlopen(nil, RTLD_LAZY), name).map { unsafeBitCast($0, to: type) }
    }

    /// The Dock's process ID, straight from the kernel. `NSRunningApplication` can miss a Dock that has only just started,
    /// and if that one isn't restarted it stays hidden.
    static var processes: [pid_t] {
        let mine = UInt32(PROC_UID_ONLY), size = MemoryLayout<pid_t>.size
        var ids = [pid_t](repeating: 0, count: Int(proc_listpids(mine, getuid(), nil, 0)) / size)
        let count = Int(proc_listpids(mine, getuid(), &ids, Int32(ids.count * size))) / size
        return ids.prefix(count).filter { id in
            var path = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
            let length = Int(proc_pidpath(id, &path, UInt32(path.count)))
            return path.prefix(length).elementsEqual("/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock".utf8)
        }
    }
}

extension UserDefaults {
    static let windowManager = UserDefaults(suiteName: "com.apple.WindowManager")!
    /// Whether Stage Manager is on.
    static let stageManager = "GloballyEnabled"
}
