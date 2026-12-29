import AppKit
import ApplicationServices
import OSLog

private nonisolated let log = Logger(subsystem: "app.donutdock.DonutDock", category: "trash")

/// Opens the Trash in the Finder. It isn't like other folders: whichever way an app has macOS open this one, the Finder shows the
/// home folder instead.
enum Trash {
    static func open() {
        let dock = WindowAccess.current == .allApps ? SystemDock().process : nil
        Task {
            // The Dock may do it, and it has its Trash even while it's hidden.
            if let dock, await press(in: dock) { return log.info("The Dock opens it") }
            await askFinder()
        }
    }

    @concurrent private static func press(in dock: pid_t) async -> Bool {
        let items = AXUIElementCreateApplication(dock).children.flatMap(\.children)
        guard let trash = items.last(where: { $0.value(kAXSubroleAttribute) as? String == kAXTrashDockItemSubrole }) else { return false }
        return AXUIElementPerformAction(trash, kAXPressAction as CFString) == .success
    }

    /// Before the first time, macOS asks the user whether that's all right.
    @concurrent private static func askFinder() async {
        let finder = NSAppleEventDescriptor(bundleIdentifier: "com.apple.finder")
        if AEDeterminePermissionToAutomateTarget(finder.aeDesc, AEEventClass(kCoreEventClass), AEEventID(kAEOpenDocuments), false) == errAEEventNotPermitted {
            // It wasn't, but they still clicked the Trash. This is where they can change their mind.
            log.notice("The user doesn't allow it")
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            return
        }
        do {
            _ = try request(to: finder).sendEvent(options: .waitForReply, timeout: 120)  // long enough for an answer
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate()
            log.info("The Finder opens it")
        } catch {
            log.error("Couldn't open it: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// `open trash`, as a script would say it.
    private nonisolated static func request(to finder: NSAppleEventDescriptor) -> NSAppleEventDescriptor {
        let trash = NSAppleEventDescriptor.record()
        trash.setDescriptor(NSAppleEventDescriptor(typeCode: DescType(cProperty)), forKeyword: AEKeyword(keyAEDesiredClass))
        trash.setDescriptor(NSAppleEventDescriptor(enumCode: OSType(formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        trash.setDescriptor(NSAppleEventDescriptor(typeCode: 0x7472_7368), forKeyword: AEKeyword(keyAEKeyData))  // "trsh"
        trash.setDescriptor(.null(), forKeyword: AEKeyword(keyAEContainer))
        let request = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenDocuments), targetDescriptor: finder,
                                             returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        request.setParam(trash.coerce(toDescriptorType: DescType(typeObjectSpecifier))!, forKeyword: AEKeyword(keyDirectObject))
        return request
    }
}
