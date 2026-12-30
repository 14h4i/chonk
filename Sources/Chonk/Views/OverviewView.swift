import SwiftUI
import ChonkCore

/// All four clean-up groups in one place: one scan, one total, one button.
struct OverviewView: View {
    let state: AppState

    var body: some View {
        let overview = state.overview
        let phase = state.overviewPhase(overview)

        VStack(alignment: .leading, spacing: 0) {
            header(phase, overview: overview)
                .screenPadding()
            if let bytes = state.dockerDiskBytes {
                dockerNote(bytes)
                    .padding(.horizontal, 26)
                    .padding(.top, 14)
            }

            if phase == .empty {
                nothingToClean
            } else {
                boxes(overview)
            }
        }
        .onAppear { state.refreshDockerPresence() }
    }

    // MARK: Header

    private func header(_ phase: OverviewPhase, overview: CleanupOverview) -> some View {
        let text = wording(phase, overview: overview)
        return HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(text.title)
                    .font(.system(size: 28, weight: .semibold).monospacedDigit())
                    .foregroundStyle(ChonkTheme.textPrimary)
                Text(text.subtitle)
                    .font(.system(size: 13.5).monospacedDigit())
                    .foregroundStyle(ChonkTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 12)

            HStack(spacing: 10) { actions(phase, overview: overview) }
                .fixedSize()
        }
        .frame(minHeight: 66)
    }

    private func wording(_ phase: OverviewPhase, overview: CleanupOverview) -> (title: String, subtitle: String) {
        switch phase {
        case .notScanned:
            return ("What’s in the boxes?", "Chonk checks caches, AI tools, projects and installers. Checking removes nothing.")
        case .scanning(let done):
            return ("Checking boxes…", "\(done) of \(CleanupGroup.allCases.count) done")
        case .readyToClean:
            let size = ChonkFormat.bytes(overview.totalBytes)
            if let left = state.cleanupOutcome, left.bytesInTrash > 0 {
                return ("\(size) still in boxes", "\(ChonkFormat.bytes(left.bytesInTrash)) is in Trash.")
            }
            if state.dryRunMode { return ("\(size) in old boxes", "Dry run is on, so nothing is removed.") }
            let promise = state.cleanDeletionMode == .moveToTrash ? "Everything goes to Trash first." : "This deletes right away, without Trash."
            return ("\(size) in old boxes", "Boxes go. Cats stay. \(promise)")
        case .cleaned(let outcome) where outcome.bytesInTrash > 0:
            return ("\(ChonkFormat.bytes(outcome.bytesInTrash)) is in Trash", "Your space comes back when you empty Trash.")
        case .cleaned(let outcome):
            return ("\(ChonkFormat.bytes(outcome.bytesFreed)) freed", "The boxes are gone. The cats are fine.")
        case .incomplete:
            return ("Some boxes wouldn’t open", "Try them again below. The others have nothing selected.")
        case .needsReview:
            return ("Nothing selected", "Open a box to choose what to remove.")
        case .empty:
            return ("Nothing to clean", "All four boxes are empty.")
        }
    }

    @ViewBuilder
    private func actions(_ phase: OverviewPhase, overview: CleanupOverview) -> some View {
        switch phase {
        case .notScanned:
            PrimaryButton(title: "Scan") { state.runOverviewScan() }
        case .scanning:
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("Checking boxes")
        case .readyToClean:
            let size = ChonkFormat.bytes(overview.totalBytes)
            if let left = state.cleanupOutcome, left.bytesInTrash > 0 {
                SecondaryButton(title: "Empty Trash", isBusy: state.isMeasuringTrash) { state.emptyTrash() }
                    .disabled(state.isDeleting)
            } else {
                scanAgain
            }
            PrimaryButton(
                title: state.isDeleting ? state.cleanupTitle : (state.dryRunMode ? "Preview \(size)" : "Clean \(size)"),
                isBusy: state.isDeleting
            ) {
                state.cleanOverview()
            }
        case .cleaned(let outcome) where outcome.bytesInTrash > 0:
            scanAgain
            PrimaryButton(
                title: state.isDeleting ? state.cleanupTitle : "Empty Trash",
                isBusy: state.isDeleting || state.isMeasuringTrash
            ) {
                state.emptyTrash()
            }
        case .cleaned, .incomplete, .needsReview, .empty:
            PrimaryButton(title: "Scan again") { state.runOverviewScan() }
        }
    }

    private var scanAgain: some View {
        SecondaryButton(title: "Scan again", icon: "arrow.clockwise") { state.runOverviewScan() }
            .disabled(state.isDeleting)
    }

    /// Docker has its own screen, because it deletes without Trash. Nothing on this one touches it.
    private func dockerNote(_ bytes: UInt64) -> some View {
        HStack(spacing: 9) {
            Image(systemName: AppSection.docker.symbolName)
                .font(.system(size: 13))
                .foregroundStyle(ChonkTheme.textSecondary)
                .accessibilityHidden(true)
            Text("Docker uses \(ChonkFormat.bytes(bytes))")
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(ChonkTheme.textPrimary)
            Spacer(minLength: 8)
            Button("Open") { state.selectedSection = .docker }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(ChonkTheme.accent)
                .accessibilityLabel("Open Docker screen")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .cardSurface()
    }

    // MARK: Boxes

    private func boxes(_ overview: CleanupOverview) -> some View {
        let largest = CleanupGroup.allCases.map { overview[$0].bytes }.max() ?? 0

        return GeometryReader { geometry in
            let column = (geometry.size.width - 40) / CGFloat(CleanupGroup.allCases.count)
            let fullSize = max(40, min(column / CatInBox.width(for: 1), (geometry.size.height - 170) / CatInBox.height(for: 1), 150))

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(CleanupGroup.allCases) { group in
                        box(group, selection: overview[group], largest: largest, fullSize: fullSize)
                            .frame(width: column)
                    }
                }
                .frame(height: CatInBox.height(for: fullSize), alignment: .bottom)
                // The boxes stand on the floor, which starts a little behind them.
                .zIndex(1)

                HStack(alignment: .top, spacing: 0) {
                    ForEach(CleanupGroup.allCases) { group in
                        label(group, selection: overview[group])
                            .frame(width: column)
                    }
                }
                .padding(.top, 26)
                .frame(maxWidth: .infinity, minHeight: 150, maxHeight: geometry.size.height * 0.36, alignment: .top)
                .background(alignment: .bottom) { floor }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .ignoresSafeArea(edges: .bottom)
    }

    /// Runs from just behind the boxes to the bottom of the window.
    private var floor: some View {
        ChonkTheme.floor
            .padding(.top, -16)
    }

    private func box(_ group: CleanupGroup, selection: CleanupOverview.Selection, largest: UInt64, fullSize: CGFloat) -> some View {
        let name = group.section.rawValue
        let isDone = state.scanState(group) == .done
        let isCleared = state.cleanupOutcome?.cleared.contains(group) == true && !selection.hasSelection
        let isFlat = isDone && (isCleared || selection.foundCount == 0)
        let scale = isDone && !isFlat ? CleanupOverview.boxScale(bytes: selection.bytes, largest: largest) : 0.8

        return Button {
            state.selectedSection = group.section
        } label: {
            CatInBox(
                coat: group.coat,
                box: !isDone ? .sealed : (isFlat ? .flat : .open),
                isAwake: isCleared || (selection.isIncluded && selection.hasSelection),
                isSearching: state.scanState(group) == .scanning,
                size: fullSize * scale
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(name)")
        .accessibilityLabel("\(name), \(detail(group, selection: selection))")
        .accessibilityHint("Opens the list")
    }

    private func label(_ group: CleanupGroup, selection: CleanupOverview.Selection) -> some View {
        let name = group.section.rawValue
        let canChoose = state.scanState(group) == .done && selection.hasSelection

        return VStack(spacing: 5) {
            Toggle(isOn: state.takesPart(group)) {
                Text(name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(ChonkTheme.textPrimary)
            }
            .toggleStyle(.checkbox)
            .tint(ChonkTheme.accent)
            .accessibilityLabel("Include \(name)")
            .opacity(canChoose ? 1 : 0)
            .disabled(!canChoose || state.isDeleting)
            .accessibilityHidden(!canChoose)
            .overlay {
                if !canChoose {
                    Text(name)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(ChonkTheme.textPrimary)
                        .accessibilityHidden(true)
                }
            }

            Text(detail(group, selection: selection))
                .font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(ChonkTheme.textSecondary)
                .accessibilityHidden(true)

            if case .failed(let reason) = state.scanState(group) {
                SecondaryButton(title: "Try again") { state.runScan(group, announce: false) }
                    .help(reason)
            }
        }
    }

    private func detail(_ group: CleanupGroup, selection: CleanupOverview.Selection) -> String {
        switch state.scanState(group) {
        case .notScanned: return "Not checked yet"
        case .scanning: return "Checking…"
        case .failed: return "Couldn’t check"
        case .done: break
        }
        if !selection.hasSelection {
            if state.cleanupOutcome?.cleared.contains(group) == true { return "Cleaned" }
            return selection.foundCount == 0 ? "Nothing here" : "Nothing selected"
        }
        if selection.bytes == 0 { return "Counted in another box" }
        let size = ChonkFormat.bytes(selection.bytes)
        return selection.isIncluded ? size : "\(size), staying"
    }

    // MARK: Empty

    private var nothingToClean: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                LoungingCat()
                    .frame(maxWidth: 420, maxHeight: geometry.size.height * 0.66, alignment: .bottom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .zIndex(1)
                floor
                    .frame(height: geometry.size.height * 0.34)
            }
        }
        .ignoresSafeArea(edges: .bottom)
    }
}
