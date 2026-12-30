import SwiftUI
import AppKit
import ChonkCore

struct MenuBarHUDLabel: View {
    let state: AppState

    var body: some View {
        let inUse = state.privacyState.microphoneActive || state.privacyState.cameraActive
        HStack(spacing: 4) {
            Image(nsImage: CatHead.menuBarImage(showsDot: inUse))
                .accessibilityLabel(inUse ? "Chonk, microphone or camera in use" : "Chonk")
            if state.showMenuBarNumbers, let snap = state.latestSnapshot {
                Text(String(format: "%.0f%% %.0f%%", snap.cpu.totalPercent, snap.memory.usedPercent))
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            }
        }
    }
}

struct MenuBarHUDPopoverView: View {
    let state: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                CatHead(coat: .orange)
                    .frame(width: 26, height: 24)
                if let snap = state.latestSnapshot {
                    HealthScorePill(score: snap.healthScore)
                } else {
                    Text("Chonk")
                        .font(.system(size: 14, weight: .semibold))
                }
                Spacer()
                SecondaryButton(title: "Open") {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }
            }

            if let snap = state.latestSnapshot {
                VStack(spacing: 6) {
                    metric("CPU", String(format: "%.0f%%", snap.cpu.totalPercent))
                    metric(
                        "Memory",
                        String(format: "%.0f%%", snap.memory.usedPercent),
                        note: snap.memory.pressure == .nominal ? nil : snap.memory.pressure.rawValue,
                        noteColor: snap.memory.pressure == .critical ? ChonkTheme.danger : ChonkTheme.warning
                    )
                    metric("Free space", ChonkFormat.bytes(snap.disk.importantAvailableBytes))
                    metric("Network", "↓ \(ChonkFormat.rate(snap.network.downloadBytesPerSec))  ↑ \(ChonkFormat.rate(snap.network.uploadBytesPerSec))")
                }
                .padding(10)
                .cardSurface()

                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Top processes")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ChonkTheme.textSecondary)
                        Spacer()
                        if state.lifetimeFreedBytes > 0 {
                            Text("Freed \(ChonkFormat.bytes(state.lifetimeFreedBytes))")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(ChonkTheme.textSecondary)
                        }
                    }

                    ForEach(snap.topProcesses.prefix(3)) { proc in
                        HStack {
                            Text(proc.name)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(ChonkTheme.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Text(String(format: "%.1f%%", proc.cpuPercent))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(ChonkTheme.textSecondary)
                        }
                    }
                }
                .padding(10)
                .cardSurface()
            }
            if state.quitsAfterWiFiChange {
                Text("Quits when the Wi-Fi change is done")
                    .font(.system(size: 11))
                    .foregroundStyle(ChonkTheme.textSecondary)
            }
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(state.privacyState.microphoneActive ? ChonkTheme.warning : ChonkTheme.border)
                        .frame(width: 7, height: 7)
                    Image(systemName: "mic.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(state.privacyState.microphoneActive ? ChonkTheme.warning : ChonkTheme.textSecondary)

                    Circle()
                        .fill(state.privacyState.cameraActive ? ChonkTheme.positive : ChonkTheme.border)
                        .frame(width: 7, height: 7)
                    Image(systemName: "video.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(state.privacyState.cameraActive ? ChonkTheme.positive : ChonkTheme.textSecondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(ChonkTheme.fill, in: Capsule())

                Menu {
                    ForEach(KeepAwakeDuration.allCases) { dur in
                        Button(dur.rawValue) {
                            state.utilities.setKeepAwake(dur)
                        }
                    }
                } label: {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(state.utilities.activeKeepAwake == .off ? ChonkTheme.textSecondary : ChonkTheme.accent)
                        .frame(width: 28, height: 26)
                }
                .menuStyle(.borderlessButton)
                .help("Keep screen on")
                .accessibilityLabel("Keep screen on")

                Button {
                    state.overlayController.present(mode: .cleanBlack)
                } label: {
                    Image(systemName: "paintbrush.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(ChonkTheme.textSecondary)
                        .frame(width: 28, height: 26)
                }
                .buttonStyle(.plain)
                .help("Clean screen")
                .accessibilityLabel("Clean screen")

                Spacer()

                Button {
                    NSApp.terminate(nil)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(ChonkTheme.textSecondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.plain)
                .help("Quit Chonk")
                .accessibilityLabel("Quit Chonk")
            }
        }
        .padding(12)
        .frame(width: 264)
        .background(ChonkTheme.bgCanvas)
    }

    private func metric(_ title: String, _ value: String, note: String? = nil, noteColor: Color = ChonkTheme.warning) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .foregroundStyle(ChonkTheme.textSecondary)
            Spacer()
            if let note {
                Text(note)
                    .foregroundStyle(noteColor)
            }
            Text(value)
                .fontWeight(.semibold)
                .foregroundStyle(ChonkTheme.textPrimary)
        }
        .font(.system(size: 12).monospacedDigit())
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}
