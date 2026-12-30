import SwiftUI
import AppKit
import ChonkCore

struct InstallersView: View {
    let state: AppState

    var body: some View {
        CleanupScreen(
            state: state,
            group: .installers,
            intro: "Chonk looks for disk images, packages and installer archives you may no longer need.",
            scanningMessage: "Looking for DMG, PKG, ISO and XIP files."
        ) {
            EmptyView()
        } content: {
            ForEach(state.installerItems) { item in
                ItemRow(
                    title: item.fileName,
                    detail: "\(item.path.tildePath) · \(ChonkFormat.relativeAge(from: item.lastModified))",
                    sizeBytes: item.sizeBytes,
                    isOn: state.selection(\.installerItems, item.id),
                    disabled: item.isCurrentlyMounted
                ) {
                    Tag(text: "\(item.sourceGroup) · \(item.kindLabel)")
                    if item.isCurrentlyMounted { Tag(text: "Mounted, eject first", color: ChonkTheme.warning) }
                } actions: {
                    RevealButton(state: state, path: item.path)
                }
                .cardSurface()
            }
        }
    }
}

struct SlimUniversalView: View {
    let state: AppState

    var body: some View {
        let selectedBytes = state.slimCandidates.filter(\.isSelected).reduce(UInt64(0)) { $0 + $1.estimatedIntelBytes }
        let size = ChonkFormat.bytes(selectedBytes)

        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(section: .slimDown) {
                if !state.slimCandidates.isEmpty && !state.isScanningSlim {
                    SecondaryButton(title: "Scan again", icon: "arrow.clockwise") { state.runSlimScan() }
                        .disabled(state.isDeleting)
                    PrimaryButton(
                        title: state.isDeleting ? state.cleanupTitle : (state.dryRunMode ? "Preview \(size)" : "Slim \(size)"),
                        disabled: selectedBytes == 0,
                        isBusy: state.isDeleting
                    ) {
                        state.executeSelectedSlim()
                    }
                }
            }

            if state.isScanningSlim {
                BoxStageView(art: .searching, title: "Checking apps…", message: "Looking for Intel code in the apps in Applications.")
            } else if !SlimService.runsOnAppleSilicon {
                BoxStageView(
                    art: .sealed,
                    title: "Nothing to slim here",
                    message: "This Mac runs the Intel code in your apps, so it has to stay."
                )
            } else if state.slimCandidates.isEmpty {
                BoxStageView(
                    art: .sealed,
                    title: "Lighter apps",
                    message: "Universal apps carry code for Intel Macs. On Apple silicon you can remove it.",
                    actionTitle: "Scan apps"
                ) {
                    state.runSlimScan()
                }
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(state.slimCandidates) { app in
                            row(app)
                        }
                    }
                    .padding(.bottom, 28)
                }
            }
        }
        .screenPadding()
    }

    private func row(_ app: UniversalSlimCandidate) -> some View {
        HStack(spacing: 11) {
            ChonkCheckbox(
                label: "\(app.appName), saves \(ChonkFormat.bytes(app.estimatedIntelBytes))",
                isOn: state.selection(\.slimCandidates, app.id),
                disabled: app.skipReason != nil
            )
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundlePath))
                .resizable()
                .frame(width: 30, height: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(app.appName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ChonkTheme.textPrimary)
                    if let skip = app.skipReason { Tag(text: skip, color: ChonkTheme.warning) }
                }
                Text("\(app.bundlePath) · \(ChonkFormat.bytes(app.totalAppBytes)) now")
                    .font(.system(size: 12))
                    .foregroundStyle(ChonkTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text("Saves \(ChonkFormat.bytes(app.estimatedIntelBytes))")
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .foregroundStyle(ChonkTheme.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .cardSurface()
    }
}
