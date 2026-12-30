import Foundation

public enum AppSection: String, CaseIterable, Identifiable, Sendable {
    case overview = "Overview"
    case caches = "Caches"
    case aiTools = "AI tools"
    case projects = "Projects"
    case installers = "Installers"
    case docker = "Docker"
    case installedApps = "Installed apps"
    case slimDown = "Slim down"
    case diskMap = "Disk map"
    case monitor = "Monitor"
    case maintenance = "Maintenance"
    case tools = "Tools"
    case history = "History"
    case settings = "Settings"

    public struct SidebarGroup: Identifiable, Sendable {
        public let id: Int
        public let title: String?
        public let sections: [AppSection]
    }

    /// Every screen, in sidebar order.
    public static let sidebarGroups: [SidebarGroup] = [
        SidebarGroup(id: 0, title: nil, sections: [.overview]),
        SidebarGroup(id: 1, title: "Clean up", sections: CleanupGroup.allCases.map(\.section) + [.docker]),
        SidebarGroup(id: 2, title: "Apps", sections: [.installedApps, .slimDown]),
        SidebarGroup(id: 3, title: "Mac", sections: [.diskMap, .monitor, .maintenance, .tools]),
        SidebarGroup(id: 4, title: "Chonk", sections: [.history, .settings])
    ]

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .overview: return "Everything Chonk can clear, in one place"
        case .caches: return "Caches, logs and leftovers from removed apps"
        case .aiTools: return "Caches, old sessions and models from AI tools"
        case .projects: return "Build folders your projects can recreate"
        case .installers: return "Disk images and installers you already used"
        case .docker: return "Build cache, images and containers in Docker Desktop"
        case .installedApps: return "Uninstall apps, find updates and manage startup items"
        case .slimDown: return "Remove unused Intel code from Universal apps"
        case .diskMap: return "See which folders and files take up space"
        case .monitor: return "CPU, memory, disk, network, power and processes"
        case .maintenance: return "Refresh macOS caches and check your Mac’s health"
        case .tools: return "Keep the screen on, clean it, and check privacy"
        case .history: return "Every cleanup and preview Chonk has run"
        case .settings: return "How Chonk deletes, what it protects and where it looks"
        }
    }

    public var symbolName: String {
        switch self {
        case .overview: return "shippingbox"
        case .caches: return "archivebox"
        case .aiTools: return "sparkles"
        case .projects: return "hammer"
        case .installers: return "opticaldiscdrive"
        case .docker: return "square.stack.3d.up"
        case .installedApps: return "square.grid.2x2"
        case .slimDown: return "scissors"
        case .diskMap: return "square.grid.3x3.square"
        case .monitor: return "waveform.path.ecg"
        case .maintenance: return "wrench.and.screwdriver"
        case .tools: return "switch.2"
        case .history: return "clock.arrow.circlepath"
        case .settings: return "gearshape"
        }
    }
}
