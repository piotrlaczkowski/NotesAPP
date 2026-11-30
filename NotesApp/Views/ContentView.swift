import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var state: AppState

    enum Section: String, CaseIterable, Identifiable {
        case library = "Library", topics = "Topic graph", research = "Research", projects = "Projects", releases = "Releases", settings = "Settings"
        var id: Self { self }
        var icon: String {
            switch self {
            case .library: return "books.vertical"
            case .topics: return "point.3.connected.trianglepath.dotted"
            case .research: return "text.bubble"
            case .projects: return "folder"
            case .releases: return "newspaper"
            case .settings: return "gearshape"
            }
        }
    }

    var body: some View {
        Group {
            #if os(macOS)
            NavigationSplitView {
                List(Section.allCases, selection: $state.section) { item in Label(item.rawValue, systemImage: item.icon).tag(item) }
                    .navigationTitle("NotesApp")
                    .navigationSplitViewColumnWidth(min: 160, ideal: 190)
            } detail: { destination(state.section) }
            .frame(minWidth: 640, minHeight: 420)
            #else
            TabView(selection: $state.section) {
                ForEach(Section.allCases.filter { $0 != .releases }) { item in
                    destination(item).tabItem { Label(item.rawValue, systemImage: item.icon) }.tag(item)
                }
            }
            #endif
        }
        .sheet(isPresented: $state.showingCapture) { AddURLView() }

    }

    @ViewBuilder private func destination(_ section: Section) -> some View {
        switch section {
        case .library: HomeView()
        case .topics: TopicGraphView()
        case .research: ResearchView()
        case .projects: ProjectsView()
        case .releases: ReleaseView().environmentObject(ReleaseService.shared)
        case .settings: LibrarySettingsView()
        }
    }
}
