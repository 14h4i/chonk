import SwiftUI
import AppKit
import ChonkCore

@MainActor
final class ChonkAppDelegate: NSObject, NSApplicationDelegate {
    var appState: AppState?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            for win in NSApp.windows where win.canBecomeMain {
                win.titlebarAppearsTransparent = true
                win.titleVisibility = .hidden
                win.isMovableByWindowBackground = true
                win.backgroundColor = ChonkTheme.canvas
            }
        }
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
        .defaultSize(width: 1080, height: 720)

        MenuBarExtra {
            MenuBarHUDPopoverView(state: state)
        } label: {
            MenuBarHUDLabel(state: state)
        }
        .menuBarExtraStyle(.window)
    }
}
