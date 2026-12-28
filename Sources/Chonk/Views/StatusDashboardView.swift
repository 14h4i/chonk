import SwiftUI
import AppKit
import ChonkCore

struct StatusDashboardView: View {
    enum SortColumn {
        case name
        case pid
        case cpu
        case memory
    }

    let state: AppState
    @State private var showAllCores: Bool = false
    @State private var sortColumn: SortColumn = .cpu
    @State private var sortAscending: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(section: .monitor) {
                SecondaryButton(
                    title: state.utilities.activeKeepAwake == .off ? "Keep awake" : "Awake: \(state.utilities.activeKeepAwake.rawValue)",
                    icon: "cup.and.saucer",
                    isActive: state.utilities.activeKeepAwake != .off
                ) {
                    state.utilities.setKeepAwake(state.utilities.activeKeepAwake == .off ? .hour1 : .off)
                }
                SecondaryButton(title: "Clean screen", icon: "paintbrush") {
                    state.overlayController.present(mode: .cleanBlack)
                }
            }

            if let snap = state.latestSnapshot {
                ScrollView {
                    VStack(spacing: 14) {
                        machineCard(snap)
                        CardRow {
                            cpuTile(snap.cpu)
                            memoryTile(snap.memory)
                        }
                        CardRow {
                            diskTile(snap.disk)
                            networkTile(snap.network)
                        }
                        CardRow {
                            powerTile(snap.power)
                            thermalAndPrivacyTile(snap.power)
                        }
                        processesTableCard(snap)
                    }
                    .padding(.bottom, 28)
                }
            } else {
                BoxStageView(art: .searching, title: "Reading sensors…", message: "This takes a moment the first time.")
            }
        }
        .screenPadding()
    }

    private func machineCard(_ snap: SystemStatusSnapshot) -> some View {
        ChonkCard {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(snap.machineModel) · \(snap.chipBrand)")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(ChonkTheme.textPrimary)
                    Text("\(snap.macOSVersion) · \(ChonkFormat.bytes(snap.memory.totalBytes)) memory · Up \(ChonkFormat.uptime(snap.uptimeSeconds))")
                        .font(.system(size: 12))
                        .foregroundStyle(ChonkTheme.textSecondary)
                }
                Spacer()
                HealthScorePill(score: snap.healthScore)
            }
        }
    }

    private func cpuTile(_ cpu: CpuMetrics) -> some View {
        ChonkCard(
            title: "CPU",
            symbol: "cpu",
            trailingText: String(format: "%.1f%%", cpu.totalPercent)
        ) {
            SparklineChartView(values: state.cpuHistory, fixedMaxY: 100)

            HStack {
                Text(String(format: "Load %.2f · %.2f · %.2f (%d cores)", cpu.loadAvg1, cpu.loadAvg5, cpu.loadAvg15, cpu.logicalCores))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(ChonkTheme.textSecondary)
                Spacer()
                Button(showAllCores ? "Hide Cores" : "Cores") {
                    withAnimation(.easeOut(duration: 0.16)) {
                        showAllCores.toggle()
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ChonkTheme.accent)
            }

            if showAllCores && !cpu.perCorePercent.isEmpty {
                VStack(spacing: 4) {
                    ForEach(Array(cpu.perCorePercent.enumerated()), id: \.offset) { idx, pct in
                        HStack(spacing: 8) {
                            Text("C\(idx + 1)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(ChonkTheme.textSecondary)
                                .frame(width: 24, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(ChonkTheme.fill)
                                    Capsule()
                                        .fill(pct > 80 ? ChonkTheme.warning : ChonkTheme.accent)
                                        .frame(width: geo.size.width * CGFloat(min(1.0, max(0.0, pct / 100.0))))
                                }
                            }
                            .frame(height: 5)
                            Text(String(format: "%3.0f%%", pct))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(ChonkTheme.textSecondary)
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private func memoryTile(_ mem: MemoryMetrics) -> some View {
        let color: Color = switch mem.pressure {
        case .nominal: ChonkTheme.positive
        case .warning: ChonkTheme.warning
        case .critical: ChonkTheme.danger
        }

        return ChonkCard(
            title: "Memory",
            symbol: "memorychip",
            trailingText: "\(ChonkFormat.bytes(mem.usedBytes)) / \(ChonkFormat.bytes(mem.totalBytes))"
        ) {
            SparklineChartView(values: state.memoryHistory, color: color, fixedMaxY: 100)

            HStack(spacing: 10) {
                metricTag("Pressure", mem.pressure.rawValue, valueColor: color)
                metricTag("App", ChonkFormat.bytes(mem.appMemoryBytes))
                metricTag("Wired", ChonkFormat.bytes(mem.wiredBytes))
                metricTag("Compressed", ChonkFormat.bytes(mem.compressedBytes))
                metricTag("Swap", ChonkFormat.bytes(mem.swapUsedBytes))
            }
        }
    }

    private func diskTile(_ disk: DiskIOMetrics) -> some View {
        ChonkCard(
            title: "Disk",
            symbol: "internaldrive",
            trailingText: "\(ChonkFormat.bytes(disk.importantAvailableBytes)) free"
        ) {
            SparklineChartView(values: state.diskWriteHistory)

            HStack(spacing: 16) {
                metricTag("Used", "\(ChonkFormat.bytes(disk.usedBytes)) (\(String(format: "%.0f%%", disk.usedPercent)))")
                metricTag("Read", ChonkFormat.rate(disk.readBytesPerSec))
                metricTag("Write", ChonkFormat.rate(disk.writeBytesPerSec))
                if disk.purgeableBytes > 0 {
                    metricTag("Purgeable", ChonkFormat.bytes(disk.purgeableBytes))
                }
            }
        }
    }

    private func networkTile(_ net: NetworkMetrics) -> some View {
        ChonkCard(
            title: "Network · \(net.primaryInterface)",
            symbol: "network",
            trailingText: net.localIPv4 ?? "Offline"
        ) {
            SparklineChartView(values: state.netDownHistory)

            HStack(spacing: 16) {
                metricTag("Download", "↓ \(ChonkFormat.rate(net.downloadBytesPerSec))")
                metricTag("Upload", "↑ \(ChonkFormat.rate(net.uploadBytesPerSec))")
                if let proxy = net.proxySummary {
                    metricTag("Proxy", proxy)
                }
                Spacer()
                SecondaryButton(
                    title: "Low latency",
                    isActive: state.utilities.wifiLowLatencyEnabled
                ) {
                    let res = state.utilities.setWiFiLowLatency(!state.utilities.wifiLowLatencyEnabled)
                    state.postBanner(res.message)
                }
                .fixedSize()
                .help("Pauses AirDrop to make Wi-Fi more responsive")
            }
        }
    }

    private func powerTile(_ power: PowerThermalMetrics) -> some View {
        let batIcon = batteryQuarterIcon(percent: power.batteryPercent, charging: power.isCharging)
        return ChonkCard(
            title: power.hasBattery ? "Battery" : "Power Supply",
            symbol: batIcon,
            trailingText: power.hasBattery ? "\(power.batteryPercent)%" : "AC Power"
        ) {
            HStack(spacing: 18) {
                metricTag("State", power.isPluggedIn ? (power.isCharging ? "Charging" : "Charged (AC)") : "On Battery")
                metricTag("Health", power.maxCapacityPercent.map { "\($0)% (\(power.condition))" } ?? power.condition)
                metricTag("Cycles", power.cycleCount.map(String.init) ?? "—")
            }
        }
    }

    private func thermalAndPrivacyTile(_ power: PowerThermalMetrics) -> some View {
        ChonkCard(
            title: "Heat and privacy",
            symbol: "thermometer.medium",
            trailingText: power.temperatureCelsius.map { String(format: "%.1f°C", $0) } ?? power.thermalStateLabel
        ) {
            HStack(spacing: 18) {
                metricTag("Thermal state", power.thermalStateLabel)
                metricTag(
                    "Microphone",
                    state.privacyState.microphoneActive ? "In Use" : "Idle",
                    valueColor: state.privacyState.microphoneActive ? ChonkTheme.warning : ChonkTheme.textSecondary
                )
                metricTag(
                    "Camera",
                    state.privacyState.cameraActive ? "In Use" : "Idle",
                    valueColor: state.privacyState.cameraActive ? ChonkTheme.positive : ChonkTheme.textSecondary
                )
            }
        }
    }

    private func processesTableCard(_ snap: SystemStatusSnapshot) -> some View {
        let sorted = snap.topProcesses.sorted { lhs, rhs in
            let lPin = state.pinnedPIDs.contains(lhs.pid)
            let rPin = state.pinnedPIDs.contains(rhs.pid)
            if lPin != rPin { return lPin }

            let ordered: Bool
            switch sortColumn {
            case .name:
                ordered = lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            case .pid:
                ordered = lhs.pid < rhs.pid
            case .cpu:
                ordered = lhs.cpuPercent < rhs.cpuPercent
            case .memory:
                ordered = lhs.residentBytes < rhs.residentBytes
            }
            return sortAscending ? ordered : !ordered
        }

        return ChonkCard(
            title: "Processes",
            symbol: "waveform.path.ecg",
            trailingText: snap.zombieCount > 0 ? "\(snap.zombieCount) zombie" : "Right-click a process for more"
        ) {
            HStack(spacing: 10) {
                Text("").frame(width: 20)
                sortableHeader("Name", column: .name, alignment: .leading)
                Spacer()
                sortableHeader("PID", column: .pid, alignment: .trailing)
                    .frame(width: 72, alignment: .trailing)
                sortableHeader("CPU", column: .cpu, alignment: .trailing)
                    .frame(width: 88, alignment: .trailing)
                sortableHeader("Memory", column: .memory, alignment: .trailing)
                    .frame(width: 96, alignment: .trailing)
            }
            .padding(.bottom, 4)

            Divider().overlay(ChonkTheme.border)

            VStack(spacing: 2) {
                ForEach(sorted.prefix(14)) { proc in
                    let isPinned = state.pinnedPIDs.contains(proc.pid)
                    HStack(spacing: 10) {
                        Button {
                            if isPinned {
                                state.pinnedPIDs.remove(proc.pid)
                            } else {
                                state.pinnedPIDs.insert(proc.pid)
                            }
                        } label: {
                            Image(systemName: isPinned ? "pin.fill" : "pin")
                                .font(.system(size: 11))
                                .foregroundStyle(isPinned ? ChonkTheme.accent : ChonkTheme.textSecondary)
                                .frame(width: 20)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isPinned ? "Unpin \(proc.name)" : "Pin \(proc.name)")

                        Text(proc.name)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(ChonkTheme.textPrimary)
                            .lineLimit(1)

                        Spacer()

                        Text("\(proc.pid)")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(ChonkTheme.textSecondary)
                            .frame(width: 72, alignment: .trailing)

                        Text(String(format: "%.1f%%", proc.cpuPercent))
                            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(proc.cpuPercent > 80 ? ChonkTheme.warning : ChonkTheme.textPrimary)
                            .frame(width: 88, alignment: .trailing)

                        Text(ChonkFormat.bytes(proc.residentBytes))
                            .font(.system(size: 12.5).monospacedDigit())
                            .foregroundStyle(ChonkTheme.textSecondary)
                            .frame(width: 96, alignment: .trailing)
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isPinned ? ChonkTheme.fill : Color.clear)
                    )
                    .contextMenu {
                        Button(isPinned ? "Unpin Row" : "Pin Row to Top") {
                            if isPinned { state.pinnedPIDs.remove(proc.pid) } else { state.pinnedPIDs.insert(proc.pid) }
                        }
                        Button("Copy Process Name") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(proc.name, forType: .string)
                        }
                        Button("Copy PID (\(proc.pid))") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("\(proc.pid)", forType: .string)
                        }
                        if proc.pid > 1 {
                            Divider()
                            Button("Terminate (SIGTERM)") {
                                if SystemStatusMonitor.terminateProcess(pid: proc.pid, force: false) {
                                    state.postBanner("Sent SIGTERM to \(proc.name) (PID \(proc.pid)).")
                                }
                            }
                            Button("Force Quit (SIGKILL)", role: .destructive) {
                                if SystemStatusMonitor.terminateProcess(pid: proc.pid, force: true) {
                                    state.postBanner("Force-quit \(proc.name) (PID \(proc.pid)).")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func sortableHeader(_ title: String, column: SortColumn, alignment: Alignment) -> some View {
        Button {
            if sortColumn == column {
                sortAscending.toggle()
            } else {
                sortColumn = column
                sortAscending = (column == .name)
            }
        } label: {
            HStack(spacing: 4) {
                if alignment == .trailing { Spacer(minLength: 0) }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(sortColumn == column ? ChonkTheme.textPrimary : ChonkTheme.textSecondary)
                if sortColumn == column {
                    Image(systemName: sortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(ChonkTheme.accent)
                }
                if alignment == .leading { Spacer(minLength: 0) }
            }
        }
        .buttonStyle(.plain)
    }

    private func metricTag(_ label: String, _ value: String, valueColor: Color = ChonkTheme.textPrimary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(ChonkTheme.textSecondary)
            Text(value)
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(valueColor)
                .lineLimit(1)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private func batteryQuarterIcon(percent: Int, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        if percent >= 88 { return "battery.100percent" }
        if percent >= 63 { return "battery.75percent" }
        if percent >= 38 { return "battery.50percent" }
        if percent >= 13 { return "battery.25percent" }
        return "battery.0percent"
    }
}
