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

    struct Place: Codable, Equatable {
        let topLeft: CGPoint
        /// Whether the user was typing in it, or already somewhere else.
        let hadKeyboard: Bool
    }

    /// Where it is, if it's open.
    var place: Place? { isVisible ? Place(topLeft: CGPoint(x: frame.minX, y: frame.maxY), hadKeyboard: isKeyWindow) : nil }

    /// Right where it was before an update.
    func show(at place: Place) {
        guard NSScreen.screens.contains(where: { $0.frame.insetBy(dx: 0, dy: -1).contains(place.topLeft) }) else { return show() }
        sizeToFit()
        setFrameTopLeftPoint(place.topLeft)
        animationBehavior = .none  // it's as if it had never been away
        if place.hadKeyboard { makeKeyAndOrderFront(nil) }
        orderFrontRegardless()
        animationBehavior = .default
    }

    private func sizeToFit() {
        if let view = contentViewController?.view { setContentSize(view.fittingSize) }
    }

    /// It only gets its size once its contents are laid out, and that would otherwise be when it's shown.
    func center(in area: CGRect) {
        sizeToFit()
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
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if notification.object is SettingsWindow { updater.forgetAnswer() }
        }
    }

    /// Between the menu bar and the bottom of the screen, less the title bar. The Dock may still be there, but not for long.
    private static var room: CGFloat { (NSScreen.screens.map { $0.visibleFrame.maxY - $0.frame.minY }.min() ?? 800) - 32 }

    private var content: some View {
        VStack(spacing: 16) {
            CornerPicker(corner: $preferences.corner, animates: animates)
            if preferences.isSetUp { settings } else { welcome }
        }
        .padding([.horizontal, .bottom], 20)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var animates: Bool { preferences.wantsAnimations && !reduceMotion }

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
                Button("Keep the Dock") { finish(hidingDock: false) }.glassButton()
                Button("Hide the Dock") { finish(hidingDock: true) }.glassButton(isProminent: true)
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
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                Text("Move the pointer to the \(preferences.corner.name) corner to open the donut.")
                if let action = dock.systemAction(in: preferences.corner) {
                    Text("Until you quit DonutDock, this corner won’t \(action).").detail()
                }
            }
            .multilineTextAlignment(.center)
            .padding(.bottom, 4)

            UpdateStatus(updater: updater, animates: animates)
            SettingsGroup {
                row("Return to the corner for the whole Dock", detail: "Move the pointer out of the arrow’s circle, then back to the corner.") {
                    Toggle("Return to the corner for the whole Dock", isOn: $preferences.rollsOutFromCorner)
                }
                row("Keyboard shortcut", detail: "Opens the donut. Use the arrow keys to select an item, Return to open it, and Tab to show the whole Dock.") {
                    ShortcutRecorder(shortcut: $preferences.shortcut)
                }
                QuickActionPicker(preferences: preferences)
                downloads
            }
            SettingsGroup {
                row("Hide the Dock", detail: "The Dock returns when you quit DonutDock.") {
                    Toggle("Hide the Dock", isOn: $preferences.hidesDock)
                }
                row("Extend windows to the screen edge", detail: windows.access == .someApps ? "In apps you allow, windows that reach the Dock expand to fill its space." : "Windows that reach the Dock expand to fill its space.") {
                    Toggle("Extend windows to the screen edge", isOn: $preferences.fillsScreen).disabled(!preferences.hidesDock)
                }
                if windows.needsPermission { permissionNotice }
            }
            SettingsGroup {
                row("Animations", detail: reduceMotion ? "Animations are off because Reduce Motion is on in System Settings." : nil) {
                    Toggle("Animations", isOn: reduceMotion ? .constant(false) : $preferences.wantsAnimations).disabled(reduceMotion)
                }
                row("Open at login", detail: loginDetail) {
                    Toggle("Open at login", isOn: Binding(get: { opensAtLogin }, set: setOpensAtLogin))
                }
            }
        }
        .toggleStyle(.switch)
        .glassButton()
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
                    Text("Allowed").foregroundStyle(.quiet)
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
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text("DonutDock needs permission to resize windows and open Spotlight. This also lets you right-click an app to see its windows and recent files.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Allow in System Settings…") { guide.start() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ title: LocalizedStringKey, detail: LocalizedStringKey?, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).detail() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
}

