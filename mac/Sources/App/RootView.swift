import SwiftUI

enum Section: Hashable {
    case library, editor, highlights
}

struct RootView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var backend: BackendManager
    @State private var section: Section? = .library

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                Label("Library", systemImage: "square.grid.2x2")
                    .tag(Section.library)
                Label("Clip Editor", systemImage: "scissors")
                    .tag(Section.editor)
                    .disabled(app.selectedMedia == nil)
                Label("Highlights", systemImage: "sparkles")
                    .tag(Section.highlights)
                    .disabled(app.selectedMedia == nil)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 250)
            .safeAreaInset(edge: .bottom) {
                backendStatus.padding(12)
            }
        } detail: {
            detail
        }
        .task { await app.loadInitial() }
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
            if app.selectedMedia != nil {
                HighlightsView()
            } else {
                placeholder("Pick a video in the Library first.")
            }
        }
    }

    @ViewBuilder private var backendStatus: some View {
        HStack(spacing: 8) {
            switch backend.status {
            case .idle, .checking:
                ProgressView().controlSize(.small)
                Text("Checking backend…").font(.caption)
            case .starting:
                ProgressView().controlSize(.small)
                Text("Starting backend…").font(.caption)
            case .connected(let managed):
                dot(.green)
                Text(managed ? "Backend running" : "Backend connected").font(.caption)
                Spacer()
            case .needsBackendFolder:
                dot(.orange)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Backend not found").font(.caption)
                    Button("Locate backend folder…") {
                        Task { await backend.chooseBackendFolder() }
                    }
                    .buttonStyle(.link)
                    .font(.caption2)
                }
                Spacer()
            case .failed(let message):
                dot(.red)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Backend failed").font(.caption)
                    Button("Retry") { Task { await backend.retry() } }
                        .buttonStyle(.link)
                        .font(.caption2)
                        .help(message)
                }
                Spacer()
            }
        }
    }

    private func dot(_ color: Color) -> some View {
        Circle().fill(color).frame(width: 8, height: 8)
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
