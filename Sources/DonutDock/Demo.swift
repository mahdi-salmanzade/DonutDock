#if DEBUG
import AppKit
import SwiftUI

/// Takes pictures of the donut, for the README and for checking the design. It shows stock apps over a backdrop of its own,
/// so nothing personal ends up in them. Only in debug builds:
///
///     swift run DonutDock --demo <folder> [looks…] [corner]
///     swift run DonutDock --demo <folder> film [calm]
final class Demo {
    private let folder: URL
    private let options: Set<String>
    private let corner: Corner
    private let screen = NSScreen.main!
    private let area: CGRect
    private let backdrop = Demo.panel(above: -1)
    private let pointer = Demo.panel(above: 1)
    private lazy var donut = makeDonut()

    static func startIfAsked() -> Bool {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--demo"), index + 1 < arguments.count else { return false }
        let demo = Demo(folder: URL(filePath: arguments[index + 1]), options: Set(arguments.dropFirst(index + 2)))
        Task {
            if demo.options.contains("film") { await demo.film() } else { await demo.takePictures() }
            exit(0)
        }
        return true
    }

    private init(folder: URL, options: Set<String>) {
        self.folder = folder
        self.options = options
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        corner = options.compactMap(Corner.init).first ?? .bottomLeft
        let size = CGSize(width: 760, height: 640)
        area = CGRect(x: corner.isLeft ? screen.frame.minX : screen.frame.maxX - size.width,
                      y: corner.isBottom ? screen.frame.minY : screen.frame.maxY - size.height, width: size.width, height: size.height)
    }

