import AppKit
import SwiftUI

/// Helps the user allow DonutDock in System Settings. It opens the right page, and a panel that stays next to that window says
/// what to do there.
@Observable
final class PermissionGuide {
    let windows: WindowFitter
    private(set) var isOpen = false
    private(set) var isAnimated = true
    /// Which side of System Settings the panel is on.
    private(set) var side = HorizontalEdge.trailing
    /// Whether that's asking for a file. From macOS 27.3 on, that window is the only place there that takes a dropped app.
    private(set) var isChoosingFile = false
    /// Whether DonutDock's icon is on its way over there.
    var isDragging = false

    @ObservationIgnored private let animates: () -> Bool
    @ObservationIgnored private var panel: GlassPanel?
    /// Where that is, or is gliding to.
    @ObservationIgnored private var origin = CGPoint.zero
    @ObservationIgnored private var guiding: Task<Void, Never>?

    init(windows: WindowFitter, animates: @escaping () -> Bool) {
        self.windows = windows
        self.animates = animates
    }

    func start() {
        stop()
        (isAnimated, isDragging, isChoosingFile) = (animates(), false, false)
        guiding = Task { [weak self] in
            await self?.guide()
            if !Task.isCancelled { self?.stop() }
        }
    }

    func stop() {
        guiding?.cancel()
        hide()
        panel = nil
    }

    /// Stays until DonutDock is allowed, System Settings is closed, or the user has been elsewhere for two minutes.
    private func guide() async {
        var asked = ask()
        try? await Task.sleep(for: .milliseconds(200))  // so the page knows about it when it opens
        guard !Task.isCancelled else { return }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)

        var lastSeen = Date.now, wasRunning = false
        while windows.access == .none {
            let settings = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.systempreferences").first
            if settings == nil, wasRunning { return }
            wasRunning = settings != nil
            // Something like a password prompt may be in front, but if it's another app, the user is busy there.
            let front = NSWorkspace.shared.frontmostApplication
            if let settings, front == settings || front?.activationPolicy != .regular || isDragging, let window = Self.window(of: settings) {
                show(beside: window.frame)
                if isChoosingFile != window.isChoosingFile { isChoosingFile = window.isChoosingFile }
                lastSeen = .now
            } else {
                hide()
            }
            if lastSeen.timeIntervalSinceNow < -120 { return }
            if asked.timeIntervalSinceNow < -180 { asked = ask() }

            // Keep up with the window while the user may be moving it.
            let isStill = NSEvent.pressedMouseButtons == 0
            if isStill { windows.checkPermission() }
            try? await Task.sleep(for: .milliseconds(isStill ? 200 : 10))
            guard !Task.isCancelled else { return }
        }
        try? await Task.sleep(for: .seconds(4))  // to read that it worked
    }

    /// From macOS 27.3 on, this puts DonutDock under Recently Requested, but only for eight minutes. Before that, macOS would show
    /// a dialog of its own, with a button that opens the page we're about to open.
    private func ask() -> Date {
        if #available(macOS 27.3, *) { windows.askForPermission() }
        return .now
    }

    // MARK: The panel

    private func show(beside window: CGRect) {
        func overlap(_ screen: NSScreen) -> CGFloat {
            let shared = screen.frame.intersection(window)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        guard let screen = NSScreen.screens.max(by: { overlap($0) < overlap($1) }) else { return }
        let panel = panel ?? makePanel()
        self.panel = panel
        let margin = GuideView.margin
        let place = Self.place(for: panel.frame.insetBy(dx: margin, dy: margin).size, beside: window, on: screen.visibleFrame)
        let target = CGRect(origin: CGPoint(x: place.origin.x - margin, y: place.origin.y - margin), size: panel.frame.size)
        // It makes way for a file window at its leisure, but sticks to a window the user is moving.
        let glides = isAnimated && side == place.side && NSEvent.pressedMouseButtons == 0
        if side != place.side { side = place.side }
        if isOpen, origin != target.origin {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = glides ? 0.25 : 0
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(target, display: false)
            }
        }
        origin = target.origin

        guard !isOpen else { return }
        panel.setFrame(target, display: false)
        panel.orderFrontRegardless()
        panel.contentView?.layoutSubtreeIfNeeded()  // tucked behind the window, to slide out from there
        isOpen = true
        panel.fade(to: 1, duration: 0.15)
    }

    private func hide() {
        guard isOpen, let panel else { return }
        isOpen = false
        panel.fade(to: 0, duration: 0.15) { [weak self] in
            if self?.panel !== panel || self?.isOpen == false { panel.orderOut(nil) }
        }
    }

    private func makePanel() -> GlassPanel {
        let panel = GlassPanel(level: .floating)  // over System Settings, but never over its file window and the button there
        let view = GuideHostingView(rootView: GuideView(guide: self))
        let size = view.fittingSize
        view.sizingOptions = []  // once DonutDock is allowed the text gets shorter, but the panel needn't
        panel.contentView = view
        panel.setContentSize(size)
        panel.alphaValue = 0
        return panel
    }

    /// Right beside the window, preferably after it. macOS shows its dialogs in the middle of that, and some are taller than it.
    nonisolated static func place(for size: CGSize, beside window: CGRect, on screen: CGRect) -> (side: HorizontalEdge, origin: CGPoint) {
        let gap: CGFloat = 12
        let before = window.minX - screen.minX, after = screen.maxX - window.maxX
        let side: HorizontalEdge = after >= size.width + gap || after >= before ? .trailing : .leading
        let x = side == .trailing ? window.maxX + gap : window.minX - gap - size.width
        let y = window.midY - size.height / 2
        return (side, CGPoint(x: min(max(x, screen.minX), screen.maxX - size.width), y: min(max(y, screen.minY), screen.maxY - size.height)))
    }

    /// Where the app's main window is, with y pointing up. Its dialogs are narrower, but the window for choosing a file is wider, so if
    /// that's open this reaches as far.
    private static func window(of app: NSRunningApplication) -> (frame: CGRect, isChoosingFile: Bool)? {
        let windows = WindowOnScreen.all
        let main = windows.filter { $0.level == .normal && $0.app == app.processIdentifier }.map(\.frame).max { $0.width < $1.width }
        guard let main, let top = NSScreen.screens.first?.frame.maxY else { return nil }
        // It comes from the process that draws the page. So would an error message, but that's a lot narrower.
        let file = windows.first {
            $0.level == .modalPanel && $0.frame.width > 500 && NSRunningApplication(processIdentifier: $0.app)?.bundleIdentifier?.hasPrefix("com.apple.settings.") == true
        }
        let all = file.map { main.union($0.frame) } ?? main
        return (CGRect(x: all.minX, y: top - main.maxY, width: all.width, height: main.height), file != nil)
    }
}

