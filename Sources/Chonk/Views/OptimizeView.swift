import SwiftUI
import ChonkCore

struct OptimizeView: View {
    let state: AppState

    var body: some View {
        let selectedCount = state.optimizeTasks.filter(\.isSelected).count
        let diagnosis = OptimizeService(logger: state.logger).diagnosePerformance(snapshot: state.latestSnapshot)
        let tasks = "\(selectedCount) \(selectedCount == 1 ? "task" : "tasks")"

        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(section: .maintenance) {
                SecondaryButton(title: "Run Doctor", icon: "stethoscope") { state.openDoctor() }
                PrimaryButton(
                    title: state.isRunningOptimize
                        ? AppState.workTitle("Running", state.runningCleanup?.step)
                        : (state.dryRunMode ? "Preview \(tasks)" : "Run \(tasks)"),
                    disabled: selectedCount == 0 || state.isDeleting,
                    isBusy: state.isRunningOptimize
                ) {
                    state.runSelectedOptimizations()
                }
            }

            ScrollView {
                VStack(spacing: 10) {
                    ChonkCard(title: "How your Mac is doing", symbol: "stethoscope") {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(diagnosis, id: \.self) { line in
                                Text(line)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(ChonkTheme.textPrimary)
                            }
                        }
                    }
                    ForEach(state.optimizeTasks) { task in
                        row(task)
                    }
                }
                .padding(.bottom, 28)
            }
        }
        .screenPadding()
    }

    private func row(_ task: OptimizeTaskItem) -> some View {
        HStack(spacing: 11) {
            ChonkCheckbox(label: task.title, isOn: state.selection(\.optimizeTasks, task.id))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(task.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ChonkTheme.textPrimary)
                    Tag(text: task.category)
                    if task.requiresAdmin { AdministratorTaskTag() }
                }
                Text(task.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(ChonkTheme.textSecondary)
                if let note = task.statusNote {
                    Text(note)
                        .font(.system(size: 12))
                        .foregroundStyle(color(for: task.status))
                }
            }
            Spacer(minLength: 8)
            if task.status != .ready {
                Text(task.status.rawValue)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(color(for: task.status))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .cardSurface()
    }

    private func color(for status: OptimizeTaskStatus) -> Color {
        switch status {
        case .ready: return ChonkTheme.textSecondary
        case .completed: return ChonkTheme.positive
        case .skipped: return ChonkTheme.warning
        case .failed: return ChonkTheme.danger
        }
    }
}

private struct AdministratorTaskTag: View {
    var body: some View {
        Tag(text: "Admin", symbol: "lock.fill", color: ChonkTheme.warning)
            .help("Asks for Touch ID or an administrator password.")
    }
}
