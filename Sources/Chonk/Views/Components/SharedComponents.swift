import SwiftUI
import Charts
import AppKit
import ChonkCore

// MARK: - Surfaces

extension View {
    /// The card background every list row and panel sits on.
    func cardSurface(radius: CGFloat = 10) -> some View {
        background(ChonkTheme.bgCard, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(ChonkTheme.border, lineWidth: 1)
            )
    }

    /// Margins shared by every screen.
    func screenPadding() -> some View {
        padding(.horizontal, 26).padding(.top, 22)
    }
}

struct ChonkCard<Content: View>: View {
    var title: String?
    var symbol: String?
    var trailingText: String?
    /// Off where a scrolling list below needs the room.
    var fillsHeight = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 8) {
                    if let symbol {
                        Image(systemName: symbol)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ChonkTheme.textSecondary)
                            .frame(width: 18, height: 18)
                            .accessibilityHidden(true)
                    }
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(ChonkTheme.textPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if let trailingText {
                        Text(trailingText)
                            .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(ChonkTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
        .cardSurface(radius: 12)
    }
}

/// Cards side by side, all as tall as the tallest one.
struct CardRow<Cards: View>: View {
    @ViewBuilder let cards: () -> Cards

    var body: some View {
        HStack(alignment: .top, spacing: 14) { cards() }
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct ScreenHeader<Actions: View>: View {
    let title: String
    let subtitle: String
    var coat: CatCoat?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if let coat {
                CatHead(coat: coat)
                    .frame(width: 46, height: 42)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(ChonkTheme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12.5).monospacedDigit())
                    .foregroundStyle(ChonkTheme.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 12)
            HStack(spacing: 10) { actions() }
                .fixedSize()
        }
    }
}

extension ScreenHeader {
    init(section: AppSection, @ViewBuilder actions: @escaping () -> Actions) {
        self.init(title: section.rawValue, subtitle: section.subtitle, actions: actions)
    }
}

// MARK: - Controls

/// A native checkbox, so keyboard focus and VoiceOver work. `label` is read aloud, not shown.
struct ChonkCheckbox: View {
    let label: String
    @Binding var isOn: Bool
    var disabled = false

    var body: some View {
        Toggle(label, isOn: $isOn)
            .toggleStyle(.checkbox)
            .labelsHidden()
            .tint(ChonkTheme.accent)
            .disabled(disabled)
    }
}

/// Selects a whole group and shows a dash while only part of it is selected.
struct ChonkGroupCheckbox: View {
    let label: String
    let items: [Binding<Bool>]

    var body: some View {
        Toggle(label, sources: items, isOn: \.self)
            .toggleStyle(.checkbox)
            .labelsHidden()
            .tint(ChonkTheme.accent)
            .disabled(items.isEmpty)
    }
}

/// The one main action of a screen.
struct PrimaryButton: View {
    let title: String
    var icon: String?
    var disabled = false
    /// Shows a spinner and ignores clicks until the work is done.
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ButtonLabel(title: title, icon: icon, isBusy: isBusy)
        }
        .buttonStyle(PrimaryButtonStyle(isBusy: isBusy))
        .disabled(disabled || isBusy)
    }
}

struct SecondaryButton: View {
    let title: String
    var icon: String?
    var isActive = false
    /// Shows a spinner and ignores clicks until the work is done.
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ButtonLabel(title: title, icon: icon, isBusy: isBusy)
        }
        .buttonStyle(SecondaryButtonStyle(isActive: isActive, isBusy: isBusy))
        .disabled(isBusy)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// Takes the color of the text next to it. The system one is too faint on the accent color.
/// Like the system one it only fades and never moves, so it keeps going with Reduce Motion on.
/// Drawn by hand, because the symbol for it only exists since macOS 15.
struct Spinner: View {
    private let rays = 8

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let lit = Int(context.date.timeIntervalSinceReferenceDate * 10) % rays
            ZStack {
                ForEach(0..<rays, id: \.self) { ray in
                    let age = (lit - ray + rays) % rays
                    Capsule()
                        .frame(width: 1.6, height: 4)
                        .offset(y: -4.5)
                        .rotationEffect(.degrees(Double(ray) / Double(rays) * 360))
                        .opacity(1 - Double(age) * 0.1)
                }
            }
        }
        .frame(width: 13, height: 13)
        .accessibilityHidden(true)
    }
}

private struct ButtonLabel: View {
    let title: String
    let icon: String?
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 6) {
            if isBusy {
                Spinner()
            } else if let icon {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .accessibilityHidden(true)
            }
            Text(title)
                .lineLimit(1)
        }
    }
}

