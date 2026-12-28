import SwiftUI
import ChonkCore

struct CleanView: View {
    let state: AppState
    @State private var collapsed: Set<CleanCategoryKind> = []
    @State private var filter = ""

    var body: some View {
        CleanupScreen(
            state: state,
            group: .caches,
            intro: "Chonk looks for caches, logs and leftovers from apps you removed. Checking removes nothing.",
            scanningMessage: "Looking through caches, logs and leftovers from removed apps."
        ) {
            if state.scanState(.caches) == .done && !state.cleanCandidates.isEmpty {
                SearchField(prompt: "Filter caches", text: $filter)
                    .frame(maxWidth: 280)
            }
        } content: {
            ForEach(CleanCategoryKind.allCases) { category in
                let items = matchingItems(in: category)
                if !items.isEmpty { categoryCard(category, items: items) }
            }
            if !state.manageSeparatelyItems.isEmpty && filter.isEmpty {
                manageSeparatelyCard
            }
        }
    }

    private func matchingItems(in category: CleanCategoryKind) -> [CleanupCandidate] {
        state.cleanCandidates.filter { item in
            item.category == category && (filter.isEmpty
                || item.title.localizedCaseInsensitiveContains(filter)
                || item.path.localizedCaseInsensitiveContains(filter))
        }
    }

    private func categoryCard(_ category: CleanCategoryKind, items: [CleanupCandidate]) -> some View {
        let isExpanded = !collapsed.contains(category)
        let selectable = items.filter { $0.skipReason == nil }
        let selectedCount = items.filter(\.isSelected).count

        return VStack(spacing: 0) {
            HStack(spacing: 11) {
                ChonkGroupCheckbox(
                    label: "Select all in \(category.rawValue)",
                    items: selectable.map { state.selection(\.cleanCandidates, $0.id) }
                )
                Button {
                    if isExpanded { collapsed.insert(category) } else { collapsed.remove(category) }
                } label: {
                    HStack(spacing: 8) {
                        Text(category.rawValue)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(ChonkTheme.textPrimary)
                        Text("\(selectedCount) of \(items.count)")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(ChonkTheme.textSecondary)
                        Spacer()
                        Text(ChonkFormat.bytes(items.map(\.deletionEntry).withoutOverlaps().totalBytes))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(ChonkTheme.textPrimary)
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ChonkTheme.textSecondary)
                            .frame(width: 24)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isExpanded ? "Hides the items" : "Shows the items")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            if isExpanded {
                ForEach(items) { item in
                    Divider().overlay(ChonkTheme.border)
                    row(item)
                }
            }
        }
        .cardSurface(radius: 12)
    }

    private func row(_ item: CleanupCandidate) -> some View {
        ItemRow(
            title: item.title,
            detail: "\(item.path.tildePath) · \(ChonkFormat.relativeAge(from: item.lastModified))",
            sizeBytes: item.sizeBytes,
            isOn: state.selection(\.cleanCandidates, item.id),
            disabled: item.skipReason != nil
        ) {
            RiskTierBadge(tier: item.riskTier)
            if item.requiresAdministrator { AdministratorBadge() }
            if let skip = item.skipReason { Tag(text: skip, color: ChonkTheme.warning) }
        } actions: {
            Menu {
                Button("Show in Finder") { state.revealInFinder(item.path) }
                Button("Always keep this") {
                    state.addWhitelistRule(item.path)
                    state.selection(\.cleanCandidates, item.id).wrappedValue = false
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 24)
            .accessibilityLabel("More for \(item.title)")
        }
    }

    private var manageSeparatelyCard: some View {
        ChonkCard(title: "Not included", symbol: "externaldrive.badge.person.crop") {
            Text("Backups, virtual machines and local models can be hard to get back, so Chonk only lists them. Remove them in the app that made them.")
                .font(.system(size: 12))
                .foregroundStyle(ChonkTheme.textSecondary)

            ForEach(state.manageSeparatelyItems) { item in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(ChonkTheme.textPrimary)
                        Text(item.ownerHint)
                            .font(.system(size: 12))
                            .foregroundStyle(ChonkTheme.textSecondary)
                    }
                    Spacer()
                    Text(ChonkFormat.bytes(item.sizeBytes))
                        .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(ChonkTheme.textPrimary)
                    RevealButton(state: state, path: item.path)
                }
            }
        }
    }
}