private final class GuideHostingView: NSHostingView<GuideView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }  // every click is one, as the panel is never active
}

// MARK: What it says

private struct GuideView: View {
    let guide: PermissionGuide
    @Environment(\.layoutDirection) private var textDirection

    /// Room around the glass for its shadow.
    static let margin: CGFloat = 32
    /// macOS's own secondary color is hard to read on glass with a white page behind it.
    private let quiet = Color.primary.opacity(0.8)

    var body: some View {
        let isTrailing = guide.side == .trailing
        VStack(alignment: .leading, spacing: 14) {
            if guide.windows.access == .none { steps } else { done }
        }
        .environment(\.layoutDirection, textDirection)
        .font(.system(size: 13))
        .fixedSize(horizontal: false, vertical: true)
        .padding(18)
        .frame(width: 292)
        .glass(in: .rect(cornerRadius: 24))
        .animation(guide.isAnimated ? .roll : nil, value: guide.windows.access)
        .animation(guide.isAnimated ? .roll : nil, value: guide.isChoosingFile)
        .offset(x: guide.isOpen || !guide.isAnimated ? 0 : isTrailing ? -Self.margin : Self.margin)
        .animation(guide.isAnimated ? (guide.isOpen ? .grow : .shrink) : nil, value: guide.isOpen)
        .padding(Self.margin)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isTrailing ? .leading : .trailing)
        .environment(\.layoutDirection, .leftToRight)  // so it's still next to the window in languages that start on the right
    }

    @ViewBuilder private var steps: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Allow DonutDock").font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("Close", systemImage: "xmark.circle.fill") { guide.stop() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).font(.system(size: 16)).foregroundStyle(.secondary)
            }
            Text("under \(WindowAccess.page)").foregroundStyle(quiet)
        }
        if #available(macOS 27.3, *) {
            // The list doesn't take dropped apps anymore, so there's nothing to drag until there's a place for it.
            if guide.isChoosingFile {
                Text("Select **DonutDock** in the window or drag the icon below into it.")
                AppTile(guide: guide)
                Text("Then click **Add**.")
            } else {
                step(1, "Click \(Text(Image(systemName: "plus")).bold()) at the bottom of the list.", "You may need to scroll down.")
                step(2, "Choose **DonutDock** from the menu.", "If it’s missing, click **Choose App…**")
                step(3, "For all apps, click **Override System Protections**.", "For specific apps, click **Choose Apps** and set each one to **Always**.")
                step(4, "Click **OK** on each row, then click **Allow System & App Protection Override**.")
            }
        } else {
            step(1, "Drag DonutDock into the list.")
            AppTile(guide: guide)
            step(2, "Turn on the switch next to DonutDock if it’s off.")
        }
        Text("DonutDock uses this access to list and resize windows, show recent files, and open Spotlight and the Trash.").foregroundStyle(quiet)
    }

    private func step(_ number: Int, _ text: LocalizedStringKey, _ detail: LocalizedStringKey? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "\(number).circle.fill").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                if let detail { Text(detail).foregroundStyle(quiet) }
            }
        }
    }

    private var done: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 28)).foregroundStyle(.green)
            VStack(alignment: .leading, spacing: 2) {
                Text("DonutDock has access").font(.system(size: 15, weight: .semibold))
                Text("Right-click an app in the donut to see its windows.").foregroundStyle(quiet)
            }
        }
    }
}

