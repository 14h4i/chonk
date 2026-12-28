import Foundation
import Darwin
import IOKit
import IOKit.ps
import SystemConfiguration

public actor SystemStatusMonitor {
    private struct CoreTicks: Sendable {
        let user: UInt64
        let system: UInt64
        let idle: UInt64
        let nice: UInt64
        static let zero = CoreTicks(user: 0, system: 0, idle: 0, nice: 0)
    }

    private var previousCoreTicks: [CoreTicks] = []
    private var previousDiskSample: (timestamp: TimeInterval, readBytes: UInt64, writeBytes: UInt64)?
    private var previousNetSample: (timestamp: TimeInterval, rxBytes: UInt64, txBytes: UInt64)?

    private let cachedModel: String
    private let cachedChip: String
    private let cachedOSVersion: String

    public init() {
        self.cachedModel = Self.sysctlString("hw.model") ?? "Mac"
        self.cachedChip = Self.sysctlString("machdep.cpu.brand_string") ?? "Apple Silicon"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        self.cachedOSVersion = "macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
    }

    public func sampleSnapshot(includeProcesses: Bool = true) -> SystemStatusSnapshot {
        let now = Date()
        let monoNow = ProcessInfo.processInfo.systemUptime

        let cpu = sampleCPU()
        let memory = sampleMemory()
        let disk = sampleDisk(monoNow: monoNow)
        let network = sampleNetwork(monoNow: monoNow)
        let power = samplePowerAndThermals()
        let (procs, zombies) = includeProcesses ? Self.sampleProcesses(limit: 18) : ([], 0)

        let health = Self.computeHealthScore(cpu: cpu, memory: memory, disk: disk, power: power)

        return SystemStatusSnapshot(
            timestamp: now,
            machineModel: cachedModel,
            chipBrand: cachedChip,
            macOSVersion: cachedOSVersion,
            uptimeSeconds: monoNow,
            healthScore: health,
            cpu: cpu,
            memory: memory,
            disk: disk,
            network: network,
            power: power,
            topProcesses: procs,
            zombieCount: zombies
        )
    }

    // MARK: - CPU (Mach host_processor_info)

    private func sampleCPU() -> CpuMetrics {
        var numCPUsU: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUsU,
            &cpuInfo,
            &numCPUInfo
        )

        var loads = [Double](repeating: 0, count: 3)
        getloadavg(&loads, 3)
        let logicalCores = max(1, ProcessInfo.processInfo.activeProcessorCount)

        guard kr == KERN_SUCCESS, let infoPtr = cpuInfo, numCPUsU > 0 else {
            return CpuMetrics(
                totalPercent: 0,
                userPercent: 0,
                systemPercent: 0,
                idlePercent: 100,
                perCorePercent: [],
                loadAvg1: loads[0],
                loadAvg5: loads[1],
                loadAvg15: loads[2],
                logicalCores: logicalCores
            )
        }

        defer {
            let byteCount = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: infoPtr), byteCount)
        }

        let coreCount = Int(numCPUsU)
        var currentTicks: [CoreTicks] = []
        currentTicks.reserveCapacity(coreCount)

        for i in 0..<coreCount {
            let base = Int(CPU_STATE_MAX) * i
            let u = UInt64(max(0, infoPtr[base + Int(CPU_STATE_USER)]))
            let s = UInt64(max(0, infoPtr[base + Int(CPU_STATE_SYSTEM)]))
            let idl = UInt64(max(0, infoPtr[base + Int(CPU_STATE_IDLE)]))
            let n = UInt64(max(0, infoPtr[base + Int(CPU_STATE_NICE)]))
            currentTicks.append(CoreTicks(user: u, system: s, idle: idl, nice: n))
        }

        var perCore: [Double] = []
        var sumUser: UInt64 = 0
        var sumSys: UInt64 = 0
        var sumIdle: UInt64 = 0

        for i in 0..<coreCount {
            let cur = currentTicks[i]
            let prev = i < previousCoreTicks.count ? previousCoreTicks[i] : .zero
            let curUser = cur.user &+ cur.nice
            let prevUser = prev.user &+ prev.nice
            let du: UInt64 = curUser >= prevUser ? curUser - prevUser : 0
            let ds: UInt64 = cur.system >= prev.system ? cur.system - prev.system : 0
            let di: UInt64 = cur.idle >= prev.idle ? cur.idle - prev.idle : 0
            let total: UInt64 = du + ds + di
            if total > 0 {
                let pct = (Double(du + ds) / Double(total)) * 100.0
                perCore.append(pct)
            } else {
                perCore.append(0)
            }
            sumUser += du
            sumSys += ds
            sumIdle += di
        }

        previousCoreTicks = currentTicks
        let grandTotal = Double(max(1, sumUser + sumSys + sumIdle))
        let userPct = Double(sumUser) / grandTotal * 100.0
        let sysPct = Double(sumSys) / grandTotal * 100.0
        let idlePct = max(0, 100.0 - userPct - sysPct)

        return CpuMetrics(
            totalPercent: min(100.0, userPct + sysPct),
            userPercent: userPct,
            systemPercent: sysPct,
            idlePercent: idlePct,
            perCorePercent: perCore,
            loadAvg1: loads[0],
            loadAvg5: loads[1],
            loadAvg15: loads[2],
            logicalCores: logicalCores
        )
    }

    // MARK: - Memory (Mach host_statistics64 + vm.swapusage)

    private func sampleMemory() -> MemoryMetrics {
        let total = ProcessInfo.processInfo.physicalMemory
        var pageSize: vm_size_t = 16384
        host_page_size(mach_host_self(), &pageSize)
        let ps = UInt64(pageSize)

        var vmStat = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vmStat) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        _ = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)

        guard kr == KERN_SUCCESS else {
            return MemoryMetrics(
                totalBytes: total,
                usedBytes: 0,
                availableBytes: total,
                appMemoryBytes: 0,
                wiredBytes: 0,
                compressedBytes: 0,
                cachedFilesBytes: 0,
                swapUsedBytes: swap.xsu_used,
                swapTotalBytes: swap.xsu_total,
                pressure: .nominal
            )
        }

        let wired = UInt64(vmStat.wire_count) * ps
        let compressed = UInt64(vmStat.compressor_page_count) * ps
        let internalPages = UInt64(vmStat.internal_page_count > vmStat.purgeable_count ? vmStat.internal_page_count - vmStat.purgeable_count : 0)
        let appMem = internalPages * ps
        let cached = UInt64(vmStat.external_page_count + vmStat.purgeable_count) * ps
        let used = min(total, appMem + wired + compressed)
        let avail = total > used ? total - used : 0

        let availRatio = total > 0 ? Double(avail) / Double(total) : 1.0
        let compressedRatio = total > 0 ? Double(compressed) / Double(total) : 0.0
        let pressure: MemoryPressureLevel
        if availRatio < 0.08 || compressedRatio > 0.35 {
            pressure = .critical
        } else if availRatio < 0.18 || compressedRatio > 0.20 || swap.xsu_used > 2 * 1_000_000_000 {
            pressure = .warning
        } else {
            pressure = .nominal
        }

        return MemoryMetrics(
            totalBytes: total,
            usedBytes: used,
            availableBytes: avail,
            appMemoryBytes: appMem,
            wiredBytes: wired,
            compressedBytes: compressed,
            cachedFilesBytes: cached,
            swapUsedBytes: swap.xsu_used,
            swapTotalBytes: swap.xsu_total,
            pressure: pressure
        )
    }

    // MARK: - Disk Capacity + Live IOKit Block Throughput

    private func sampleDisk(monoNow: TimeInterval) -> DiskIOMetrics {
        let rootURL = URL(fileURLWithPath: "/")
        let values = try? rootURL.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ])
        let total = UInt64(max(0, values?.volumeTotalCapacity ?? 0))
        let freeStrict = UInt64(max(0, values?.volumeAvailableCapacity ?? 0))
        let importantAvail = UInt64(max(0, values?.volumeAvailableCapacityForImportantUsageKeyValue ?? Int64(freeStrict)))
        let purgeable = importantAvail > freeStrict ? importantAvail - freeStrict : 0

        let (cumRead, cumWrite) = Self.readIOKitBlockStorageCounters()
        var readRate = 0.0
        var writeRate = 0.0
        if let prev = previousDiskSample {
            let dt = max(0.05, monoNow - prev.timestamp)
            if cumRead >= prev.readBytes {
                readRate = Double(cumRead - prev.readBytes) / dt
            }
            if cumWrite >= prev.writeBytes {
                writeRate = Double(cumWrite - prev.writeBytes) / dt
            }
        }
        previousDiskSample = (monoNow, cumRead, cumWrite)

        return DiskIOMetrics(
            totalBytes: total,
            freeBytes: importantAvail,
            importantAvailableBytes: importantAvail,
            purgeableBytes: purgeable,
            readBytesPerSec: readRate,
            writeBytesPerSec: writeRate
        )
    }

    private static func readIOKitBlockStorageCounters() -> (read: UInt64, write: UInt64) {
        guard let matching = IOServiceMatching("IOBlockStorageDriver") else { return (0, 0) }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return (0, 0)
        }
        defer { IOObjectRelease(iterator) }

        var totalRead: UInt64 = 0
        var totalWrite: UInt64 = 0

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }
            if let props = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? [String: Any] {
                if let r = props["Bytes (Read)"] as? NSNumber {
                    totalRead &+= r.uint64Value
                }
                if let w = props["Bytes (Write)"] as? NSNumber {
                    totalWrite &+= w.uint64Value
                }
            }
        }
        return (totalRead, totalWrite)
    }

    // MARK: - Network Rates (getifaddrs with Tunnel vs Physical Deduplication)

    private func sampleNetwork(monoNow: TimeInterval) -> NetworkMetrics {
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let firstAddr = ifaddrPtr else {
            return NetworkMetrics(
                primaryInterface: "en0",
                downloadBytesPerSec: 0,
                uploadBytesPerSec: 0,
                localIPv4: nil,
                proxySummary: nil,
                usesTunnelDefaultRoute: false
            )
        }
        defer { freeifaddrs(firstAddr) }

        var physicalRx: UInt64 = 0
        var physicalTx: UInt64 = 0
        var tunnelRx: UInt64 = 0
        var tunnelTx: UInt64 = 0
        var activeTunnelName: String?
        var primaryPhysName = "en0"
        var localIP: String?

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let ifa = cursor?.pointee {
            let name = String(cString: ifa.ifa_name)
            let flags = Int32(ifa.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_LOOPBACK) == 0

            if isUp, let addr = ifa.ifa_addr {
                let family = Int32(addr.pointee.sa_family)
                if family == AF_LINK, let dataPtr = ifa.ifa_data {
                    let netData = dataPtr.assumingMemoryBound(to: if_data.self).pointee
                    if name.hasPrefix("utun") || name.hasPrefix("ppp") || name.hasPrefix("ipsec") {
                        if netData.ifi_ibytes > 0 && netData.ifi_obytes > 0 {
                            tunnelRx &+= UInt64(netData.ifi_ibytes)
                            tunnelTx &+= UInt64(netData.ifi_obytes)
                            if activeTunnelName == nil {
                                activeTunnelName = name
                            }
                        }
                    } else if name.hasPrefix("en") || name.hasPrefix("bridge") {
                        physicalRx &+= UInt64(netData.ifi_ibytes)
                        physicalTx &+= UInt64(netData.ifi_obytes)
                    }
                } else if family == AF_INET && name.hasPrefix("en") && localIP == nil {
                    var hostBuf = [UInt8](repeating: 0, count: Int(NI_MAXHOST))
                    let nameRes = hostBuf.withUnsafeMutableBytes { rawBuf -> Int32 in
                        guard let base = rawBuf.baseAddress?.assumingMemoryBound(to: CChar.self) else { return -1 }
                        return getnameinfo(
                            addr,
                            socklen_t(addr.pointee.sa_len),
                            base,
                            socklen_t(rawBuf.count),
                            nil,
                            0,
                            NI_NUMERICHOST
                        )
                    }
                    if nameRes == 0 {
                        let nulIdx = hostBuf.firstIndex(of: 0) ?? hostBuf.count
                        let ip = String(decoding: hostBuf[0..<nulIdx], as: UTF8.self)
                        if !ip.hasPrefix("169.254.") {
                            localIP = ip
                            primaryPhysName = name
                        }
                    }
                }
            }
            cursor = ifa.ifa_next
        }

        // Measure physical carrier exclusively so VPN tunnel bytes aren't double-counted
        let rxNow = physicalRx > 0 ? physicalRx : tunnelRx
        let txNow = physicalTx > 0 ? physicalTx : tunnelTx

        var downRate = 0.0
        var upRate = 0.0
        if let prev = previousNetSample {
            let dt = max(0.05, monoNow - prev.timestamp)
            if rxNow >= prev.rxBytes {
                downRate = Double(rxNow - prev.rxBytes) / dt
            }
            if txNow >= prev.txBytes {
                upRate = Double(txNow - prev.txBytes) / dt
            }
        }
        previousNetSample = (monoNow, rxNow, txNow)

        return NetworkMetrics(
            primaryInterface: activeTunnelName ?? primaryPhysName,
            downloadBytesPerSec: downRate,
            uploadBytesPerSec: upRate,
            localIPv4: localIP,
            proxySummary: Self.detectSystemProxy(),
            usesTunnelDefaultRoute: activeTunnelName != nil
        )
    }

    private static func detectSystemProxy() -> String? {
        guard let dict = SCDynamicStoreCopyProxies(nil) as? [String: Any] else { return nil }
        if (dict["HTTPEnable"] as? Int) == 1, let host = dict["HTTPProxy"] as? String {
            let port = dict["HTTPPort"] as? Int ?? 80
            return "HTTP · \(host):\(port)"
        }
        if (dict["SOCKSEnable"] as? Int) == 1, let host = dict["SOCKSProxy"] as? String {
            let port = dict["SOCKSPort"] as? Int ?? 1080
            return "SOCKS · \(host):\(port)"
        }
        return nil
    }

    // MARK: - Power, Battery Smart Registry & Thermal Pressure

    private func samplePowerAndThermals() -> PowerThermalMetrics {
        var hasBattery = false
        var percent = 100
        var isCharging = false
        var isPlugged = true
        var condition = "Normal"

        if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for ps in list {
                if let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any] {
                    hasBattery = true
                    let cur = desc[kIOPSCurrentCapacityKey as String] as? Int ?? 100
                    let maxCap = max(1, desc[kIOPSMaxCapacityKey as String] as? Int ?? 100)
                    percent = Int(round(Double(cur) / Double(maxCap) * 100.0))
                    isCharging = (desc[kIOPSIsChargingKey as String] as? Bool) ?? false
                    let powerState = desc[kIOPSPowerSourceStateKey as String] as? String ?? ""
                    isPlugged = (powerState == kIOPSACPowerValue as String)
                    if let health = desc[kIOPSBatteryHealthKey as String] as? String {
                        condition = health
                    }
                }
            }
        }

        let smart = Self.readAppleSmartBatteryRegistry()
        let thermalState: String
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermalState = "Nominal"
        case .fair: thermalState = "Fair (Warm)"
        case .serious: thermalState = "Serious (Hot)"
        case .critical: thermalState = "Critical (Throttling)"
        @unknown default: thermalState = "Nominal"
        }

        return PowerThermalMetrics(
            hasBattery: hasBattery,
            batteryPercent: percent,
            isCharging: isCharging,
            isPluggedIn: isPlugged,
            cycleCount: smart.cycles,
            maxCapacityPercent: smart.healthPercent,
            condition: condition,
            thermalStateLabel: thermalState,
            temperatureCelsius: smart.tempCelsius,
            fanRPMs: []
        )
    }

    private static func readAppleSmartBatteryRegistry() -> (cycles: Int?, healthPercent: Int?, tempCelsius: Double?) {
        let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard entry != 0 else { return (nil, nil, nil) }
        defer { IOObjectRelease(entry) }

        var propsRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let props = propsRef?.takeRetainedValue() as? [String: Any] else {
            return (nil, nil, nil)
        }

        let cycles = props["CycleCount"] as? Int
        var tempC: Double?
        if let rawTemp = props["Temperature"] as? Int, rawTemp > 0 {
            // AppleSmartBattery reports centi-Celsius (e.g. 3085 => 30.85°C) or deci-Kelvin on older models
            if rawTemp > 2000 && rawTemp < 4000 {
                let candidateCenti = Double(rawTemp) / 100.0
                if candidateCenti >= 15 && candidateCenti <= 65 {
                    tempC = candidateCenti
                } else {
                    tempC = (Double(rawTemp) / 10.0) - 273.15
                }
            }
        }

        var healthPct: Int?
        if let nominal = props["NominalChargeCapacity"] as? Int,
           let design = props["DesignCapacity"] as? Int,
           design > 0 {
            healthPct = min(100, Int(round(Double(nominal) / Double(design) * 100.0)))
        }
        return (cycles, healthPct, tempC)
    }

    // MARK: - Top Processes & Health Score

    public static func sampleProcesses(limit: Int = 18) -> (top: [ProcessSnapshotEntry], zombieCount: Int) {
        let out = ShellRunner.run(
            executable: "/bin/ps",
            arguments: ["-axo", "pid=,pcpu=,rss=,state=,comm="],
            timeoutSeconds: 3
        )
        guard out.exitCode == 0 else { return ([], 0) }

        var parsed: [ProcessSnapshotEntry] = []
        var zombies = 0

        for line in out.stdout.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 4, omittingEmptySubsequences: true, whereSeparator: \.isWhitespace)
            guard parts.count >= 5,
                  let pid = Int32(parts[0]),
                  let cpu = Double(parts[1]),
                  let rssKB = UInt64(parts[2]) else { continue }
            let state = String(parts[3])
            if state.uppercased().contains("Z") {
                zombies += 1
            }
            let rawComm = parts[4].trimmingCharacters(in: .whitespaces)
            let shortName = URL(fileURLWithPath: rawComm).lastPathComponent
            parsed.append(
                ProcessSnapshotEntry(
                    pid: pid,
                    name: shortName.isEmpty ? rawComm : shortName,
                    cpuPercent: cpu,
                    residentBytes: rssKB * 1024,
                    state: state
                )
            )
        }

        parsed.sort {
            if abs($0.cpuPercent - $1.cpuPercent) > 0.5 {
                return $0.cpuPercent > $1.cpuPercent
            }
            return $0.residentBytes > $1.residentBytes
        }
        return (Array(parsed.prefix(limit)), zombies)
    }

    public static func terminateProcess(pid: Int32, force: Bool) -> Bool {
        guard pid > 1, pid != getpid() else { return false }
        let sig = force ? SIGKILL : SIGTERM
        return kill(pid, sig) == 0
    }

    private static func computeHealthScore(
        cpu: CpuMetrics,
        memory: MemoryMetrics,
        disk: DiskIOMetrics,
        power: PowerThermalMetrics
    ) -> Int {
        var score = 100.0
        if cpu.totalPercent > 60 {
            score -= (cpu.totalPercent - 60) * 0.35
        }
        switch memory.pressure {
        case .nominal: break
        case .warning: score -= 12
        case .critical: score -= 28
        }
        if disk.usedPercent > 85 {
            score -= (disk.usedPercent - 85) * 1.4
        }
        if power.thermalStateLabel.contains("Serious") {
            score -= 15
        } else if power.thermalStateLabel.contains("Critical") {
            score -= 30
        }
        return max(10, min(100, Int(round(score))))
    }

    private static func sysctlString(_ name: String) -> String? {
        var size: Int = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        let nulIdx = buf.firstIndex(of: 0) ?? buf.count
        return String(decoding: buf[0..<nulIdx], as: UTF8.self)
    }
}

private extension URLResourceValues {
    var volumeAvailableCapacityForImportantUsageKeyValue: Int64? {
        volumeAvailableCapacityForImportantUsage
    }
}