private struct PrimaryButtonStyle: ButtonStyle {
    let isBusy: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13.5, weight: .semibold).monospacedDigit())
            .foregroundStyle(ChonkTheme.onAccent)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(ChonkTheme.accent, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : (isBusy ? 0.8 : 0.45))
            .contentShape(Rectangle())
    }
}

private struct SecondaryButtonStyle: ButtonStyle {
    let isActive: Bool
    let isBusy: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(isActive ? ChonkTheme.accent : ChonkTheme.textPrimary)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                isActive || isHovered || configuration.isPressed ? ChonkTheme.fill : ChonkTheme.bgCard,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(isActive ? ChonkTheme.accent : ChonkTheme.border, lineWidth: 1)
            )
            .opacity(isEnabled || isBusy ? 1 : 0.5)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

struct ChonkSegments<Option: Identifiable & Hashable>: View {
    let title: String
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(options) { Text(label($0)).tag($0) }
        }
        .pickerStyle(.segmented)
        .tint(ChonkTheme.accent)
        .labelsHidden()
        .fixedSize()
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(ChonkTheme.textSecondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .cardSurface(radius: 7)
    }
}

// MARK: - Tags

struct Tag: View {
    let text: String
    var symbol: String?
    var color: Color = ChonkTheme.textSecondary

    var body: some View {
        HStack(spacing: 3) {
            if let symbol {
                Image(systemName: symbol).accessibilityHidden(true)
            }
            Text(text)
        }
        .font(.system(size: 11, weight: .medium))
        .lineLimit(1)
        .fixedSize()
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(color.opacity(0.55), lineWidth: 1))
    }
}

struct RiskTierBadge: View {
    let tier: RiskTier

    var body: some View {
        Tag(text: tier.rawValue, color: tier == .safeRegenerable ? ChonkTheme.textSecondary : ChonkTheme.warning)
    }
}

/// Marks rows that macOS only lets an administrator remove.
struct AdministratorBadge: View {
    var body: some View {
        Tag(text: "Admin", symbol: "lock.fill", color: ChonkTheme.warning)
            .help("Owned by the system or another user. Removing it asks for an administrator password.")
    }
}

struct HealthScorePill: View {
    let score: Int

    var body: some View {
        let color = score >= 85 ? ChonkTheme.positive : (score >= 65 ? ChonkTheme.warning : ChonkTheme.danger)
        Tag(text: "Health \(score)", symbol: "heart.fill", color: color)
    }
}

// MARK: - Clean-up lists

/// The frame shared by Caches, AI tools, Projects and Installers: cat, selected size, one primary button.
struct CleanupScreen<Filters: View, Content: View>: View {
    let state: AppState
    let group: CleanupGroup
    let intro: String
    let scanningMessage: String
    @ViewBuilder let filters: () -> Filters
    @ViewBuilder let content: () -> Content

    var body: some View {
        let selectedBytes = state.selectedEntries(in: group).totalBytes
        let size = ChonkFormat.bytes(selectedBytes)
        let hasItems = state.scanState(group) == .done && state.foundCount(in: group) > 0

        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(title: group.section.rawValue, subtitle: hasItems ? selectionSummary(size) : group.section.subtitle, coat: group.coat) {
                if hasItems {
                    SecondaryButton(title: "Scan again", icon: "arrow.clockwise") { state.runScan(group) }
                        .disabled(state.isDeleting)
                    PrimaryButton(
                        title: state.isDeleting ? state.cleanupTitle : (state.dryRunMode ? "Preview \(size)" : "Clean \(size)"),
                        disabled: selectedBytes == 0,
                        isBusy: state.isDeleting
                    ) {
                        state.clean(group)
                    }
                }
            }
            HStack(spacing: 10) {
                filters()
                Spacer(minLength: 0)
            }
            stageOrContent
        }
        .screenPadding()
    }

    @ViewBuilder
    private var stageOrContent: some View {
        switch state.scanState(group) {
        case .notScanned:
            BoxStageView(art: .sealed, title: "Not checked yet", message: intro, actionTitle: "Scan") { state.runScan(group) }
        case .scanning:
            BoxStageView(art: .searching, title: "Checking the box…", message: scanningMessage)
        case .failed(let reason):
            BoxStageView(art: .sealed, title: "Couldn’t check", message: reason, actionTitle: "Try again") { state.runScan(group) }
        case .done:
            if state.foundCount(in: group) == 0 {
                BoxStageView(
                    art: .nothingLeft(group.coat),
                    title: "Nothing here",
                    message: "There is nothing to clean in \(group.section.rawValue).",
                    actionTitle: "Scan again"
                ) {
                    state.runScan(group)
                }
            } else {
                ScrollView {
                    VStack(spacing: 10) { content() }
                        .padding(.bottom, 28)
                }
            }
        }
    }

    private func selectionSummary(_ size: String) -> String {
        if state.dryRunMode { return "\(size) selected. Dry run is on, so nothing is removed." }
        return "\(size) selected. \(state.cleanDeletionMode == .moveToTrash ? "Goes to Trash first." : "Deleted right away, without Trash.")"
    }
}

