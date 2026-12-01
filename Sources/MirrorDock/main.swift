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
            contentRect: NSRect(x: 0, y: 0, width: 1140, height: 780),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "MirrorDock"
        // The window title is redundant next to the wordmark in the content, and removing the
        // bar is most of what makes the app stop looking like a utility panel.
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentView = controller.view
        window.minSize = NSSize(width: 1000, height: 720)
        // Draggable from anywhere, not just the title bar - the mirror is pinned to this
        // window's frame, so moving the window is how you move the device.
        window.isMovableByWindowBackground = true
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window

        installMenu()
        NSApp.activate(ignoringOtherApps: true)
    }

    /// A menu bar is not decoration here: without an Edit menu there is no `paste:` action
    /// anywhere in the responder chain, so ⌘V silently does nothing in every text field.
    private func installMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About MirrorDock",
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide MirrorDock",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit MirrorDock",
                        action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All",
                        action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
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