    private static func panel(above offset: Int) -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = NSWindow.Level(NSWindow.Level.popUpMenu.rawValue + offset)
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = offset > 0
        return panel
    }

    private static let dock: [String?] = [
        "Safari", "Mail", "Messages", nil, "Photos", "Music", "Podcasts", "TV", nil, "Notes", "Reminders", "Calendar", "Freeform", nil,
        "Maps", "Weather", "Books", "Stocks", "App Store", "System Settings",
    ]
    private static let running = ["Safari", "Mail", "Messages", "Music", "Notes", "Calendar", "Preview", "Terminal"]

    private static func item(_ name: String) -> DockItem? {
        ["/System/Applications", "/System/Applications/Utilities", "/Applications", "/System/Cryptexes/App/System/Applications"].lazy
            .map { URL(filePath: "\($0)/\(name).app") }.first { FileManager.default.fileExists(atPath: $0.path) }
            .flatMap(DockItem.init(app:))
    }

    private static func contents() -> DockContents {
        let tiles: [[String: Any]] = dock.map { name in
            guard let name, let item = item(name) else { return ["tile-type": "spacer-tile"] }
            return ["tile-type": "file-tile", "tile-data": ["file-data": ["_CFURLString": item.url.absoluteString]]]
        }
        let downloads: [String: Any] = ["tile-type": "directory-tile", "tile-data": ["file-data": ["_CFURLString": URL.downloadsDirectory.absoluteString]]]
        return DockContents(apps: tiles, others: [downloads], recent: nil, running: running.compactMap(item))
    }

    private func makeDonut() -> Donut {
        let defaults = UserDefaults(suiteName: "donutdock-demo")!
        defaults.removePersistentDomain(forName: "donutdock-demo")
        let usage = Usage(defaults: defaults)
        for (index, name) in ["Safari", "Messages", "Mail", "Music", "Notes", "Photos", "Calendar", "Maps", "Preview", "Terminal", "Freeform"].enumerated() {
            for _ in 0..<(20 - index) { if let item = Self.item(name) { usage.record(item.id) } }
        }
        let isCalm = options.contains("calm")
        let badges = Badges(defaults: defaults) { ["com.apple.mail": "3", "com.apple.MobileSMS": "12"] }
        return Donut(usage: usage, badges: badges, contents: Self.contents, animates: { !isCalm }, launch: { _ in })
    }

    private func show(_ look: Backdrop.Look) {
        backdrop.appearance = NSAppearance(named: [.paper, .wallpaperLight].contains(look) ? .aqua : .darkAqua)
        NSApp.appearance = backdrop.appearance
        backdrop.contentView = NSHostingView(rootView: Backdrop(look: look))
        backdrop.setFrame(area, display: true)
        backdrop.orderFrontRegardless()
    }

    // MARK: Pictures

    private func takePictures() async {
        let chosen = Backdrop.Look.allCases.filter { options.contains($0.rawValue) }
        for look in chosen.isEmpty ? Backdrop.Look.allCases : chosen {
            show(look)
            donut.open(in: corner, of: screen)
            await pause(1)
            await capture("\(look.rawValue)-quarter")
            hover(2)
            await pause(0.5)
            await capture("\(look.rawValue)-quarter-hover")
            donut.toggleFull()
            await pause(1.1)
            await capture("\(look.rawValue)-full")
            hover(4)
            await pause(0.5)
            await capture("\(look.rawValue)-full-hover")
            hover(16)
            await pause(0.5)
            await capture("\(look.rawValue)-full-hover-inner")
            donut.pointerMoved(to: onScreen(donut.layout.gear))
            await pause(0.5)
            await capture("\(look.rawValue)-full-hover-gear")
            donut.close()
            await pause(0.4)
        }
    }

    private func hover(_ index: Int) {
        // The real pointer may have wandered in and closed it.
        guard donut.layout.slots.indices.contains(index) else { return print("Disturbed; run it again.") }
        donut.pointerMoved(to: onScreen(donut.layout.position(of: donut.layout.slots[index])))
    }

    private func capture(_ name: String) async {
        let process = screencapture(["\(name).png"])
        while process.isRunning { await pause(0.05) }
    }

    private func screencapture(_ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/sbin/screencapture")
        process.currentDirectoryURL = folder
        process.arguments = ["-x", "-R\(Int(area.minX)),\(Int(screen.frame.maxY - area.maxY)),\(Int(area.width)),\(Int(area.height))"] + arguments
        try? process.run()
        return process
    }

    // MARK: Film

    /// Opens the donut, looks around, rolls it out, looks around some more and picks an app. Then opens it again to see it
    /// roll out, roll back and go away.
    private func film() async {
        show(.wallpaper)
        let image = NSImageView(image: NSCursor.arrow.image)
        pointer.contentView = image
        pointer.setContentSize(image.intrinsicContentSize)
        move(to: CGPoint(x: 420, y: 420))
        pointer.orderFrontRegardless()
        let recording = screencapture(["-v", "-V17", "film.mov"])
        await pause(2.5)

        await glide(to: CGPoint(x: 1, y: 1), seconds: 0.45)
        donut.open(in: corner, of: screen)
        await pause(0.8)
        await sweep(ring: 0, from: 1.35, to: 0.25, seconds: 1)
        await sweep(ring: 1, from: 0.2, to: 1.1, seconds: 0.9)
        await glide(to: donut.layout.arrow, seconds: 0.4)
        await click()
        await pause(0.9)
        await sweep(ring: 1, from: 3.3, to: 0.6, seconds: 1.5)
        await sweep(ring: 0, from: 0.6, to: -1.05, seconds: 0.7)
        await pause(0.2)
        await click()
        await pause(0.9)

        await glide(to: CGPoint(x: 1, y: 1), seconds: 0.4)
        donut.open(in: corner, of: screen)
        await pause(0.7)
        await click()
        await pause(0.8)
        await glide(to: donut.layout.arrow, seconds: 0.4)
        await click()
        await pause(0.8)
        await glide(to: CGPoint(x: 200, y: 200), seconds: 0.2)
        await glide(to: CGPoint(x: 420, y: 420), seconds: 0.3)
        while recording.isRunning { await pause(0.1) }
    }

    private var pointerPosition = CGPoint.zero

    /// Points are measured from the corner, like the layout's.
    private func move(to point: CGPoint) {
        pointerPosition = point
        let place = onScreen(point), hotSpot = NSCursor.arrow.hotSpot
        pointer.setFrameTopLeftPoint(CGPoint(x: place.x - hotSpot.x, y: place.y + hotSpot.y))
        donut.pointerMoved(to: place)
    }

    private func onScreen(_ point: CGPoint) -> CGPoint {
        let origin = corner.point(in: screen.frame)
        return CGPoint(x: origin.x + point.x, y: origin.y + point.y)
    }

    private func glide(to end: CGPoint, seconds: Double) async {
        let start = pointerPosition
        await animate(seconds) { part in
            self.move(to: CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
        }
    }

    private func sweep(ring: Int, from start: Double, to end: Double, seconds: Double) async {
        let layout = donut.layout
        guard ring < layout.radii.count else { return print("Disturbed; run it again.") }
        func point(_ angle: Double) -> CGPoint {
            CGPoint(x: layout.center.x + layout.radii[ring] * cos(angle), y: layout.center.y + layout.radii[ring] * sin(angle))
        }
        await glide(to: point(start), seconds: 0.35)
        await animate(seconds) { part in self.move(to: point(start + (end - start) * part)) }
    }

    private func click() async {
        donut.pointerPressed()
        await pause(0.12)
        donut.pointerReleased()
    }

    private func animate(_ seconds: Double, step: (Double) -> Void) async {
        let start = ContinuousClock.now
        while true {
            let part = min((ContinuousClock.now - start) / .seconds(seconds), 1)
            step(part * part * (3 - 2 * part))
            if part == 1 { return }
            await pause(1.0 / 120)
        }
    }

    private func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
}

private struct Backdrop: View {
    enum Look: String, CaseIterable { case wallpaper, wallpaperLight, paper, paperDark, code }
    let look: Look

    var body: some View {
        switch look {
        case .wallpaper, .wallpaperLight:
            MeshGradient(width: 3, height: 3,
                         points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.6, 0.4], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                         colors: [.indigo, .blue, .cyan, .purple, .pink, .orange, .blue, .indigo, .purple])
        case .paper, .paperDark:
            Text(String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 60))
                .font(.system(size: 16)).lineSpacing(5).foregroundStyle(.black).padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(.white)
        case .code:
            Text((0..<40).map { "\($0)  let ring\($0) = Ring(center: center, radius: \($0 * 12), band: 78) // glass" }.joined(separator: "\n"))
                .font(.system(size: 13, design: .monospaced)).foregroundStyle(.green.mix(with: .white, by: 0.4)).padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).background(Color(white: 0.09))
        }
    }
}
#endif
