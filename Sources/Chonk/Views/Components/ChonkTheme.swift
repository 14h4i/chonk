import SwiftUI
import AppKit

/// Every colour in the app. Each one follows the system's light or dark appearance.
public enum ChonkTheme {
    public static let bgCanvas = Color(nsColor: canvas)
    public static let bgSidebar = dynamic(0xECE8F5, 0x1F1C29)
    public static let bgCard = dynamic(0xFFFFFF, 0x221F2D)
    public static let border = dynamic(0xDBD5EA, 0x353046)
    /// Hovered rows, selected rows, tags and empty tracks.
    public static let fill = dynamic(0xE8E2F5, 0x3A3352)

    public static let textPrimary = dynamic(0x272238, 0xF0EDF8)
    public static let textSecondary = dynamic(0x5F5877, 0xB0A8C8)

    public static let accent = dynamic(0x5B4694, 0xBFA9F5)
    public static let onAccent = dynamic(0xFFFFFF, 0x1E1140)
    public static let positive = dynamic(0x2F6B3C, 0x9ED3A6)
    public static let warning = dynamic(0x9A4009, 0xF59F6B)
    public static let danger = dynamic(0xB3261E, 0xFF9189)

    public static let floor = dynamic(0xE1D9F2, 0x282338)
    public static let box = dynamic(0xD8A46A, 0xB98650)
    public static let boxShade = dynamic(0xBD8649, 0x946535)
    public static let boxFlap = dynamic(0xECC592, 0xD3A671)
    public static let boxTape = dynamic(0xF7E3BF, 0xE3C797)

    static let canvas = dynamicNSColor(0xF8F6FC, 0x18161F)

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: dynamicNSColor(light, dark))
    }

    private static func dynamicNSColor(_ light: UInt32, _ dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat(hex >> 16 & 0xFF) / 255,
                green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
    }
}

/// Light, dark, or whatever the Mac uses.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    private static let key = "appearance"

    /// Follows the Mac when nothing valid is saved.
    static var saved: AppAppearance {
        UserDefaults.standard.string(forKey: key).flatMap(AppAppearance.init(rawValue:)) ?? .system
    }

    @MainActor func saveAndApply() {
        UserDefaults.standard.set(rawValue, forKey: Self.key)
        apply()
    }

    /// Set on the whole app, so sheets, alerts and the menu bar panel change together with the window.
    @MainActor func apply() {
        switch self {
        case .system: NSApplication.shared.appearance = nil
        case .light: NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case .dark: NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        }
    }
}
