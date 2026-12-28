import SwiftUI
import ChonkCore

/// Lists what a cleanup left behind and why, with the actions that can still remove it.
struct DeletionReportSheet: View {
    let state: AppState
    let report: DeletionReport
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let needAdministrator = report.failures(.needsAdministrator)
        let permanentOnly = report.failures(.noSpace, .failed)
        let offersPermanent = !permanentOnly.isEmpty && report.result.deletionMode == .moveToTrash
        let failures = report.result.notableFailures

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(failures.count == 1 ? "1 item was not removed" : "\(failures.count) items were not removed")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(ChonkTheme.textPrimary)
                Text(report.result.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(ChonkTheme.textSecondary)
            }

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(failures) { failure in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text((failure.path as NSString).lastPathComponent)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(ChonkTheme.textPrimary)
                                Spacer()
                                Text(ChonkFormat.bytes(failure.item.expectedSizeBytes))
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(ChonkTheme.textSecondary)
                            }
                            Text(failure.reason)
                                .font(.system(size: 12))
                                .foregroundStyle(ChonkTheme.warning)
                            Text(failure.path.tildePath)
                                .font(.system(size: 12))
                                .foregroundStyle(ChonkTheme.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ChonkTheme.bgCard, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
            .frame(maxHeight: 300)

            if offersPermanent {
                Text("Deleting permanently skips the Trash, frees the space right away and can’t be undone.")
                    .font(.system(size: 12))
                    .foregroundStyle(ChonkTheme.textSecondary)
            }

            HStack(spacing: 10) {
                if !report.failures(.blockedBySystem).isEmpty {
                    Button("Open Privacy Settings") { state.openPrivacySettings() }
                }
                Spacer()
                Button("Done", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if offersPermanent {
                    Button("Delete \(permanentOnly.count) Permanently", role: .destructive) {
                        dismiss()
                        state.retryPermanently(report)
                    }
                }
                if !needAdministrator.isEmpty {
                    Button("Remove \(needAdministrator.count) as Administrator…") {
                        dismiss()
                        state.retryAsAdministrator(report)
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(22)
        .frame(width: 680)
        .background(ChonkTheme.bgCanvas)
    }
}
