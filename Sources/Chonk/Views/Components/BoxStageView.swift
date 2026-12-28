import SwiftUI
import ChonkCore

/// Fills a screen that has nothing to list yet: before a scan, while it runs, and when it finds nothing.
struct BoxStageView<Extras: View>: View {
    enum Art {
        /// A taped box. No cat, so it also suits Monitor and Disk map.
        case sealed
        case searching
        /// The group's cat asleep on a flattened box.
        case nothingLeft(CatCoat)
    }

    let art: Art
    let title: String
    let message: String
    var actionTitle: String?
    var action: () -> Void = {}
    @ViewBuilder let extras: () -> Extras

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            ZStack(alignment: .bottom) {
                Ellipse()
                    .fill(ChonkTheme.floor)
                    .frame(width: 250, height: 26)
                    .offset(y: 11)
                switch art {
                case .sealed, .searching:
                    CatInBox(coat: .orange, box: .sealed, isSearching: isSearching, size: 66)
                        .frame(height: 80, alignment: .bottom)
                case .nothingLeft(let coat):
                    CatInBox(coat: coat, box: .flat, isAwake: false, size: 66)
                        .frame(height: 112, alignment: .bottom)
                }
            }
            .padding(.bottom, 14)

            VStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(ChonkTheme.textPrimary)
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(ChonkTheme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
            }
            .accessibilityElement(children: .combine)

            if isSearching {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(title)
            } else {
                if let actionTitle {
                    PrimaryButton(title: actionTitle, action: action)
                }
                extras()
            }
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var isSearching: Bool {
        if case .searching = art { return true }
        return false
    }
}

extension BoxStageView where Extras == EmptyView {
    init(art: Art, title: String, message: String, actionTitle: String? = nil, action: @escaping () -> Void = {}) {
        self.init(art: art, title: title, message: message, actionTitle: actionTitle, action: action) { EmptyView() }
    }
}
