import SwiftUI
import AppKit
import ChonkCore

@MainActor
final class ChonkAppDelegate: NSObject, NSApplicationDelegate {
    static let defaultWindowSize = NSSize(width: 1240, height: 760)
    var appState: AppState?

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppAppearance.saved.apply()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            for win in NSApp.windows where win.canBecomeMain {
                win.titlebarAppearsTransparent = true
                win.titleVisibility = .hidden
                win.isMovableByWindowBackground = true
                win.backgroundColor = ChonkTheme.canvas
                Self.enlargeIfNeverResized(win)
            }
        }
    }

    /// macOS brings back the last size of a window, so one still at the first default size would never get the larger one.
    private static func enlargeIfNeverResized(_ window: NSWindow) {
        guard window.frame.size == NSSize(width: 1080, height: 720), let screen = window.screen?.visibleFrame else { return }
        let old = window.frame
        let size = NSSize(width: min(defaultWindowSize.width, screen.width), height: min(defaultWindowSize.height, screen.height))
        let x = min(max(old.midX - size.width / 2, screen.minX), screen.maxX - size.width)
        let y = min(max(old.maxY - size.height, screen.minY), screen.maxY - size.height)
        window.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        appState?.shouldQuit() ?? .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState?.utilities.restoreSystemStateOnTermination()
    }
}

@main
struct ChonkApp: App {
    @NSApplicationDelegateAdaptor(ChonkAppDelegate.self) private var appDelegate
    @State private var state = AppState()

    var body: some Scene {
        WindowGroup("Chonk", id: "main") {
            MainWindowView(state: state)
                .onAppear {
                    appDelegate.appState = state
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(ChonkAppDelegate.defaultWindowSize)

        MenuBarExtra {
            MenuBarHUDPopoverView(state: state)
        } label: {
            MenuBarHUDLabel(state: state)
        }
        .menuBarExtraStyle(.window)
    }
}
