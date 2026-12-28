import Foundation

public struct CpuMetrics: Sendable, Codable {
    public let totalPercent: Double
    public let userPercent: Double
    public let systemPercent: Double
    public let idlePercent: Double
    public let perCorePercent: [Double]
    public let loadAvg1: Double
    public let loadAvg5: Double
    public let loadAvg15: Double
    public let logicalCores: Int

    public init(
        totalPercent: Double,
        userPercent: Double,
        systemPercent: Double,
        idlePercent: Double,
        perCorePercent: [Double],
        loadAvg1: Double,
        loadAvg5: Double,
        loadAvg15: Double,
        logicalCores: Int
    ) {
        self.totalPercent = totalPercent
        self.userPercent = userPercent
        self.systemPercent = systemPercent
        self.idlePercent = idlePercent
        self.perCorePercent = perCorePercent
        self.loadAvg1 = loadAvg1
        self.loadAvg5 = loadAvg5
        self.loadAvg15 = loadAvg15
        self.logicalCores = logicalCores
    }
}

public enum MemoryPressureLevel: String, Sendable, Codable {
    case nominal = "Nominal"
    case warning = "Elevated"
    case critical = "Critical"
}

public struct MemoryMetrics: Sendable, Codable {
    public let totalBytes: UInt64
    public let usedBytes: UInt64
    public let availableBytes: UInt64
    public let appMemoryBytes: UInt64
    public let wiredBytes: UInt64
    public let compressedBytes: UInt64
    public let cachedFilesBytes: UInt64
    public let swapUsedBytes: UInt64
    public let swapTotalBytes: UInt64
    public let pressure: MemoryPressureLevel

    public var usedPercent: Double {
        guard totalBytes > 0 else { return 0 }
        return min(100.0, (Double(usedBytes) / Double(totalBytes)) * 100.0)
    }

    public init(
        totalBytes: UInt64,
        usedBytes: UInt64,
        availableBytes: UInt64,
        appMemoryBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        cachedFilesBytes: UInt64,
        swapUsedBytes: UInt64,
        swapTotalBytes: UInt64,
        pressure: MemoryPressureLevel
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.availableBytes = availableBytes
        self.appMemoryBytes = appMemoryBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.cachedFilesBytes = cachedFilesBytes
        self.swapUsedBytes = swapUsedBytes
        self.swapTotalBytes = swapTotalBytes
        self.pressure = pressure
    }
}

public struct DiskIOMetrics: Sendable, Codable {
    public let totalBytes: UInt64
    public let freeBytes: UInt64
    public let importantAvailableBytes: UInt64
    public let purgeableBytes: UInt64
    public let readBytesPerSec: Double
    public let writeBytesPerSec: Double

    public var usedBytes: UInt64 {
        totalBytes > freeBytes ? totalBytes - freeBytes : 0
    }

    public var usedPercent: Double {
        guard totalBytes > 0 else { return 0 }
        return min(100.0, (Double(usedBytes) / Double(totalBytes)) * 100.0)
    }

    public init(
        totalBytes: UInt64,
        freeBytes: UInt64,
        importantAvailableBytes: UInt64,
        purgeableBytes: UInt64,
        readBytesPerSec: Double,
        writeBytesPerSec: Double
    ) {
        self.totalBytes = totalBytes
        self.freeBytes = freeBytes
        self.importantAvailableBytes = importantAvailableBytes
        self.purgeableBytes = purgeableBytes
        self.readBytesPerSec = readBytesPerSec
        self.writeBytesPerSec = writeBytesPerSec
    }
}

public struct NetworkMetrics: Sendable, Codable {
    public let primaryInterface: String
    public let downloadBytesPerSec: Double
    public let uploadBytesPerSec: Double
    public let localIPv4: String?
    public let proxySummary: String?
    public let usesTunnelDefaultRoute: Bool

    public init(
        primaryInterface: String,
        downloadBytesPerSec: Double,
        uploadBytesPerSec: Double,
        localIPv4: String?,
        proxySummary: String?,
        usesTunnelDefaultRoute: Bool
    ) {
        self.primaryInterface = primaryInterface
        self.downloadBytesPerSec = downloadBytesPerSec
        self.uploadBytesPerSec = uploadBytesPerSec
        self.localIPv4 = localIPv4
        self.proxySummary = proxySummary
        self.usesTunnelDefaultRoute = usesTunnelDefaultRoute
    }
}

public struct PowerThermalMetrics: Sendable, Codable {
    public let hasBattery: Bool
    public let batteryPercent: Int
    public let isCharging: Bool
    public let isPluggedIn: Bool
    public let cycleCount: Int?
    public let maxCapacityPercent: Int?
    public let condition: String
    public let thermalStateLabel: String
    public let temperatureCelsius: Double?
    public let fanRPMs: [Int]

    public init(
        hasBattery: Bool,
        batteryPercent: Int,
        isCharging: Bool,
        isPluggedIn: Bool,
        cycleCount: Int?,
        maxCapacityPercent: Int?,
        condition: String,
        thermalStateLabel: String,
        temperatureCelsius: Double?,
        fanRPMs: [Int]
    ) {
        self.hasBattery = hasBattery
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.isPluggedIn = isPluggedIn
        self.cycleCount = cycleCount
        self.maxCapacityPercent = maxCapacityPercent
        self.condition = condition
        self.thermalStateLabel = thermalStateLabel
        self.temperatureCelsius = temperatureCelsius
        self.fanRPMs = fanRPMs
    }
}

public struct ProcessSnapshotEntry: Identifiable, Hashable, Sendable, Codable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let name: String
    public let cpuPercent: Double
    public let residentBytes: UInt64
    public let state: String
    public var isZombie: Bool {
        state.uppercased().contains("Z")
    }

    public init(pid: Int32, name: String, cpuPercent: Double, residentBytes: UInt64, state: String) {
        self.pid = pid
        self.name = name
        self.cpuPercent = cpuPercent
        self.residentBytes = residentBytes
        self.state = state
    }
}

public struct SystemStatusSnapshot: Sendable, Codable {
    public let timestamp: Date
    public let machineModel: String
    public let chipBrand: String
    public let macOSVersion: String
    public let uptimeSeconds: TimeInterval
    public let healthScore: Int
    public let cpu: CpuMetrics
    public let memory: MemoryMetrics
    public let disk: DiskIOMetrics
    public let network: NetworkMetrics
    public let power: PowerThermalMetrics
    public let topProcesses: [ProcessSnapshotEntry]
    public let zombieCount: Int

    public init(
        timestamp: Date,
        machineModel: String,
        chipBrand: String,
        macOSVersion: String,
        uptimeSeconds: TimeInterval,
        healthScore: Int,
        cpu: CpuMetrics,
        memory: MemoryMetrics,
        disk: DiskIOMetrics,
        network: NetworkMetrics,
        power: PowerThermalMetrics,
        topProcesses: [ProcessSnapshotEntry],
        zombieCount: Int
    ) {
        self.timestamp = timestamp
        self.machineModel = machineModel
        self.chipBrand = chipBrand
        self.macOSVersion = macOSVersion
        self.uptimeSeconds = uptimeSeconds
        self.healthScore = healthScore
        self.cpu = cpu
        self.memory = memory
        self.disk = disk
        self.network = network
        self.power = power
        self.topProcesses = topProcesses
        self.zombieCount = zombieCount
    }
}
