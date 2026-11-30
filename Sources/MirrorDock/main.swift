import AppKit

/// AppKit entry point. Built with swiftc rather than SwiftUI's @main because SwiftUI's
/// macro plugins ship with Xcode, and this machine only has the Command Line Tools.
final class AppDelegate: NSObject, NSApplicationDelegate {

    private var window: NSWindow?
    private var controller: MainController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = MainController()
        self.controller = controller

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 880),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "MirrorDock"
        window.contentView = controller.view
        window.minSize = NSSize(width: 880, height: 820)
        // Draggable from anywhere, not just the title bar - the mirror is pinned to this
        // window's frame, so moving the window is how you move the device.
        window.isMovableByWindowBackground = true
        window.titlebarAppearsTransparent = true
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window

        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller?.shutdown()
    }
}

let application = NSApplication.shared
let delegate = AppDelegate()
application.delegate = delegate
application.setActivationPolicy(.regular)
application.run()
