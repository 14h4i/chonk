import Foundation

public enum ChonkFormat {
    public static func bytes(_ count: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        if count < 1000 {
            return "\(count) B"
        }
        var value = Double(count)
        var unitIndex = 0
        while value >= 999.5 && unitIndex < units.count - 1 {
            value /= 1000.0
            unitIndex += 1
        }
        if value >= 100 || unitIndex == 0 {
            return String(format: "%.0f %@", value, units[unitIndex])
        } else if value >= 10 {
            return String(format: "%.1f %@", value, units[unitIndex])
        } else {
            return String(format: "%.2f %@", value, units[unitIndex])
        }
    }

    public static func rate(_ bytesPerSecond: Double) -> String {
        guard bytesPerSecond > 0 else { return "0 B/s" }
        return "\(bytes(UInt64(max(0, bytesPerSecond))))/s"
    }

    public static func uptime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let days = total / 86_400
        let hours = (total % 86_400) / 3600
        let mins = (total % 3600) / 60
        if days > 0 {
            return "\(days)d \(hours)h \(mins)m"
        } else if hours > 0 {
            return "\(hours)h \(mins)m"
        } else {
            return "\(mins)m"
        }
    }

    public static func relativeAge(from date: Date?, now: Date = Date()) -> String {
        guard let date else { return "Unknown age" }
        let delta = max(0, now.timeIntervalSince(date))
        let days = Int(delta / 86_400)
        if days >= 365 {
            return "\(days / 365)y ago"
        } else if days >= 30 {
            return "\(days / 30)mo ago"
        } else if days >= 7 {
            return "\(days / 7)w ago"
        } else if days >= 1 {
            return "\(days)d ago"
        } else {
            let hours = Int(delta / 3600)
            return hours >= 1 ? "\(hours)h ago" : "Just now"
        }
    }
}
