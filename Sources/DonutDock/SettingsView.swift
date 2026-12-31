import ServiceManagement
import SwiftUI

/// The app's only window. macOS may not let an app that isn't in the Dock become the active one, and in a window without focus all
/// switches are gray. So this is a panel, which can have the focus all the same.
final class SettingsWindow: NSPanel {
    init(_ content: SettingsView) {
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        contentViewController = NSHostingController(rootView: content)
        title = "DonutDock"
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // ⌘W, as there's no menu with a Close command in it.
        standardWindowButton(.closeButton)?.keyEquivalent = "w"
        standardWindowButton(.closeButton)?.keyEquivalentModifierMask = .command
    }

    func show() {
        // Where the user has clicked the menu bar icon. If it's open already, it stays where it is.
        if !isVisible, let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? .main { center(in: screen.visibleFrame) }
        makeKeyAndOrderFront(nil)
        orderFrontRegardless()  // we're hardly ever the active app
    }

    /// It only gets its size once its contents are laid out, and that would otherwise be when it's shown.
    func center(in area: CGRect) {
        if let view = contentViewController?.view { setContentSize(view.fittingSize) }
        setFrameOrigin(CGPoint(x: (area.midX - frame.width / 2).rounded(), y: (area.midY - frame.height / 2).rounded()))
    }

    override var canBecomeKey: Bool { !DonutPanel.isReturningKeyboard }

    /// While another app is active, a click only gives a panel the focus and leaves it behind that app's windows.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { orderFrontRegardless() }
        super.sendEvent(event)
    }
}

