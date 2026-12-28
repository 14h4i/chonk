import SwiftUI
import AppKit
import ChonkCore

@MainActor
public final class CleanScreenOverlayController {
    private var windows: [NSWindow] = []
    private var keyMonitor: Any?
    private var colorIndex: Int = 0
    private var isDeadPixelCycleMode: Bool = false

    private static let cycleColors: [(name: String, color: Color)] = [
        ("Pure Black (Clean Screen)", .black),
        ("Dead Pixel — Pure White", .white),
        ("Subpixel — Red", .red),
        ("Subpixel — Green", .green),
        ("Subpixel — Blue", .blue)
    ]

    public init() {}

    public func present(mode: DeadPixelColorMode) {
        dismiss()
        switch mode {
        case .cleanBlack:
            colorIndex = 0
            isDeadPixelCycleMode = false
        case .white:
            colorIndex = 1
            isDeadPixelCycleMode = true
        case .red:
            colorIndex = 2
            isDeadPixelCycleMode = true
        case .green:
            colorIndex = 3
            isDeadPixelCycleMode = true
        case .blue:
            colorIndex = 4
            isDeadPixelCycleMode = true
        }

        for screen in NSScreen.screens {
            let win = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            win.level = .screenSaver
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            win.isOpaque = true
            win.backgroundColor = .black
            updateWindowContent(win)
            win.makeKeyAndOrderFront(nil)
            windows.append(win)
        }

        NSApp.activate(ignoringOtherApps: true)
        NSCursor.hide()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                // KeyCode 53 == Escape exits immediately
                if event.keyCode == 53 {
                    self.dismiss()
                    return nil
                }
                // Space or Right Arrow cycles test colors in Dead Pixel mode
                if self.isDeadPixelCycleMode && (event.keyCode == 49 || event.keyCode == 124) {
                    self.advanceColor()
                    return nil
                }
            } else if event.type == .leftMouseDown && self.isDeadPixelCycleMode {
                self.advanceColor()
                return nil
            }
            return nil // Absorb accidental clicks/keys while wiping screen/keyboard
        }
    }

    public func dismiss() {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        NSCursor.unhide()
        for w in windows {
            w.orderOut(nil)
        }
        windows.removeAll()
    }

    private func advanceColor() {
        colorIndex = (colorIndex + 1) % Self.cycleColors.count
        for w in windows {
            updateWindowContent(w)
        }
    }

    private func updateWindowContent(_ window: NSWindow) {
        let entry = Self.cycleColors[colorIndex]
        let isLight = (colorIndex == 1)
        let rootView = ZStack(alignment: .bottom) {
            entry.color.ignoresSafeArea()
            VStack(spacing: 6) {
                Text(entry.name)
                    .font(.system(.headline, design: .rounded))
                Text(isDeadPixelCycleMode
                     ? "Click or press Space to cycle colors · Press Esc to exit"
                     : "Keyboard & Click Shield Active for Cleaning · Press Esc to exit")
                    .font(.caption)
            }
            .foregroundStyle(isLight ? Color.black.opacity(0.55) : Color.white.opacity(0.45))
            .padding(.bottom, 36)
        }
        window.contentView = NSHostingView(rootView: rootView)
    }
}
