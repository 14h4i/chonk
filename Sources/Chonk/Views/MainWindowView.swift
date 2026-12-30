import SwiftUI
import ChonkCore

public struct MainWindowView: View {
    @Bindable var state: AppState

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 190, ideal: 204, max: 260)
        } detail: {
            screen
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ChonkTheme.bgCanvas.ignoresSafeArea())
                .overlay(alignment: .bottom) { banner }
        }
        .frame(minWidth: 980, minHeight: 650)
        .onAppear { state.refreshDockerPresence() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            state.refreshDockerPresence()
        }
        .sheet(isPresented: $state.showDoctorSheet) {
            DoctorSheetView(state: state)
        }
        .sheet(item: $state.deletionReport) { report in
            DeletionReportSheet(state: state, report: report)
        }
        .alert(
            state.pendingConfirmation?.wording.title ?? "",
            isPresented: Binding(
                get: { state.pendingConfirmation != nil },
                set: { if !$0 { state.pendingConfirmation = nil } }
            ),
            presenting: state.pendingConfirmation
        ) { confirmation in
            Button(confirmation.wording.button, role: .destructive) { confirmation.proceed() }
            Button("Cancel", role: .cancel) {}
        } message: { confirmation in
            Text(confirmation.wording.message)
        }
    }

    @ViewBuilder
    private var screen: some View {
        switch state.selectedSection {
        case .overview: OverviewView(state: state)
        case .caches: CleanView(state: state)
        case .aiTools: AICareView(state: state)
        case .projects: PurgeView(state: state)
        case .installers: InstallersView(state: state)
        case .docker: DockerView(state: state)
        case .installedApps: SoftwareView(state: state)
        case .slimDown: SlimUniversalView(state: state)
        case .diskMap: AnalyzeView(state: state)
        case .monitor: StatusDashboardView(state: state)
        case .maintenance: OptimizeView(state: state)
        case .tools: UtilitiesView(state: state)
        case .history: HistoryView(state: state)
        case .settings: SettingsView(state: state)
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        List(selection: Binding<AppSection?>(
            get: { state.selectedSection },
            set: { if let section = $0 { state.selectedSection = section } }
        )) {
            ForEach(AppSection.sidebarGroups) { group in
                if let title = group.title {
                    Section(title) { rows(group.sections) }
                } else {
                    rows(group.sections)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .background(ChonkTheme.bgSidebar.ignoresSafeArea())
        .tint(ChonkTheme.accent)
        .safeAreaInset(edge: .bottom, spacing: 0) { sidebarFooter }
    }

    private func rows(_ sections: [AppSection]) -> some View {
        ForEach(sections.filter { $0 != .docker || state.hasDocker }) { section in
            Label(section.rawValue, systemImage: section.symbolName)
                .tag(section)
        }
    }

    private var sidebarFooter: some View {
        VStack(alignment: .leading, spacing: 7) {
            if state.dryRunMode {
                Button {
                    state.selectedSection = .settings
                } label: {
                    Tag(text: "Dry run", symbol: "eye", color: ChonkTheme.warning)
                }
                .buttonStyle(.plain)
                .help("Nothing is removed while dry run is on. Change it in Settings.")
            }
            if let disk = state.latestSnapshot?.disk {
                Text("\(ChonkFormat.bytes(disk.importantAvailableBytes)) free")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(ChonkTheme.textSecondary)
                ProgressView(value: min(100, max(0, disk.usedPercent)), total: 100)
                    .progressViewStyle(.linear)
                    .controlSize(.small)
                    .tint(ChonkTheme.accent)
                    .accessibilityLabel("Disk used")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: Banner

    @ViewBuilder
    private var banner: some View {
        if let message = state.statusBannerMessage {
            HStack(spacing: 10) {
                Text(message)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(ChonkTheme.textPrimary)
                    .lineLimit(2)
                Button {
                    state.statusBannerMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ChonkTheme.textSecondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss message")
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .cardSurface()
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .padding(.horizontal, 26)
            .padding(.bottom, 16)
        }
    }
}
