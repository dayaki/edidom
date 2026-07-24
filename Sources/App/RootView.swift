import SwiftUI

enum NavSection: Hashable {
    case library, editor, highlights
}

struct RootView: View {
    @EnvironmentObject var app: AppState
    @State private var section: NavSection? = .library

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                Label("Library", systemImage: "square.grid.2x2")
                    .tag(NavSection.library)
                Label("Clip Editor", systemImage: "scissors")
                    .tag(NavSection.editor)
                    .disabled(app.selectedMedia == nil)
                Label("Highlights", systemImage: "sparkles")
                    .tag(NavSection.highlights)
                    .disabled(app.selectedMedia == nil)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 250)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 6) {
                    Image(systemName: "film.stack").foregroundStyle(.secondary)
                    Text("\(app.media.count) in library")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(12)
            }
        } detail: {
            detail
        }
    }

    @ViewBuilder private var detail: some View {
        switch section ?? .library {
        case .library:
            LibraryView(onOpen: { section = .editor })
        case .editor:
            if let media = app.selectedMedia {
                EditorView(media: media).id(media.id)
            } else {
                placeholder("Pick a video in the Library to start editing.")
            }
        case .highlights:
            if let media = app.selectedMedia {
                HighlightsView(media: media).id(media.id)
            } else {
                placeholder("Pick a video in the Library first.")
            }
        }
    }

    private func placeholder(_ text: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "film")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text(text).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
