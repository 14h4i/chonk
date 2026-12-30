import SwiftUI
import ChonkCore

/// What Docker Desktop holds. Everything except the build cache starts unselected, and volumes are only listed.
struct DockerView: View {
    private enum Group { case images, containers, volumes }

    let state: AppState
    @State private var expanded: Set<Group> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: AppSection.docker.symbolName)
                    .font(.system(size: 26))
                    .foregroundStyle(ChonkTheme.accent)
                    .frame(width: 40)
                    .accessibilityHidden(true)
                header
            }
            if let bytes = state.dockerDiskBytes {
                Text("Docker Desktop on this Mac · uses \(ChonkFormat.bytes(bytes)) of your disk")
                    .font(.system(size: 12.5).monospacedDigit())
                    .foregroundStyle(ChonkTheme.textSecondary)
            }
            stageOrContent
        }
        .screenPadding()
    }

    private var hasItems: Bool {
        state.dockerCacheBytes > 0 || !state.dockerImages.isEmpty || !state.dockerContainers.isEmpty
    }

    // MARK: Header

    private var header: some View {
        let isDone = state.dockerScan == .done
        let selected = state.selectedDockerItems
        let size = ChonkFormat.bytes(state.selectedDockerBytes)
        let verb = state.dryRunMode ? "Preview" : "Clean"

        return ScreenHeader(title: AppSection.docker.rawValue, subtitle: isDone ? summary(size) : AppSection.docker.subtitle) {
            if isDone {
                SecondaryButton(title: "Scan again", icon: "arrow.clockwise") { state.runDockerScan() }
                    .disabled(state.isDeleting)
                if hasItems {
                    PrimaryButton(
                        title: state.isDeleting ? state.cleanupTitle : (selected.isEmpty ? verb : "\(verb) \(size)"),
                        disabled: selected.isEmpty,
                        isBusy: state.isDeleting
                    ) {
                        state.cleanDocker()
                    }
                }
            }
        }
    }

    private func summary(_ size: String) -> String {
        guard hasItems else { return "Nothing to clean" }
        let hasImage = state.dockerImages.contains(where: \.isSelected)
        let promise = state.dryRunMode ? "Dry run is on, so nothing is removed." : "Docker deletes right away, without Trash."
        guard !state.selectedDockerItems.isEmpty else { return "Nothing selected. \(promise)" }
        return "\(hasImage ? "At least " : "")\(size) selected. \(promise)"
    }

    // MARK: Stages

    @ViewBuilder
    private var stageOrContent: some View {
        switch state.dockerScan {
        case .notScanned:
            BoxStageView(
                art: .sealed, title: "Not checked yet",
                message: "Chonk asks Docker Desktop what it holds. Checking removes nothing.", actionTitle: "Scan"
            ) { state.runDockerScan() }
        case .scanning:
            BoxStageView(art: .searching, title: "Checking the box…", message: "Asking Docker what it holds.")
        case .failed(.notRunning) where state.hasDockerApp:
            BoxStageView(
                art: .sealed, title: "Docker isn’t running",
                message: "Open Docker and wait until it is ready, then scan again.", actionTitle: "Open Docker"
            ) {
                state.openDockerApp()
            } extras: {
                SecondaryButton(title: "Scan again", icon: "arrow.clockwise") { state.runDockerScan() }
            }
        case .failed(.notRunning):
            dockerIsGone
        case .failed(let error):
            BoxStageView(art: .sealed, title: "Couldn’t check", message: error.localizedDescription, actionTitle: "Try again") {
                state.runDockerScan()
            }
        case .done:
            if hasItems || !state.dockerVolumes.isEmpty || !leftBehind.isEmpty {
                ScrollView {
                    VStack(spacing: 10) { cards }
                        .padding(.bottom, 28)
                }
            } else {
                BoxStageView(art: .sealed, title: "Nothing here", message: "There is nothing to clean in Docker.", actionTitle: "Scan again") {
                    state.runDockerScan()
                }
            }
        }
    }

    @ViewBuilder
    private var dockerIsGone: some View {
        if state.dockerDiskBytes != nil {
            BoxStageView(
                art: .sealed, title: "Docker is gone, its data isn’t",
                message: "Docker Desktop is not installed, but its images, containers and volumes are still on this Mac. If you don’t need them, delete the file in Finder.",
                actionTitle: "Show in Finder"
            ) { state.revealInFinder(DockerDesktop.diskImagePath()) }
        } else {
            BoxStageView(
                art: .sealed, title: "No Docker Desktop",
                message: "Chonk only works with Docker Desktop on this Mac.", actionTitle: "Scan again"
            ) { state.runDockerScan() }
        }
    }

    // MARK: Cards

    private var leftBehind: [DockerCleanResult.Skipped] { state.dockerResult?.skipped ?? [] }

    @ViewBuilder
    private var cards: some View {
        if !leftBehind.isEmpty { leftBehindCard }
        if state.dockerCacheBytes > 0 {
            ItemRow(
                title: "Build cache",
                detail: "Docker makes it again. Your next builds take longer.",
                sizeBytes: state.dockerCacheBytes,
                isOn: Binding(get: { state.cleansDockerCache }, set: { state.cleansDockerCache = $0 }),
                tags: {}, actions: { rowEnd }
            )
            .padding(.vertical, 3)
            .cardSurface(radius: 12)
        }
        if !state.dockerImages.isEmpty { imagesCard }
        if !state.dockerContainers.isEmpty { containersCard }
        if !state.dockerVolumes.isEmpty { volumesCard }
    }

    private var imagesCard: some View {
        let images = state.dockerImages
        return card(
            .images, title: "Unused images", count: "\(images.filter(\.isSelected).count) of \(images.count)",
            note: "No container uses them, not even a stopped one.",
            size: "at least \(ChonkFormat.bytes(images.reduce(0) { $0 + $1.ownBytes }))",
            checkboxes: images.map { state.selection(\.dockerImages, $0.id) }
        ) {
            ForEach(images) { image in
                Divider().overlay(ChonkTheme.border)
                ItemRow(
                    title: image.title, detail: detail(image), sizeBytes: image.ownBytes,
                    isOn: state.selection(\.dockerImages, image.id)
                ) {
                    switch image.origin {
                    case .registry: Tag(text: "Can download again")
                    case .builtHere: Tag(text: "Built here", color: ChonkTheme.warning)
                    case .unknown: Tag(text: "May be built here", color: ChonkTheme.warning)
                    }
                } actions: { rowEnd }
            }
        }
    }

    private func detail(_ image: DockerImage) -> String {
        var parts = [ChonkFormat.relativeAge(from: image.createdAt)]
        if image.tags.count > 1 { parts.append("also \(image.tags.dropFirst().joined(separator: ", "))") }
        if image.sharedBytes > 0 { parts.append("shares \(ChonkFormat.bytes(image.sharedBytes)) with other images") }
        return parts.joined(separator: " · ")
    }

    private var containersCard: some View {
        let containers = state.dockerContainers
        return card(
            .containers, title: "Stopped containers", count: "\(containers.filter(\.isSelected).count) of \(containers.count)",
            note: "Files saved only inside a container go with it.",
            size: ChonkFormat.bytes(containers.reduce(0) { $0 + $1.sizeBytes }),
            checkboxes: containers.map { state.selection(\.dockerContainers, $0.id) }
        ) {
            ForEach(containers) { container in
                Divider().overlay(ChonkTheme.border)
                ItemRow(
                    title: container.name,
                    detail: "From \(container.imageName) · \(ChonkFormat.relativeAge(from: container.createdAt))",
                    sizeBytes: container.sizeBytes,
                    isOn: state.selection(\.dockerContainers, container.id),
                    tags: {}, actions: { rowEnd }
                )
            }
        }
    }

    private var volumesCard: some View {
        let volumes = state.dockerVolumes
        return card(
            .volumes, title: "Volumes", count: "\(volumes.filter { !$0.isInUse }.count) of \(volumes.count) not in use",
            note: "They can hold databases, so Chonk only lists them. Remove them in Docker.",
            size: ChonkFormat.bytes(volumes.reduce(0) { $0 + ($1.sizeBytes ?? 0) }), checkboxes: nil
        ) {
            ForEach(volumes) { volume in
                Divider().overlay(ChonkTheme.border)
                HStack(spacing: 11) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(volume.title)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(ChonkTheme.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(volume.name)
                        Text(volume.isInUse ? "In use" : "No container uses it")
                            .font(.system(size: 12))
                            .foregroundStyle(ChonkTheme.textSecondary)
                    }
                    Spacer(minLength: 8)
                    Text(volume.sizeBytes.map(ChonkFormat.bytes) ?? "Size unknown")
                        .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(ChonkTheme.textPrimary)
                    rowEnd
                }
                .padding(.leading, 41)
                .padding(.trailing, 14)
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Keeps the sizes in line with the ones next to a chevron.
    private var rowEnd: some View { Color.clear.frame(width: 21, height: 1) }

    /// `checkboxes` is nil for a group that is only listed.
    private func card<Rows: View>(
        _ group: Group, title: String, count: String, note: String, size: String, checkboxes: [Binding<Bool>]?,
        @ViewBuilder rows: () -> Rows
    ) -> some View {
        let isExpanded = expanded.contains(group)
        return VStack(spacing: 0) {
            HStack(spacing: 11) {
                if let checkboxes {
                    ChonkGroupCheckbox(label: "Select all \(title.lowercased())", items: checkboxes)
                } else {
                    Image(systemName: "lock")
                        .font(.system(size: 12))
                        .foregroundStyle(ChonkTheme.textSecondary)
                        .frame(width: 16)
                        .accessibilityLabel("Listed only")
                }
                Button {
                    if isExpanded { expanded.remove(group) } else { expanded.insert(group) }
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(title)
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .foregroundStyle(ChonkTheme.textPrimary)
                                Text(count)
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(ChonkTheme.textSecondary)
                            }
                            Text(note)
                                .font(.system(size: 12))
                                .foregroundStyle(ChonkTheme.textSecondary)
                        }
                        Spacer()
                        Text(size)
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

            if isExpanded { rows() }
        }
        .cardSurface(radius: 12)
    }

    private var leftBehindCard: some View {
        ChonkCard(title: state.dockerResult?.dryRun == true ? "Would be kept" : "Not removed", symbol: "exclamationmark.triangle") {
            ForEach(leftBehind) { item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ChonkTheme.textPrimary)
                    Text(item.reason)
                        .font(.system(size: 12))
                        .foregroundStyle(ChonkTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