/// DonutDock itself, to drag into System Settings, or from macOS 27.3 on into its window for choosing a file.
private struct AppTile: View {
    let guide: PermissionGuide
    @State private var isHovered = false

    var body: some View {
        let isTrailing = guide.side == .trailing
        HStack(spacing: 10) {
            if isTrailing { arrow }
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 40, height: 40)
                .scaleEffect(isHovered && guide.isAnimated ? 1.12 : 1)
                .opacity(guide.isDragging ? 0.3 : 1)
            Text("DonutDock").fontWeight(.medium)
            Spacer(minLength: 0)
            if !isTrailing { arrow }
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(.primary.opacity(isHovered ? 0.22 : 0.14), in: .rect(cornerRadius: 14))
        .animation(guide.isAnimated ? .pop : .easeOut(duration: 0.12), value: isHovered)
        .animation(.easeOut(duration: 0.15), value: guide.isDragging)
        .overlay { DragSource(isHovered: $isHovered, isDragging: Bindable(guide).isDragging) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Drag DonutDock into System Settings")
    }

    /// On the side that System Settings is on.
    private var arrow: some View {
        Image(systemName: "arrow.left")
            .fontWeight(.semibold)
            .foregroundStyle(.secondary)
            .offset(x: isHovered && guide.isAnimated ? -4 : 0)
            .rotationEffect(.degrees(guide.side == .trailing ? 0 : 180))
    }
}

/// Lets the user drag the app itself, like from the Finder. SwiftUI's own dragging doesn't say when it's over, and could move the app.
private struct DragSource: NSViewRepresentable {
    @Binding var isHovered: Bool
    @Binding var isDragging: Bool

    func makeNSView(context: Context) -> Source { Source() }

    func updateNSView(_ view: Source, context: Context) {
        view.hovered = { isHovered = $0 }
        view.dragged = { isDragging = $0 }
    }

    final class Source: NSView, NSDraggingSource {
        var hovered: (Bool) -> Void = { _ in }
        var dragged: (Bool) -> Void = { _ in }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseEntered(with event: NSEvent) { hovered(true) }
        override func mouseExited(with event: NSEvent) { hovered(false) }
        override func mouseDown(with event: NSEvent) {}  // or the drag would go to the panel

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseDragged(with event: NSEvent) {
            let point = convert(event.locationInWindow, from: nil)
            let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
            item.setDraggingFrame(CGRect(x: point.x - 32, y: point.y - 32, width: 64, height: 64), contents: NSApp.applicationIconImage)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { [.copy, .generic] }
        func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

        func draggingSession(_ session: NSDraggingSession, willBeginAt point: NSPoint) {
            dragged(true)
            hovered(false)  // the pointer won't tell during a drag
        }

        func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) { dragged(false) }
    }
}
