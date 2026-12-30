import SwiftUI
import AppKit
import ChonkCore

struct HistoryView: View {
    let state: AppState
    @State private var filterText: String = ""

    private var filtered: [OperationLogEntry] {
        guard !filterText.isEmpty else { return state.historyEntries }
        let q = filterText.lowercased()
        return state.historyEntries.filter {
            $0.action.lowercased().contains(q) || $0.paths.contains(where: { $0.lowercased().contains(q) })
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(section: .history) {
                SecondaryButton(title: "Show log file", icon: "folder") {
                    state.revealInFinder(state.logger.logFileURL.path)
                }
                PrimaryButton(title: "Export…", disabled: filtered.isEmpty) { exportJSON() }
            }

            SearchField(prompt: "Search by action or path", text: $filterText)
                .frame(maxWidth: 320)

            ScrollView {
                VStack(spacing: 8) {
                    if filtered.isEmpty {
                        ChonkCard {
                            Text("Nothing here yet. Every cleanup and preview adds an entry.")
                                .font(.system(size: 13))
                                .foregroundStyle(ChonkTheme.textSecondary)
                                .frame(maxWidth: .infinity, minHeight: 140)
                        }
                    } else {
                        ForEach(filtered) { entry in
                            ChonkCard {
                                HStack {
                                    Text(entry.action)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(ChonkTheme.textPrimary)
                                    if entry.dryRun { Tag(text: "Dry run", color: ChonkTheme.warning) }
                                    Text(entry.mode)
                                        .font(.system(size: 12))
                                        .foregroundStyle(ChonkTheme.textSecondary)
                                    Spacer()
                                    Text("\(entry.itemCount) items · \(ChonkFormat.bytes(entry.bytesReclaimed))")
                                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(ChonkTheme.textPrimary)
                                    Text(entry.timestamp.formatted(date: .abbreviated, time: .standard))
                                        .font(.system(size: 11))
                                        .foregroundStyle(ChonkTheme.textSecondary)
                                }
                                if !entry.paths.isEmpty {
                                    Text(entry.paths.prefix(4).joined(separator: "\n"))
                                        .font(.system(size: 12))
                                        .foregroundStyle(ChonkTheme.textSecondary)
                                }
                                if entry.action != "optimize" && !entry.notes.isEmpty {
                                    let more = entry.notes.count > 4 ? "\n+\(entry.notes.count - 4) more" : ""
                                    Text(entry.notes.prefix(4).joined(separator: "\n") + more)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(ChonkTheme.warning)
                                }
                            }
                        }
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .screenPadding()
    }

    private func exportJSON() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "chonk-history.json"
        if panel.runModal() == .OK, let url = panel.url {
            let json = state.logger.exportJSON(entries: filtered)
            try? json.write(to: url, atomically: true, encoding: .utf8)
            state.postBanner("Exported history JSON to \(url.path)")
        }
    }
}

struct SettingsView: View {
    enum SettingsTab: String, CaseIterable, Identifiable {
        case general = "General"
        case whitelist = "Protected"
        case menuBar = "Menu bar"
        var id: String { rawValue }
    }

    @Bindable var state: AppState
    @State private var tab: SettingsTab = .general
    @State private var newRulePath: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(section: .settings) { EmptyView() }
            ChonkSegments(title: "Settings", options: SettingsTab.allCases, selection: $tab, label: { $0.rawValue })

            ScrollView {
                VStack(spacing: 14) { cards }
            }
        }
        .screenPadding()
    }

    @ViewBuilder
    private var cards: some View {
        switch tab {
        case .general:
            ChonkCard(title: "Cleaning", symbol: "shippingbox") {
                SettingToggle(
                    title: "Dry run",
                    detail: "Shows what each cleanup would do without changing any files.",
                    isOn: $state.dryRunMode
                )
                Divider().overlay(ChonkTheme.border)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("When cleaning")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(ChonkTheme.textPrimary)
                        Text("Trash keeps items until you empty it, so their space comes back later.")
                            .font(.system(size: 12))
                            .foregroundStyle(ChonkTheme.textSecondary)
                    }
                    Spacer()
                    ChonkSegments(
                        title: "When cleaning",
                        options: DeletionMode.allCases,
                        selection: $state.cleanDeletionMode,
                        label: { $0 == .moveToTrash ? "Move to Trash" : "Delete right away" }
                    )
                }
            }

            ChonkCard(title: "Appearance", symbol: "circle.lefthalf.filled") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Light or dark")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(ChonkTheme.textPrimary)
                        Text("System follows the setting of your Mac.")
                            .font(.system(size: 12))
                            .foregroundStyle(ChonkTheme.textSecondary)
                    }
                    Spacer()
                    ChonkSegments(
                        title: "Light or dark",
                        options: AppAppearance.allCases,
                        selection: $state.appearance,
                        label: { $0.rawValue }
                    )
                }
            }

        case .whitelist:
            ChonkCard(
                title: "Never touch these",
                symbol: "lock",
                trailingText: state.whitelistStore.fileURL.path.tildePath
            ) {
                Text("Chonk never removes these paths or a folder that holds one. Use * to match many. If this list can’t be read, Chonk stops and removes nothing.")
                    .font(.system(size: 12))
                    .foregroundStyle(ChonkTheme.textSecondary)

                HStack(spacing: 10) {
                    TextField("Add a path, such as ~/Library/Caches/KeepThis", text: $newRulePath)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .cardSurface(radius: 7)

                    PrimaryButton(
                        title: "Add",
                        disabled: newRulePath.trimmingCharacters(in: .whitespaces).isEmpty
                    ) {
                        state.addWhitelistRule(newRulePath)
                        newRulePath = ""
                    }
                }

                VStack(spacing: 6) {
                    ForEach(state.whitelistRules, id: \.self) { rule in
                        HStack {
                            Text(rule)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(ChonkTheme.textPrimary)
                            Spacer()
                            SecondaryButton(title: "Remove") {
                                state.removeWhitelistRule(rule)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

        case .menuBar:
            ChonkCard(title: "Menu bar", symbol: "menubar.rectangle") {
                SettingToggle(
                    title: "Show CPU and memory",
                    detail: "Adds both percentages next to the cat. This takes more room in the menu bar.",
                    isOn: $state.showMenuBarNumbers
                )
            }
        }
    }
}

private struct SettingToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(ChonkTheme.textPrimary)
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(ChonkTheme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .tint(ChonkTheme.accent)
    }
}
