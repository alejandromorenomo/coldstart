import SwiftUI
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var vm: LauncherViewModel!

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        vm = LauncherViewModel()

        let contentView = MainView(vm: vm)
        let hosting = NSHostingView(rootView: contentView)

        let screenHeight = NSScreen.main?.visibleFrame.height ?? 800
        let initialHeight = min(690, max(540, screenHeight - 48))

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: initialHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.minSize = NSSize(width: 520, height: 520)
        window.maxSize = NSSize(width: 720, height: max(900, screenHeight))
        window.title = "Coldstart"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(red: 0.085, green: 0.09, blue: 0.10, alpha: 1.0)
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct ColdstartGUIMain {
    static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.run()
        }
    }
}