/// Settings that belong together, on a piece of glass.
private struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { Divider() }
                    row.padding(.vertical, 8)
                }
            }
        }
        .padding(.vertical, 2)
        .settingsGlass()
    }
}

/// White on glass in the accent color. In a window without focus that glass turns gray, and then it's the color of any other text.
private struct OnAccent: ViewModifier {
    let isOn: Bool
    @Environment(\.appearsActive) private var isActive

    func body(content: Content) -> some View {
        content.foregroundStyle(isOn && isActive ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
    }
}

private extension View {
    static var noTint: Color { .primary.opacity(0.06) }

    /// What explains a setting, under its name.
    func detail() -> some View {
        font(.subheadline).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
    }

    func onAccent(_ isOn: Bool = true) -> some View { modifier(OnAccent(isOn: isOn)) }

    func settingsGlass(_ tint: Color = noTint) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18)
        return padding(.horizontal, 16).clipShape(shape).glass(tint, in: shape)
    }
}

/// The version and everything about updates: looking for one, the offer, the progress and how it went. It's all the same piece of
/// glass, which grows and shrinks with what it has to say, and the window along with it.
private struct UpdateStatus: View {
    let updater: Updater
    let animates: Bool
    @State private var height: CGFloat?

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 10)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { new in
                withAnimation(animates && height != nil ? .smooth(duration: 0.35) : nil) { height = new }
            }
            .frame(height: height, alignment: .top)
            .settingsGlass(color)
            .animation(.easeOut(duration: 0.25), value: color)
    }

    private var content: some View {
        ZStack(alignment: .topLeading) {
            switch updater.state {
            case .idle, .checking, .upToDate:
                HStack {
                    Text("Version \(Updater.version)")
                    Spacer()
                    answer
                }
                .frame(minHeight: 24)
                .transition(.turn)
            case .available(let release), .updating(let release, _):
                VStack(alignment: .leading, spacing: 10) {
                    Text("DonutDock \(release.version) is available. [What’s new](\(release.htmlUrl.absoluteString))").tint(linkColor)
                    UpdateButton(progress: progress, animates: animates) { Task { await updater.install(release) } }
                }
                .transition(.turn)
            case .failed(let problem, _):
                VStack(alignment: .leading, spacing: 10) {
                    Text(problem)
                    HStack {
                        Button("Try Again") { Task { await updater.tryAgain() } }
                        Button("Open Download Page") { NSWorkspace.shared.open(Updater.downloadPage) }
                    }
                }
                .transition(.turn)
            case .updated:
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Updated to DonutDock \(Updater.version). [What’s new](\(Updater.notes.absoluteString))").tint(linkColor)
                }
                .frame(minHeight: 24)
                .transition(.turn)
            }
        }
        .animation(.default, value: color)  // the transitions have their own, but need to be asked for
    }

    @ViewBuilder private var answer: some View {
        ZStack(alignment: .trailing) {
            switch updater.state {
            case .checking:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Checking…").foregroundStyle(.quiet)
                }
                .transition(.turn)
            case .upToDate:
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("You’re up to date").foregroundStyle(.quiet)
                }
                .accessibilityElement(children: .combine)
                .transition(.turn)
            default:
                Button("Check for Updates") { Task { await updater.check() } }.transition(.turn)
            }
        }
        .animation(.default, value: updater.state)
    }

    /// Lighter than macOS's own, which is hard to read on tinted glass. Only for the text, as buttons would be filled with it.
    private var linkColor: Color { Color(nsColor: .linkColor).mix(with: .primary, by: 0.35) }

    private var progress: Double? { if case .updating(_, let part) = updater.state { part } else { nil } }

    private var color: Color {
        switch updater.state {
        case .idle, .checking, .upToDate: Self.noTint
        case .available, .updating: .accentColor.opacity(0.15)
        case .failed: .yellow.opacity(0.15)
        case .updated: .green.opacity(0.15)
        }
    }
}

