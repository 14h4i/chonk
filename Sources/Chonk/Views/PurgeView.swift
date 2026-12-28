import SwiftUI
import AppKit
import ChonkCore

struct PurgeView: View {
    let state: AppState
    @State private var filter = ""

    private var filteredItems: [PurgeArtifactCandidate] {
        guard !filter.isEmpty else { return state.purgeCandidates }
        return state.purgeCandidates.filter {
            $0.projectName.localizedCaseInsensitiveContains(filter)
                || $0.artifactName.localizedCaseInsensitiveContains(filter)
                || $0.artifactPath.localizedCaseInsensitiveContains(filter)
        }
    }

    var body: some View {
        CleanupScreen(
            state: state,
            group: .projects,
            intro: "Chonk looks for build folders such as node_modules, target and dist. Your source code stays.",
            scanningMessage: "Looking for node_modules, target, .build, dist and venv in \(state.purgeRoots.count) places."
        ) {
            if state.scanState(.projects) == .done && !state.purgeCandidates.isEmpty {
                SearchField(prompt: "Filter projects", text: $filter)
                    .frame(maxWidth: 240)
            }
            SecondaryButton(title: "Add folder…", icon: "folder.badge.plus") { addScanRoot() }
                .help("Looks in: \(state.purgeRoots.map(\.tildePath).joined(separator: ", "))")
            Text("Projects changed in the last 7 days start unselected.")
                .font(.system(size: 12))
                .foregroundStyle(ChonkTheme.textSecondary)
                .lineLimit(1)
        } content: {
            ForEach(filteredItems) { item in
                ItemRow(
                    title: "\(item.projectName) / \(item.artifactName)",
                    detail: "\(item.artifactPath.tildePath) · \(ChonkFormat.relativeAge(from: item.lastActivityDate))",
                    sizeBytes: item.sizeBytes,
                    isOn: state.selection(\.purgeCandidates, item.id)
                ) {
                    Tag(text: item.ecosystem)
                    if item.requiresAdministrator { AdministratorBadge() }
                    if item.recentlyActiveUnder7Days { Tag(text: "Recent", color: ChonkTheme.warning) }
                } actions: {
                    RevealButton(state: state, path: item.artifactPath)
                }
                .cardSurface()
            }
        }
    }

    private func addScanRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Add Folder"
        if panel.runModal() == .OK, let url = panel.url, !state.purgeRoots.contains(url.path) {
            state.purgeRoots.append(url.path)
            state.runScan(.projects)
        }
    }
}
