import AppKit
import ApplicationServices
import OSLog

private nonisolated let log = Logger(subsystem: "app.donutdock.DonutDock", category: "trash")

/// Opens and empties the Trash. It isn't like other folders: apps can't look inside, and whichever way one has macOS open it, the
/// Finder shows the home folder instead.
enum Trash {
    /// The Dock keeps track of this, for its own icon.
    static var isFull: Bool { UserDefaults.dock.bool(forKey: "trash-full") }

    static func open() {
        let dock = WindowAccess.current == .allApps ? SystemDock().process : nil
        Task {
            // The Dock may do it, and it has its Trash even while it's hidden.
            if let dock, await press(in: dock) { return log.info("The Dock opens it") }
            await askFinder(to: .open)
        }
    }

    /// As in the Dock's menu: the Finder asks the user whether they're sure, unless they've told it not to in its settings.
    static func empty() {
        guard isFull else { return }  // the Finder may never finish emptying one that's empty already
        Task { await askFinder(to: .empty) }
    }

    @concurrent private static func press(in dock: pid_t) async -> Bool {
        let items = AXUIElementCreateApplication(dock).children.flatMap(\.children)
        guard let trash = items.last(where: { $0.value(kAXSubroleAttribute) as? String == kAXTrashDockItemSubrole }) else { return false }
        return AXUIElementPerformAction(trash, kAXPressAction as CFString) == .success
    }

    nonisolated enum Request {
        case open, empty

        /// The Finder only asks before it empties the Trash if the request says it may *always* do so. With `canInteract`, which is
        /// what requests have by default, it deletes everything without a word.
        var options: NSAppleEventDescriptor.SendOptions { self == .open ? .waitForReply : [.noReply, .alwaysInteract] }

        func event(to finder: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
            let kind = self == .open ? (AEEventClass(kCoreEventClass), AEEventID(kAEOpenDocuments)) : (0x666E_6472, 0x656D_7074)  // "fndr", "empt"
            let event = NSAppleEventDescriptor(eventClass: kind.0, eventID: kind.1, targetDescriptor: finder,
                                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            if self == .open { event.setParam(Self.trash, forKeyword: AEKeyword(keyDirectObject)) }
            return event
        }

        /// `trash`, as a script would say it.
        private static var trash: NSAppleEventDescriptor {
            let trash = NSAppleEventDescriptor.record()
            trash.setDescriptor(NSAppleEventDescriptor(typeCode: DescType(cProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
            trash.setDescriptor(NSAppleEventDescriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
            trash.setDescriptor(NSAppleEventDescriptor(typeCode: 0x7472_7368), forKeyword: AEKeyword(keyAEKeyData))  // "trsh"
            trash.setDescriptor(.null(), forKeyword: AEKeyword(keyAEContainer))
            return trash.coerce(toDescriptorType: DescType(typeObjectSpecifier))!
        }
    }

    /// Before the first time, macOS asks the user whether that's all right.
    @concurrent private static func askFinder(to request: Request) async {
        let finder = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder"), event = request.event(to: finder)
        func permission(asking: Bool) -> OSStatus { AEDeterminePermissionToAutomateTarget(finder.aeDesc, event.eventClass, event.eventID, asking) }
        if permission(asking: false) == errAEEventNotPermitted {
            // It wasn't, but they still want something of the Trash. This is where they can change their mind.
            log.notice("The user doesn't allow it")
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            return
        }
        let answer = permission(asking: true)
        guard answer == noErr else { return log.notice("The Finder can't be asked: \(answer)") }
        let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first
        if request == .empty { app?.activate() }  // its question shouldn't end up behind other windows
        do {
            _ = try event.sendEvent(options: request.options, timeout: 30)
            if request == .open { app?.activate() }
            log.info("Asked the Finder to \(String(describing: request), privacy: .public) it")
        } catch {
            log.error("Couldn't \(String(describing: request), privacy: .public) it: \(error.localizedDescription, privacy: .public)")
        }
    }
}
