import SwiftUI
import AppKit
import ChonkCore

struct SoftwareView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case uninstaller = "Uninstall"
        case updates = "Updates"
        case startup = "Startup"
        var id: String { rawValue }
    }

    let state: AppState
    @State private var activeTab: Tab = .uninstaller
    @State private var selectedAppID: String?
    @State private var appFilter: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(section: .installedApps) {
                if activeTab == .updates {
                    PrimaryButton(
                        title: state.isCheckingUpdates ? "Checking…" : "Check for updates",
                        disabled: state.isDeleting,
                        isBusy: state.isCheckingUpdates
                    ) {
                        state.checkSoftwareUpdates()
                    }
                } else {
                    SecondaryButton(
                        title: state.isScanningApps ? "Scanning…" : "Scan again",
                        icon: "arrow.clockwise",
                        isBusy: state.isScanningApps
                    ) {
                        state.runSoftwareScan()
                    }
                    .disabled(state.changingStartupItemID != nil)
                }
            }
            ChonkSegments(title: "Show", options: Tab.allCases, selection: $activeTab, label: { $0.rawValue })

            switch activeTab {
            case .uninstaller:
                uninstallerBody
            case .updates:
                updatesBody
            case .startup:
                startupBody
            }
        }
        .screenPadding()
        .padding(.bottom, 18)
        .onAppear {
            if state.installedApps.isEmpty && !state.isScanningApps {
                state.runSoftwareScan()
            }
        }
    }

    private var filteredApps: [InstalledAppInfo] {
        guard !appFilter.isEmpty else { return state.installedApps }
        let q = appFilter.lowercased()
        return state.installedApps.filter {
            $0.name.lowercased().contains(q) || $0.bundleIdentifier.lowercased().contains(q)
        }
    }

    private var uninstallerBody: some View {
        HStack(spacing: 16) {
            VStack(spacing: 10) {
                SearchField(prompt: "Search \(state.installedApps.count) apps", text: $appFilter)

                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredApps) { app in
                            let isSelected = (selectedAppID == app.id)
                            Button {
                                selectedAppID = app.id
                            } label: {
                                HStack(spacing: 10) {
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundlePath))
                                        .resizable()
                                        .frame(width: 30, height: 30)

                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(app.name)
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(ChonkTheme.textPrimary)
                                                .lineLimit(1)
                                            if app.isRunning {
                                                Circle().fill(ChonkTheme.positive).frame(width: 6, height: 6)
                                                    .accessibilityLabel("Running")
                                            }
                                        }
                                        Text("\(app.architecture.rawValue) · \(ChonkFormat.relativeAge(from: app.lastUsedDate))")
                                            .font(.system(size: 11))
                                            .foregroundStyle(ChonkTheme.textSecondary)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    Text(ChonkFormat.bytes(app.totalFootprintBytes))
                                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(isSelected ? ChonkTheme.accent : ChonkTheme.textSecondary)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(isSelected ? ChonkTheme.fill : Color.clear)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                    .padding(6)
                }
                .cardSurface(radius: 14)
            }
            .frame(width: 320)

            if let selectedID = selectedAppID,
               let app = state.installedApps.first(where: { $0.id == selectedID }) {
                VStack(alignment: .leading, spacing: 12) {
                    ChonkCard(fillsHeight: false) {
                        HStack(spacing: 14) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.bundlePath))
                                .resizable()
                                .frame(width: 48, height: 48)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(app.name)
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundStyle(ChonkTheme.textPrimary)
                                    Text("v\(app.version)")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(ChonkTheme.textSecondary)
                                }
                                Text(app.bundleIdentifier)
                                    .font(.system(size: 12))
                                    .foregroundStyle(ChonkTheme.textSecondary)
                                Text("Settings and app data start unselected, so nothing personal goes by accident.")
                                    .font(.system(size: 11))
                                    .foregroundStyle(ChonkTheme.textSecondary)
                            }
                            Spacer()

                            SecondaryButton(title: "Select app data") {
                                for item in app.associatedItems where item.kind != .groupContainer && !item.sharedWithOtherApps {
                                    state.associatedItemSelection(appID: app.id, itemID: item.id).wrappedValue = true
                                }
                            }

                            PrimaryButton(
                                title: uninstallTitle(app),
                                disabled: app.isSystemOrAppleApp || app.totalSelectedBytes == 0 || state.isDeleting,
                                isBusy: state.isUninstalling(app)
                            ) {
                                state.uninstallApp(app, permanent: false)
                            }
                        }
                    }

                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(app.associatedItems) { assoc in
                                ItemRow(
                                    title: assoc.kind.rawValue,
                                    detail: assoc.path.tildePath,
                                    sizeBytes: assoc.sizeBytes,
                                    isOn: state.associatedItemSelection(appID: app.id, itemID: assoc.id),
                                    disabled: app.isSystemOrAppleApp || assoc.sharedWithOtherApps
                                ) {
                                    if assoc.requiresAdministrator { AdministratorBadge() }
                                    if assoc.kind.isPersonalData { RiskTierBadge(tier: .optInPersonalOrHeavy) }
                                    if PathSafetyValidator.holdsDockerData(assoc.path) {
                                        Tag(text: "Holds all Docker volumes", color: ChonkTheme.warning)
                                    }
                                    if assoc.sharedWithOtherApps { Tag(text: "Shared with other apps", color: ChonkTheme.warning) }
                                } actions: {
                                    RevealButton(state: state, path: assoc.path)
                                }
                                .cardSurface()
                            }
                        }
                        .padding(.bottom, 10)
                    }
                }
            } else {
                BoxStageView(
                    art: state.isScanningApps ? .searching : .sealed,
                    title: state.isScanningApps ? "Checking apps…" : "Pick an app",
                    message: "See the app and every file it left on your Mac, then choose what goes."
                )
            }
        }
    }

    private func uninstallTitle(_ app: InstalledAppInfo) -> String {
        if state.isUninstalling(app) { return state.cleanupTitle }
        let size = ChonkFormat.bytes(app.totalSelectedBytes)
        return state.dryRunMode ? "Preview \(size)" : "Move \(size) to Trash"
    }

    private var updatesBody: some View {
        Group {
            if state.isCheckingUpdates || state.outdatedSoftware.isEmpty {
                BoxStageView(
                    art: state.isCheckingUpdates ? .searching : .sealed,
                    title: state.isCheckingUpdates ? "Checking for updates…" : "No updates listed",
                    message: "Chonk asks Homebrew and the Mac App Store which apps have a newer version."
                )
            } else {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(state.outdatedSoftware) { item in
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(ChonkTheme.textPrimary)
                                    Text("\(item.channel.rawValue) · \(item.currentVersion) → \(item.latestVersion)")
                                        .font(.system(size: 12))
                                        .foregroundStyle(ChonkTheme.textSecondary)
                                    Text(item.updateCommandPreview)
                                        .font(.system(size: 12))
                                        .foregroundStyle(ChonkTheme.textSecondary)
                                }
                                Spacer()
                                let isUpdating = state.isUpdating(item)
                                SecondaryButton(title: isUpdating ? "Updating…" : "Update", isBusy: isUpdating) {
                                    state.updateSoftware(item)
                                }
                                .disabled(state.isDeleting)
                            }
                            .padding(14)
                            .cardSurface(radius: 12)
                        }
                    }
                }
            }
        }
    }

    private var startupBody: some View {
        ScrollView {
            VStack(spacing: 8) {
                ForEach(state.startupItems) { item in
                    HStack(spacing: 12) {
                        Circle()
                            .fill(item.isLoaded ? ChonkTheme.positive : ChonkTheme.border)
                            .frame(width: 8, height: 8)
                            .accessibilityLabel(item.isLoaded ? "On" : "Off")

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(item.label)
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(ChonkTheme.textPrimary)
                                Tag(text: item.scope.rawValue)
                                if !item.ownerExists { Tag(text: "App is missing", color: ChonkTheme.warning) }
                            }
                            Text(item.plistPath.tildePath)
                                .font(.system(size: 12))
                                .foregroundStyle(ChonkTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        if item.scope == .userAgent {
                            SecondaryButton(
                                title: item.isLoaded ? "Disable" : "Enable",
                                isBusy: state.changingStartupItemID == item.id
                            ) {
                                state.toggleStartupItem(item)
                            }
                            .disabled(state.changingStartupItemID != nil || state.isScanningApps)
                        }
                        RevealButton(state: state, path: item.plistPath)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .cardSurface(radius: 12)
                }
            }
        }
    }
}