/// The first time, it explains what's about to happen and asks. After that it holds the settings.
struct SettingsView: View {
    @Bindable var preferences: Preferences
    let updater: Updater
    let dock: DockSettings
    let windows: WindowFitter
    let guide: PermissionGuide
    @State var downloadsAccess = FolderAccess.toDownloads
    /// How tall it may be. Without one, that's what the smallest screen has room for.
    var tallest: CGFloat?
    @State private var opensAtLogin = LoginItem.isOn
    @State private var loginProblem: String?
    /// What's picked the first time. Without it, the Dock would be back after every restart.
    @State private var shouldOpenAtLogin = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // It only scrolls if it has to, which may be the case on a 13-inch Mac.
        UpTo(height: tallest ?? Self.room) {
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard notification.object is SettingsWindow else { return }
            // The user may be coming back from System Settings.
            opensAtLogin = LoginItem.isOn
            downloadsAccess = .toDownloads
            windows.checkPermission()
        }
    }

    /// Between the menu bar and the bottom of the screen, less the title bar. The Dock may still be there, but not for long.
    private static var room: CGFloat { (NSScreen.screens.map { $0.visibleFrame.maxY - $0.frame.minY }.min() ?? 800) - 32 }

    private var content: some View {
        VStack(spacing: 20) {
            CornerPicker(corner: $preferences.corner, animates: preferences.wantsAnimations && !reduceMotion)
            if preferences.isSetUp { settings } else { welcome }
        }
        .padding([.horizontal, .bottom], 24)
        .padding(.top, 4)  // there's a title bar above it, even if you can't see it
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: The first time

    private var welcome: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Text("Swap the Dock for a donut").font(.title2.weight(.semibold))
                Text("Move the pointer to the \(preferences.corner.name) corner of the screen to see your apps. Click the arrow to see the whole Dock.")
                if let action = dock.systemAction(in: preferences.corner) {
                    Text("Your Mac uses this corner to \(action). DonutDock will pause that action unless you choose another corner.")
                }
                if !dock.hidesItself {
                    Text("With your permission in System Settings, windows can fill the space left by the Dock.")
                }
                Text("Quitting DonutDock restores your Dock.").foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)

            Toggle("Open DonutDock when you log in", isOn: $shouldOpenAtLogin).toggleStyle(.checkbox)

            HStack {
                Button("Keep the Dock") { finish(hidingDock: false) }
                Button("Hide the Dock") { finish(hidingDock: true) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
    }

    private func finish(hidingDock: Bool) {
        preferences.hidesDock = hidingDock
        preferences.isSetUp = true
        if shouldOpenAtLogin != LoginItem.isOn { setOpensAtLogin(shouldOpenAtLogin) }
    }

    // MARK: After that

    private var settings: some View {
        VStack(alignment: .leading, spacing: 14) {
            updateNotice
            VStack(spacing: 4) {
                Text("Move the pointer to the \(preferences.corner.name) corner to open the donut.")
                if let action = dock.systemAction(in: preferences.corner) {
                    Text("Until you quit DonutDock, this corner won’t \(action).").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)

            Divider()
            row("Return to the corner for the whole Dock", detail: "Move the pointer out of the arrow’s circle, then back to the corner.") {
                Toggle("Return to the corner for the whole Dock", isOn: $preferences.rollsOutFromCorner)
            }
            row("Keyboard shortcut", detail: "Opens the donut. Use the arrow keys to select an item, Return to open it, and Tab to show the whole Dock.") {
                ShortcutRecorder(shortcut: $preferences.shortcut)
            }
            QuickActionPicker(preferences: preferences)
            downloads
            row("Hide the Dock", detail: "The Dock returns when you quit DonutDock.") {
                Toggle("Hide the Dock", isOn: $preferences.hidesDock)
            }
            row("Extend windows to the screen edge", detail: windows.access == .someApps ? "In apps you allow, windows that reach the Dock expand to fill its space." : "Windows that reach the Dock expand to fill its space.") {
                Toggle("Extend windows to the screen edge", isOn: $preferences.fillsScreen).disabled(!preferences.hidesDock)
            }
            if windows.needsPermission { permissionNotice }
            row("Animations", detail: reduceMotion ? "Animations are off because Reduce Motion is on in System Settings." : nil) {
                Toggle("Animations", isOn: reduceMotion ? .constant(false) : $preferences.wantsAnimations).disabled(reduceMotion)
            }
            row("Open at login", detail: loginDetail) {
                Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin))
            }
            Divider()
            footer
        }
        .toggleStyle(.switch)
    }

    private var loginDetail: LocalizedStringKey? {
        if let loginProblem { return "\(loginProblem)" }
        return opensAtLogin || !preferences.hidesDock ? nil : "The Dock returns after a restart unless DonutDock opens at login."
    }

    /// Allowing it here saves the user the question in the middle of using the donut.
    private var downloads: some View {
        let detail: LocalizedStringKey = switch downloadsAccess {
        case .allowed: "The donut can show your latest downloads."
        case .notAsked: "Allow access to show your latest downloads in the donut."
        case .refused: "Without access, DonutDock opens Downloads in Finder."
        }
        return row("Downloads folder", detail: detail) {
            switch downloadsAccess {
            case .allowed:
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Allowed").foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            case .notAsked:
                Button("Allow…") {
                    Task {
                        _ = try? await Folder.read(.downloads)  // macOS asks, and this waits for the answer
                        downloadsAccess = .toDownloads
                    }
                }
            case .refused:
                Button("Open System Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                }
            }
        }
    }

    private var permissionNotice: some View {
        notice("DonutDock needs permission to resize windows and open Spotlight. This also lets you right-click an app to see its windows and recent files.",
               button: "Allow in System Settings…", color: .yellow) { guide.start() }
    }

    private func row(_ title: LocalizedStringKey, detail: LocalizedStringKey?, @ViewBuilder control: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control().labelsHidden().fixedSize()  // the text beside it can wrap, a button would be cut off
        }
    }

    private func setOpensAtLogin(_ isOn: Bool) {
        do {
            try LoginItem.set(isOn)
            loginProblem = nil
        } catch {
            loginProblem = String(localized: "macOS couldn’t change this setting. \(error.localizedDescription)")
        }
        opensAtLogin = LoginItem.isOn
        if isOn, LoginItem.needsApproval {
            loginProblem = String(localized: "Allow DonutDock under Login Items in System Settings.")
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    // MARK: Updates

    @ViewBuilder private var updateNotice: some View {
        switch updater.state {
        case .available(let release):
            notice("DonutDock \(release.version) is available. [What’s new](\(release.htmlUrl.absoluteString))", button: "Update and Relaunch", color: .accentColor) {
                Task { await updater.install(release) }
            }
        case .failed(let message):
            notice("\(message)", button: "Open Download Page", color: .yellow) { NSWorkspace.shared.open(Updater.downloadPage) }
        case .idle, .checking, .upToDate, .installing:
            EmptyView()
        }
    }

    private func notice(_ text: LocalizedStringKey, button: LocalizedStringKey, color: Color, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).fixedSize(horizontal: false, vertical: true)
            Button(button, action: action)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.15), in: .rect(cornerRadius: 10))
    }

    private var footer: some View {
        HStack {
            Text("Version \(Updater.version)")
            Spacer()
            switch updater.state {
            case .checking: Text("Checking…")
            case .installing:
                ProgressView().controlSize(.mini)
                Text("Updating…")
            case .upToDate: Text("You’re up to date")
            case .idle, .available, .failed:
                Button("Check for Updates") { Task { await updater.check() } }.buttonStyle(.link)
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// As tall as what's in it, but no taller than `height`. A frame with a maximum would take all the room there is, so the window
/// wouldn't shrink along with its contents.
private struct UpTo: Layout {
    let height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: size.width, height: min(size.height, height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// All the quick actions there are. Click one to put it in the donut, or to take it out.
private struct QuickActionPicker: View {
    let preferences: Preferences

    var body: some View {
        let chosen = preferences.quickActions, isFull = chosen.count >= QuickAction.most
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Quick actions")
                Text(isFull ? "You’ve reached the limit of \(QuickAction.most) buttons. Click one again to remove it." : "Choose up to \(QuickAction.most) buttons to show around the arrow.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0, alignment: .top), count: 5), spacing: 10) {
                ForEach(QuickAction.allCases) { action in
                    let isChosen = chosen.contains(action)
                    Button { preferences.toggle(action) } label: { label(for: action, isChosen: isChosen) }
                        .buttonStyle(.plain)
                        .disabled(isFull && !isChosen)
                        .accessibilityLabel(action.name)
                        .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
        }
    }

    private func label(for action: QuickAction, isChosen: Bool) -> some View {
        VStack(spacing: 5) {
            Image(systemName: action.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .frame(width: 38, height: 38)
                .background(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .circle)
            Text(action.name)
                .font(.caption2)
                .foregroundStyle(isChosen ? .primary : .secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }
}

/// A little screen with a donut in the chosen corner. Click a corner to move it there.
private struct CornerPicker: View {
    @Binding var corner: Corner
    let animates: Bool
    @State private var hovered: Corner?

    var body: some View {
        ZStack {
            ForEach(Corner.allCases) { option in
                let isChosen = option == corner
                Button { corner = option } label: {
                    QuarterDonut(corner: option)
                        .fill(.white.opacity(isChosen ? 0.95 : hovered == option ? 0.5 : 0.28))
                        .scaleEffect(isChosen ? 1 : 0.75, anchor: UnitPoint(x: option.isLeft ? 0 : 1, y: option.isBottom ? 1 : 0))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .frame(width: 62, height: 62)
                .onHover { hovered = $0 ? option : hovered == option ? nil : hovered }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: option.alignment)
                .accessibilityLabel("Open from the \(option.name) corner")
                .accessibilityAddTraits(isChosen ? .isSelected : [])
                .help("Open from the \(option.name) corner")
            }
        }
        .environment(\.layoutDirection, .leftToRight)  // left is left, also in languages that start on the right
        .animation(animates ? .spring(duration: 0.38, bounce: 0.24) : nil, value: corner)
        .animation(.easeOut(duration: 0.12), value: hovered)
        .frame(width: 224, height: 140)
        .background {
            LinearGradient(colors: [Color(red: 0.98, green: 0.45, blue: 0.55), Color(red: 0.42, green: 0.32, blue: 0.86)],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
        }
        .clipShape(.rect(cornerRadius: 8))
        .padding(5)
        .background(.black, in: .rect(cornerRadius: 13))
        .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.18)) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Corner")
    }
}

private nonisolated struct QuarterDonut: Shape {
    let corner: Corner

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: corner.isLeft ? rect.minX : rect.maxX, y: corner.isBottom ? rect.maxY : rect.minY)
        func disc(_ radius: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        let ring = { (radius: CGFloat) in disc(radius).strokedPath(StrokeStyle(lineWidth: 13)) }
        return ring(50).union(ring(33)).union(disc(16)).intersection(Path(rect))
    }
}

private extension Corner {
    var alignment: Alignment {
        switch self {
        case .bottomLeft: .bottomLeading
        case .bottomRight: .bottomTrailing
        case .topLeft: .topLeading
        case .topRight: .topTrailing
        }
    }
}

/// Click it, then press the keys. Esc leaves things as they were.
private struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    @State private var previous: Shortcut?
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 4) {
            Button(monitor != nil ? String(localized: "Press the keys…") : shortcut?.label ?? String(localized: "Record…")) { monitor == nil ? start() : finish(with: previous) }
                .accessibilityLabel(shortcut.map { String(localized: "Shortcut: \($0.label)") } ?? String(localized: "Record a shortcut"))
            if shortcut != nil {
                Button("Remove the shortcut", systemImage: "xmark.circle.fill") { shortcut = nil }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if monitor != nil { finish(with: previous) }  // the window was closed, or the user went elsewhere
        }
    }

    private func start() {
        // Let go of the current shortcut, or pressing it would open the donut.
        previous = shortcut
        shortcut = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == Shortcut.escape.keyCode {
                finish(with: previous)
            } else if let new = Shortcut(event), HotKey(new, action: {}) != nil {
                finish(with: new)
            } else {
                NSSound.beep()  // it needs ⌃, ⌥ or ⌘, and macOS has to accept it
            }
            return nil
        }
    }

    private func finish(with new: Shortcut?) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        shortcut = new
    }
}

/// Opening DonutDock when the user logs in.
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }
    static var needsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }

    static func set(_ isOn: Bool) throws {
        if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