/// One deletable item: checkbox, name, where it is and how big it is.
struct ItemRow<Tags: View, Actions: View>: View {
    let title: String
    let detail: String
    let sizeBytes: UInt64
    @Binding var isOn: Bool
    var disabled = false
    @ViewBuilder let tags: () -> Tags
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 11) {
            ChonkCheckbox(label: "\(title), \(ChonkFormat.bytes(sizeBytes))", isOn: $isOn, disabled: disabled)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ChonkTheme.textPrimary)
                        .lineLimit(1)
                    tags()
                }
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(ChonkTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(detail)
            }
            Spacer(minLength: 8)
            Text(ChonkFormat.bytes(sizeBytes))
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .foregroundStyle(ChonkTheme.textPrimary)
                .accessibilityHidden(true)
            actions()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

struct RevealButton: View {
    let state: AppState
    let path: String

    var body: some View {
        Button {
            state.revealInFinder(path)
        } label: {
            Image(systemName: "folder")
                .font(.system(size: 12))
                .foregroundStyle(ChonkTheme.textSecondary)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show in Finder")
        .accessibilityLabel("Show \((path as NSString).lastPathComponent) in Finder")
    }
}

extension String {
    /// A path the way people write it, with "~" for the home folder.
    var tildePath: String { (self as NSString).abbreviatingWithTildeInPath }
}

// MARK: - Charts

struct SparklineChartView: View {
    let values: [Double]
    var color: Color = ChonkTheme.accent
    var fixedMaxY: Double?

    var body: some View {
        let points = values.enumerated().map { SparklinePoint(id: $0.offset, value: $0.element) }
        let maxY = fixedMaxY ?? max(1.0, (values.max() ?? 1.0) * 1.18)

        Chart(points) { point in
            AreaMark(x: .value("Tick", point.id), y: .value("Value", point.value))
                .interpolationMethod(.monotone)
                .foregroundStyle(color.opacity(0.16))
            LineMark(x: .value("Tick", point.id), y: .value("Value", point.value))
                .interpolationMethod(.monotone)
                .foregroundStyle(color)
                .lineStyle(StrokeStyle(lineWidth: 1.7))
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: 0...maxY)
        .frame(height: 48)
        .accessibilityHidden(true)
    }
}

// MARK: - Doctor

struct DoctorSheetView: View {
    let state: AppState
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Doctor")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(ChonkTheme.textPrimary)
                    Text("Checks permissions, memory, disk space, battery and the history log. Changes nothing.")
                        .font(.system(size: 12))
                        .foregroundStyle(ChonkTheme.textSecondary)
                }
                Spacer()
                SecondaryButton(title: "Copy report", icon: "doc.on.doc") {
                    let report = state.doctorChecks
                        .map { "[\($0.passed ? "OK" : "WARN")] \($0.title): \($0.summary)" }
                        .joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(report, forType: .string)
                    state.postBanner("Report copied.")
                }
                PrimaryButton(title: "Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }

            VStack(spacing: 8) {
                ForEach(state.doctorChecks) { check in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: check.passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(check.passed ? ChonkTheme.positive : ChonkTheme.warning)
                            .font(.system(size: 15))
                            .padding(.top, 2)
                            .accessibilityLabel(check.passed ? "OK" : "Needs attention")

                        VStack(alignment: .leading, spacing: 2) {
                            Text(check.title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(ChonkTheme.textPrimary)
                            Text(check.summary)
                                .font(.system(size: 12))
                                .foregroundStyle(ChonkTheme.textSecondary)
                            if let hint = check.actionHint {
                                Text(hint)
                                    .font(.system(size: 12))
                                    .foregroundStyle(ChonkTheme.accent)
                            }
                        }
                        Spacer()
                    }
                    .padding(12)
                    .cardSurface()
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(22)
        .frame(width: 560)
        .background(ChonkTheme.bgCanvas)
    }
}
