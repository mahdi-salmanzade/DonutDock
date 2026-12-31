import AppKit

/// Follows the pointer in every app. This needs no permission from the user; only watching the keyboard would.
final class PointerWatcher {
    private var monitors: [Any] = []

    /// `clicked` is for clicks anywhere but on the donut.
    init(moved: @escaping (CGPoint) -> Void, clicked: @escaping () -> Void) {
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: moves) { moved($0.screenLocation) },
            NSEvent.addGlobalMonitorForEvents(matching: clicks) { _ in clicked() },
            // Global monitors only see what goes to other apps. These are for our own windows.
            NSEvent.addLocalMonitorForEvents(matching: moves) { event in
                moved(event.screenLocation)
                return event
            },
            NSEvent.addLocalMonitorForEvents(matching: clicks) { event in
                if !(event.window is DonutPanel) { clicked() }
                return event
            },
        ].compactMap(\.self)
    }

    isolated deinit { monitors.forEach(NSEvent.removeMonitor) }
}

extension NSEvent {
    /// Where on the screen it happened, which may not be where the pointer is by now.
    var screenLocation: CGPoint { window?.convertPoint(toScreen: locationInWindow) ?? locationInWindow }
}

/// Notices when the pointer comes to rest in a corner of a screen. Passing through doesn't count, and nor does dragging:
/// dropping a window in a corner means something in other apps.
final class CornerTrigger {
    var corner: Corner?
    private let isDragging: () -> Bool
    private let triggered: (Corner, NSScreen) -> Void
    /// Set until the pointer leaves the corner, so it only triggers once per visit.
    private var visit: Task<Void, Never>?

    init(isDragging: @escaping () -> Bool = { NSEvent.pressedMouseButtons != 0 }, triggered: @escaping (Corner, NSScreen) -> Void) {
        self.isDragging = isDragging
        self.triggered = triggered
    }

    func pointerMoved(to point: CGPoint) {
        guard let corner, let screen = NSScreen.screens.first(where: { corner.isHit(by: point, in: $0.frame) }) else {
            visit?.cancel()
            visit = nil
            return
        }
        guard visit == nil else { return }
        let counts = !isDragging()  // what's dropped here shouldn't open the donut afterwards either
        visit = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, counts, !Task.isCancelled, !isDragging() else { return }
            triggered(corner, screen)
        }
    }
}

/// Tells going back to the corner from the first visit: in between, the pointer has been out of the circle with the arrow.
nonisolated struct CornerReturn {
    private enum Step { case elsewhere, there, out }
    private var step = Step.elsewhere

    /// `distance` is how far it is from the corner, and `circle` how far the circle reaches.
    mutating func pointerMoved(to distance: CGFloat, circle: CGFloat) {
        if step == .there, distance > circle { step = .out }
    }

    /// Whether the pointer, which is in the corner now, has come back to it.
    mutating func pointerArrived() -> Bool {
        defer { step = .there }
        return step == .out
    }
}

nonisolated extension Corner {
    /// The pointer stops up to a point short of the edge on some sides, so this allows for a little slack.
    func isHit(by pointer: CGPoint, in screen: CGRect) -> Bool {
        let corner = point(in: screen)
        return abs(pointer.x - corner.x) <= 2 && abs(pointer.y - corner.y) <= 2
    }

    var name: String {
        switch self {
        case .bottomLeft: String(localized: "bottom-left")
        case .bottomRight: String(localized: "bottom-right")
        case .topLeft: String(localized: "top-left")
        case .topRight: String(localized: "top-right")
        }
    }
}
