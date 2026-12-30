import SwiftUI
import AppKit
import ChonkCore

struct AnalyzeView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case treemap = "Map"
        case largestFiles = "Largest files"
        var id: String { rawValue }
    }

    let state: AppState
    @State private var viewMode: Mode = .treemap
    @State private var hoveredNode: DiskEntryNode?

    /// Tile colours stay the same in light and dark, with white labels on top.
    private static let mapPalette: [Color] = [
        Color(red: 0.21, green: 0.46, blue: 0.75),
        Color(red: 0.16, green: 0.50, blue: 0.49),
        Color(red: 0.42, green: 0.36, blue: 0.72),
        Color(red: 0.64, green: 0.40, blue: 0.20),
        Color(red: 0.22, green: 0.48, blue: 0.62),
        Color(red: 0.62, green: 0.34, blue: 0.52),
        Color(red: 0.30, green: 0.50, blue: 0.35),
        Color(red: 0.67, green: 0.38, blue: 0.32)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(section: .diskMap) {
                if let node = state.currentDiskNode, !state.isScanningDisk {
                    SecondaryButton(title: "Choose folder…", icon: "folder") { chooseCustomFolder() }
                    SecondaryButton(title: "Scan again", icon: "arrow.clockwise") {
                        state.openAnalyzeLocation(node.path, pushBreadcrumb: true)
                    }
                }
            }
            if state.isScanningDisk {
                BoxStageView(art: .searching, title: "Measuring…", message: "Adding up the space each folder really uses on disk.")
            } else if let node = state.currentDiskNode {
                results(node)
            } else {
                BoxStageView(
                    art: .sealed,
                    title: "What takes up space?",
                    message: "Chonk measures a folder and draws it as a map. Nothing is removed.",
                    actionTitle: "Scan home folder"
                ) {
                    state.openAnalyzeLocation(FileManager.default.homeDirectoryForCurrentUser.path, pushBreadcrumb: false)
                } extras: {
                    HStack(spacing: 8) {
                        ForEach(state.analyzeTargets.prefix(4)) { target in
                            SecondaryButton(title: target.title, icon: target.symbolName) {
                                state.openAnalyzeLocation(target.path, pushBreadcrumb: false)
                            }
                        }
                        SecondaryButton(title: "Choose folder…", icon: "folder.badge.plus") { chooseCustomFolder() }
                    }
                }
            }
        }
        .screenPadding()
        .padding(.bottom, 18)
    }

    @ViewBuilder
    private func results(_ node: DiskEntryNode) -> some View {
        HStack(spacing: 10) {
            breadcrumbPills
            Spacer()
            ChonkSegments(
                title: "Show",
                options: Mode.allCases,
                selection: $viewMode,
                label: { $0 == .largestFiles ? "Largest files (\(state.largestFiles.count))" : $0.rawValue }
            )
        }

        if viewMode == .treemap {
            inspector(node)
            HStack(spacing: 14) {
                leftDirectoryColumn(node: node)
                    .frame(width: 280)
                treemapCanvas(node: node)
            }
        } else {
            largestFilesSurface
        }
    }

    /// Keeps its height while the pointer moves, so the map below never jumps.
    private func inspector(_ node: DiskEntryNode) -> some View {
        HStack(spacing: 10) {
            if state.runningCleanup?.operation == AppState.analyzeTrashOperation {
                Spinner().foregroundStyle(ChonkTheme.textSecondary)
                Text("Moving to Trash…")
                    .font(.system(size: 12))
                    .foregroundStyle(ChonkTheme.textSecondary)
            } else if let hovered = hoveredNode {
                Image(systemName: hovered.isDirectory ? "folder.fill" : "doc.fill")
                    .foregroundStyle(ChonkTheme.textSecondary)
                    .font(.system(size: 12))
                Text(hovered.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ChonkTheme.textPrimary)
                    .lineLimit(1)
                Text("\(ChonkFormat.bytes(hovered.sizeBytes)) · \(hovered.itemCount) items")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(ChonkTheme.textSecondary)
            } else {
                Text("Click a folder to open it. Right-click for more.")
                    .font(.system(size: 12))
                    .foregroundStyle(ChonkTheme.textSecondary)
            }
            Spacer()
            Text("Total \(ChonkFormat.bytes(node.sizeBytes))\(node.scanStatus == .partial ? "+" : "")")
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(ChonkTheme.textPrimary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .cardSurface()
    }

    private var breadcrumbPills: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(Array(state.analyzePathStack.enumerated()), id: \.offset) { idx, path in
                    if idx > 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(ChonkTheme.textSecondary)
                    }
                    let label = URL(fileURLWithPath: path).lastPathComponent.isEmpty ? "/" : URL(fileURLWithPath: path).lastPathComponent
                    let isLast = (idx == state.analyzePathStack.count - 1)
                    Button {
                        state.openAnalyzeLocation(path, pushBreadcrumb: true)
                    } label: {
                        Text(label)
                            .font(.system(size: 12.5, weight: isLast ? .semibold : .regular))
                            .foregroundStyle(isLast ? ChonkTheme.textPrimary : ChonkTheme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(isLast ? ChonkTheme.fill : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func leftDirectoryColumn(node: DiskEntryNode) -> some View {
        ScrollView {
            LazyVStack(spacing: 3) {
                ForEach(node.children) { child in
                    let ratio = node.sizeBytes > 0 ? CGFloat(Double(child.sizeBytes) / Double(node.sizeBytes)) : 0
                    let isHovered = (hoveredNode?.path == child.path)

                    HStack(spacing: 9) {
                        Image(systemName: child.isDirectory ? "folder.fill" : "doc.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(child.isDirectory ? ChonkTheme.accent : ChonkTheme.textSecondary)
                            .frame(width: 16)

                        Text(child.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(ChonkTheme.textPrimary)
                            .lineLimit(1)

                        Spacer()

                        Text(ChonkFormat.bytes(child.sizeBytes) + (child.scanStatus == .partial ? "+" : ""))
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(ChonkTheme.textSecondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7.5)
                    .background(
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(isHovered ? ChonkTheme.fill : Color.clear)
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(ChonkTheme.accent.opacity(0.14))
                                    .frame(width: max(3, geo.size.width * ratio))
                            }
                        }
                    )
                    .contentShape(Rectangle())
                    .onHover { inside in
                        hoveredNode = inside ? child : nil
                    }
                    .onTapGesture {
                        if child.isDirectory {
                            state.openAnalyzeLocation(child.path, pushBreadcrumb: true)
                        } else {
                            state.revealInFinder(child.path)
                        }
                    }
                    .contextMenu {
                        nodeContextMenu(for: child)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                }
            }
            .padding(8)
        }
        .cardSurface(radius: 14)
    }

    private func treemapCanvas(node: DiskEntryNode) -> some View {
        GeometryReader { geo in
            let tiles = AnalyzeService.computeTreemap(
                children: node.children,
                in: CGRect(origin: .zero, size: geo.size).insetBy(dx: 8, dy: 8)
            )
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(ChonkTheme.bgCard)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(ChonkTheme.border, lineWidth: 1)

                ForEach(Array(tiles.enumerated()), id: \.element.id) { idx, tile in
                    let baseColor = Self.mapPalette[idx % Self.mapPalette.count]
                    let isHovered = (hoveredNode?.path == tile.node.path)

                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(baseColor)
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.white.opacity(isHovered ? 0.55 : 0.14), lineWidth: isHovered ? 1.4 : 0.8)

                        if tile.rect.width > 72 && tile.rect.height > 40 {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tile.node.name)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(ChonkFormat.bytes(tile.node.sizeBytes))
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            .padding(8)
                        }
                    }
                    .frame(width: max(0, tile.rect.width - 3), height: max(0, tile.rect.height - 3))
                    .position(x: tile.rect.midX, y: tile.rect.midY)
                    .onHover { inside in
                        hoveredNode = inside ? tile.node : nil
                    }
                    .onTapGesture {
                        if tile.node.isDirectory {
                            state.openAnalyzeLocation(tile.node.path, pushBreadcrumb: true)
                        } else {
                            state.revealInFinder(tile.node.path)
                        }
                    }
                    .contextMenu {
                        nodeContextMenu(for: tile.node)
                    }
                    // The list on the left holds the same items in reading order.
                    .accessibilityHidden(true)
                }
            }
        }
    }

    @ViewBuilder
    private func nodeContextMenu(for item: DiskEntryNode) -> some View {
        if item.isDirectory {
            Button("Open Folder") {
                state.openAnalyzeLocation(item.path, pushBreadcrumb: true)
            }
        }
        Button("Show in Finder") {
            state.revealInFinder(item.path)
        }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.path, forType: .string)
            state.postBanner("Copied path: \(item.path)")
        }
        if PathSafetyValidator.validateForDeletion(item.path) == .allowed {
            Divider()
            Button("Move to Trash", role: .destructive) {
                state.trashAnalyzeEntry(item)
            }
            .disabled(state.isDeleting)
        }
    }

    private var largestFilesSurface: some View {
        ScrollView {
            VStack(spacing: 10) {
                if state.largestFiles.isEmpty {
                    ChonkCard {
                        Text("No files of 50 MB or more in this folder. Files inside apps are left out.")
                            .font(.system(size: 13))
                            .foregroundStyle(ChonkTheme.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 140)
                    }
                } else {
                    ForEach(state.largestFiles) { file in
                        largeFileRow(file)
                    }
                }
            }
            .padding(.bottom, 24)
        }
    }

    private func largeFileRow(_ file: LargeFileItem) -> some View {
        let holdsDockerData = PathSafetyValidator.holdsDockerData(file.path)

        return HStack(spacing: 11) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(file.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(ChonkTheme.textPrimary)
                        .lineLimit(1)
                    if file.unusedOverOneYear { Tag(text: "Unused for a year", color: ChonkTheme.warning) }
                    if holdsDockerData { Tag(text: "Holds Docker data") }
                }
                Text("\(file.path.tildePath) · \(ChonkFormat.relativeAge(from: file.lastModified))")
                    .font(.system(size: 12))
                    .foregroundStyle(ChonkTheme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(file.path)
            }
            Spacer(minLength: 8)
            Text(ChonkFormat.bytes(file.allocatedBytes))
                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                .foregroundStyle(ChonkTheme.textPrimary)
            RevealButton(state: state, path: file.path)
            if holdsDockerData {
                SecondaryButton(title: "Open Docker screen") { state.selectedSection = .docker }
            } else if PathSafetyValidator.validateForDeletion(file.path) == .allowed {
                let isMoving = state.runningCleanup?.paths.contains(file.path) == true
                SecondaryButton(title: isMoving ? "Moving…" : "Move to Trash", isBusy: isMoving) {
                    state.trashAnalyzeEntry(
                        DiskEntryNode(
                            name: file.name,
                            path: file.path,
                            isDirectory: false,
                            sizeBytes: file.allocatedBytes,
                            itemCount: 1,
                            lastModified: file.lastModified,
                            scanStatus: .complete
                        )
                    )
                }
                .disabled(state.isDeleting)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .cardSurface()
    }

    private func chooseCustomFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            state.openAnalyzeLocation(url.path, pushBreadcrumb: false)
        }
    }
}
