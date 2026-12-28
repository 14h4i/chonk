import SwiftUI
import ChonkCore

struct AICareView: View {
    @Bindable var state: AppState

    var body: some View {
        CleanupScreen(
            state: state,
            group: .aiTools,
            intro: "Chonk looks for caches, old versions and models from AI tools. Memories, skills and plans are never touched.",
            scanningMessage: "Looking through Claude Code, Codex, Cursor, OpenCode and local models."
        ) {
            Text("Old sessions")
                .font(.system(size: 12.5))
                .foregroundStyle(ChonkTheme.textSecondary)
            ChonkSegments(
                title: "List old sessions",
                options: AIRetentionWindow.allCases,
                selection: $state.aiRetentionWindow,
                label: { $0 == .doNotList ? "Don’t list" : "\($0.rawValue)+ days" }
            )
            .disabled(state.scanState(.aiTools) == .scanning)
            .onChange(of: state.aiRetentionWindow) {
                if state.scanState(.aiTools) != .notScanned { state.runScan(.aiTools) }
            }
            Text("Last 24 hours always kept")
                .font(.system(size: 12))
                .foregroundStyle(ChonkTheme.textSecondary)
                .lineLimit(1)
        } content: {
            ForEach(AICareGroupKind.allCases) { group in
                let items = state.aiCareItems.filter { $0.group == group }
                if !items.isEmpty { groupCard(group, items: items) }
            }
        }
    }

    private func groupCard(_ group: AICareGroupKind, items: [AICareItem]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                ChonkGroupCheckbox(
                    label: "Select all in \(group.rawValue)",
                    items: items.map { state.selection(\.aiCareItems, $0.id) }
                )
                Text(group.rawValue)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(ChonkTheme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text(ChonkFormat.bytes(items.reduce(0) { $0 + $1.sizeBytes }))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(ChonkTheme.textPrimary)
                Color.clear.frame(width: 24, height: 1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            ForEach(items) { item in
                Divider().overlay(ChonkTheme.border)
                ItemRow(
                    title: item.title,
                    detail: "\(item.restoreNote) · \(ChonkFormat.relativeAge(from: item.lastModified))",
                    sizeBytes: item.sizeBytes,
                    isOn: state.selection(\.aiCareItems, item.id)
                ) {
                    RiskTierBadge(tier: item.riskTier)
                } actions: {
                    RevealButton(state: state, path: item.path)
                }
            }
        }
        .cardSurface(radius: 12)
    }
}