private extension AnyTransition {
    /// One text makes way before the next one comes, so they're never on top of each other.
    static let turn = asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.05)), removal: .opacity.animation(.easeOut(duration: 0.1)))
}

/// A piece of glass. Once it's clicked, it draws together into a drop, which stretches back to its full width as the work gets done.
private struct UpdateButton: View {
    /// From 0 to 1, or nil if it's still a button.
    let progress: Double?
    let animates: Bool
    let action: () -> Void

    var body: some View {
        Button("Update and Relaunch", action: action)
            .buttonStyle(Style(progress: progress, animates: animates))
            .allowsHitTesting(progress == nil)  // if it were disabled, the glass would lose its color
            .accessibilityRepresentation {
                if let progress {
                    ProgressView("Updating…", value: progress)
                } else {
                    Button("Update and Relaunch", action: action)
                }
            }
    }

    private struct Style: ButtonStyle {
        let progress: Double?
        let animates: Bool
        private static let height: CGFloat = 30

        func makeBody(configuration: Configuration) -> some View {
            GeometryReader { space in
                let width = Self.height + (space.size.width - Self.height) * (progress ?? 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary).opacity(progress == nil ? 0 : 1)
                    Color.clear.frame(width: width).glass(.accentColor, in: .capsule)
                    Group {
                        configuration.label.onAccent()
                            .opacity(progress == nil ? 1 : 0)
                            .animation(.easeOut(duration: 0.1), value: progress == nil)
                        ZStack {
                            Text("Updating…")
                            // Another color where the glass is.
                            Text("Updating…").onAccent()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .mask(alignment: .leading) { Rectangle().frame(width: width) }
                        }
                        .opacity(progress == nil ? 0 : 1)
                        .animation(.easeOut(duration: 0.2).delay(0.1), value: progress == nil)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .animation(animates ? .smooth(duration: 0.45) : nil, value: width)
            }
            .frame(height: Self.height)
            .fontWeight(.medium)
            .brightness(configuration.isPressed ? -0.1 : 0)
            .scaleEffect(configuration.isPressed && animates ? 0.98 : 1)
            .animation(animates ? .pop : nil, value: configuration.isPressed)
            .contentShape(.capsule)
        }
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
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Quick actions")
                Text(isFull ? "You’ve reached the limit of \(QuickAction.most) buttons. Click one again to remove it." : "Choose up to \(QuickAction.most) buttons to show in the corner. The whole Dock has them all.")
                    .detail()
            }
            GlassGroup {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0, alignment: .top), count: 5), spacing: 12) {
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
        .padding(.bottom, 2)
    }

    private func label(for action: QuickAction, isChosen: Bool) -> some View {
        VStack(spacing: 6) {
            Image(systemName: action.symbol)
                .font(.system(size: 16, weight: .semibold))
                .onAccent(isChosen)
                .frame(width: 40, height: 40)
                .glass(isChosen ? .accentColor : .primary.opacity(0.08), in: .circle)
            Text(action.name)
                .font(.subheadline)
                .foregroundStyle(isChosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.quiet))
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
                .frame(width: 52, height: 52)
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
        .frame(width: 192, height: 120)
        .background {
            LinearGradient(colors: [Color(red: 0.98, green: 0.45, blue: 0.55), Color(red: 0.42, green: 0.32, blue: 0.86)],
                           startPoint: .topTrailing, endPoint: .bottomLeading)
        }
        .clipShape(.rect(cornerRadius: 8))
        .padding(4)
        .background(.black, in: .rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.18)) }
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
        let ring = { (radius: CGFloat) in disc(radius).strokedPath(StrokeStyle(lineWidth: 11)) }
        return ring(42).union(ring(28)).union(disc(14)).intersection(Path(rect))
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
