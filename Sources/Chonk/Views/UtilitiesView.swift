import SwiftUI
import ChonkCore

struct UtilitiesView: View {
    let state: AppState
    @State private var desktopIconsHidden: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(section: .tools) { EmptyView() }
            ScrollView {
                VStack(spacing: 14) {
                    keepScreenOnCard
                    CardRow {
                        cleanScreenCard
                        deadPixelCard
                    }
                    CardRow {
                        desktopAndWifiCard
                        privacyMonitorCard
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .screenPadding()
        .onAppear {
            desktopIconsHidden = state.utilities.areDesktopIconsHidden()
        }
    }

    private var keepScreenOnCard: some View {
        ChonkCard(
            title: "Keep screen on",
            symbol: "cup.and.saucer.fill",
            trailingText: state.utilities.activeKeepAwake.rawValue
        ) {
            Text("Keeps the display awake while something long is running. It ends by itself when the time is up.")
                .font(.system(size: 12))
                .foregroundStyle(ChonkTheme.textSecondary)

            HStack(spacing: 6) {
                ForEach(KeepAwakeDuration.allCases) { duration in
                    SecondaryButton(
                        title: duration.rawValue,
                        isActive: state.utilities.activeKeepAwake == duration
                    ) {
                        state.utilities.setKeepAwake(duration)
                        state.postBanner(duration == .off ? "Display sleep restored to normal." : "The screen stays on (\(duration.rawValue.lowercased())).")
                    }
                }
            }
        }
    }

    private var cleanScreenCard: some View {
        ChonkCard(
            title: "Clean screen",
            symbol: "paintbrush.fill"
        ) {
            Text("Turns every display black and ignores keys and clicks while you wipe them. Press Esc to finish.")
                .font(.system(size: 12))
                .foregroundStyle(ChonkTheme.textSecondary)

            SecondaryButton(
                title: "Start",
                icon: "paintbrush"
            ) {
                state.overlayController.present(mode: .cleanBlack)
            }
        }
    }

    private var deadPixelCard: some View {
        ChonkCard(
            title: "Dead pixel test",
            symbol: "display"
        ) {
            Text("Fills the screen with one color. Click or press Space for the next one, Esc to finish.")
                .font(.system(size: 12))
                .foregroundStyle(ChonkTheme.textSecondary)

            HStack(spacing: 8) {
                SecondaryButton(title: "White") { state.overlayController.present(mode: .white) }
                SecondaryButton(title: "Red") { state.overlayController.present(mode: .red) }
                SecondaryButton(title: "Green") { state.overlayController.present(mode: .green) }
                SecondaryButton(title: "Blue") { state.overlayController.present(mode: .blue) }
            }
        }
    }

    private var desktopAndWifiCard: some View {
        ChonkCard(
            title: "Desktop and Wi-Fi",
            symbol: "menubar.dock.rectangle"
        ) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Desktop icons")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ChonkTheme.textPrimary)
                    Text("Hides them from view. Your files stay where they are.")
                        .font(.system(size: 11))
                        .foregroundStyle(ChonkTheme.textSecondary)
                }
                Spacer()
                SecondaryButton(title: desktopIconsHidden ? "Show" : "Hide", isActive: desktopIconsHidden) {
                    desktopIconsHidden.toggle()
                    if state.utilities.setDesktopIconsHidden(desktopIconsHidden) {
                        state.postBanner(desktopIconsHidden ? "Desktop icons hidden." : "Desktop icons visible.")
                    }
                }
            }

            Divider().overlay(ChonkTheme.border)

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Wi-Fi low latency")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ChonkTheme.textPrimary)
                    Text("Pauses AirDrop until you turn it off or quit Chonk.")
                        .font(.system(size: 11))
                        .foregroundStyle(ChonkTheme.textSecondary)
                }
                Spacer()
                SecondaryButton(
                    title: state.utilities.wifiLowLatencyEnabled ? "Turn off" : "Turn on",
                    isActive: state.utilities.wifiLowLatencyEnabled
                ) {
                    let res = state.utilities.setWiFiLowLatency(!state.utilities.wifiLowLatencyEnabled)
                    state.postBanner(res.message)
                }
            }
        }
    }

    private var privacyMonitorCard: some View {
        ChonkCard(
            title: "Camera and microphone",
            symbol: "hand.raised.fill"
        ) {
            HStack(spacing: 28) {
                HStack(spacing: 10) {
                    Circle()
                        .fill(state.privacyState.microphoneActive ? ChonkTheme.warning : ChonkTheme.border)
                        .frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.privacyState.microphoneActive ? "Microphone in use" : "Microphone off")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ChonkTheme.textPrimary)
                        Text(state.privacyState.activeAudioDeviceNames.isEmpty
                             ? "No app is listening"
                             : state.privacyState.activeAudioDeviceNames.joined(separator: ", "))
                            .font(.system(size: 11.5))
                            .foregroundStyle(ChonkTheme.textSecondary)
                    }
                }

                HStack(spacing: 10) {
                    Circle()
                        .fill(state.privacyState.cameraActive ? ChonkTheme.positive : ChonkTheme.border)
                        .frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.privacyState.cameraActive ? "Camera in use" : "Camera off")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(ChonkTheme.textPrimary)
                        Text(state.privacyState.activeCameraNames.isEmpty
                             ? "No app is watching"
                             : state.privacyState.activeCameraNames.joined(separator: ", "))
                            .font(.system(size: 11.5))
                            .foregroundStyle(ChonkTheme.textSecondary)
                    }
                }
                Spacer()
            }
        }
    }
}
