import SwiftUI

struct TopicGraphView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var graph = ResearchGraph()
    @State private var revision = 0
    @State private var loading = true
    @State private var filter = ResearchGraph.Filter()
    @State private var selected: Int?
    @State private var neighborhood = false
    @State private var expanded = false
    @State private var reading: Note?
    @State private var creatingProject = false
    @State private var showSources = false

    private struct SceneID: Hashable {
        let version: Int
        let filter: ResearchGraph.Filter
        let focus: Int?
    }

    var body: some View {
        NavigationStack {
            explorer(large: false)
                .navigationTitle("Knowledge graph")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .searchable(text: $filter.query, prompt: "Find a paper, source or topic")
                .sheet(item: Binding(get: { expanded ? nil : reading }, set: { if !expanded { reading = $0 } })) { NoteDetailView(note: $0) }
                .sheet(isPresented: Binding(get: { !expanded && creatingProject }, set: { if !expanded { creatingProject = $0 } })) { ProjectEditor(source: nil, topic: filter.topic) }
                #if os(iOS)
                .fullScreenCover(isPresented: $expanded) { expandedExplorer }
                #else
                .sheet(isPresented: $expanded) { expandedExplorer.frame(minWidth: 410, idealWidth: 1000, minHeight: 420, idealHeight: 740) }
                #endif
        }
        .task(id: state.notes) {
            loading = true
            let input = state.notes
            let work = Task.detached(priority: .userInitiated) { ResearchGraph.build(input) }
            let updated = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
            guard !Task.isCancelled else { return }
            let chosen = state.graphSource ?? selected.flatMap { graph.nodes.indices.contains($0) ? graph.nodes[$0].note.id : nil }
            let oldCommunity = filter.community.flatMap { id in graph.communities.first { $0.id == id }?.label }
            graph = updated
            filter.community = oldCommunity.flatMap { name in updated.communities.first { $0.label == name }?.id }
            selected = chosen.flatMap { id in updated.nodes.firstIndex { $0.note.id == id } }
            if selected != nil { state.graphSource = nil }
            revision += 1
            loading = false
        }
        .onChange(of: state.graphTopic, initial: true) { _, topic in
            if !topic.isEmpty { filter = ResearchGraph.Filter(); filter.topic = topic; neighborhood = false; selected = nil }
        }
        .onChange(of: state.graphSource, initial: true) { _, id in
            guard let id else { return }
            filter = ResearchGraph.Filter()
            selected = graph.nodes.firstIndex { $0.note.id == id }
            if selected != nil { state.graphSource = nil }
            neighborhood = false
        }
        .onChange(of: selected) { _, value in if value == nil { neighborhood = false } }
    }

    private var expandedExplorer: some View {
        NavigationStack {
            explorer(large: true)
                .navigationTitle("Explore connections")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .searchable(text: $filter.query, prompt: "Find a paper, source or topic")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { expanded = false } } }
                .sheet(item: $reading) { NoteDetailView(note: $0) }
                .sheet(isPresented: $creatingProject) { ProjectEditor(source: nil, topic: filter.topic) }
        }
    }

    private func explorer(large: Bool) -> some View {
        let focus = neighborhood ? selected : nil
        let visible = graph.slice(filter, neighborsOf: focus)
        let active = selected.flatMap { visible.nodes.contains($0) ? $0 : nil }
        let groups = Set(visible.nodes.map { graph.nodes[$0].community }.filter { $0 >= 0 }).count
        return GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Source communities").font(.system(.title, design: .serif).weight(.medium))
                        Spacer()
                        if filter.hasFilters || neighborhood {
                            Button("Reset") { reset() }.font(.callout)
                        }
                    }
                    Text("\(visible.nodes.count) sources · \(visible.edges.count) connections · \(groups) \(groups == 1 ? "community" : "communities")")
                        .font(.subheadline).foregroundStyle(.secondary)
                    filters
                    if loading && graph.nodes.isEmpty {
                        ProgressView("Laying out sources…").frame(maxWidth: .infinity, minHeight: 180)
                    } else if visible.nodes.isEmpty {
                        ContentUnavailableView("No sources in this view", systemImage: "point.3.connected.trianglepath.dotted",
                                               description: Text(graph.nodes.isEmpty ? "Sources appear here as you collect them." : "Change the search or reset your filters."))
                    } else {
                        GraphCanvas(graph: graph, slice: visible, selected: $selected, expand: large ? nil : { expanded = true })
                            .id(SceneID(version: revision, filter: filter, focus: focus))
                            .frame(maxWidth: .infinity)
                            .frame(height: large ? max(265, geo.size.height * 0.67) : min(530, max(255, geo.size.height * 0.51)))
                        if let active { inspector(active, edges: visible.edges) }
                        else {
                            Text("Tap a source to see its connections. Drag nodes to move them, or drag the background to pan.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if !graph.communities.isEmpty {
                            communityShelf(visible)
                        }
                        DisclosureGroup(isExpanded: $showSources) {
                            ForEach(visible.nodes, id: \.self) { i in
                                Button { selected = i } label: {
                                    HStack {
                                        Circle().fill(GraphCanvas.color(graph.nodes[i].community)).frame(width: 8, height: 8)
                                        Text(graph.nodes[i].note.title).lineLimit(2).multilineTextAlignment(.leading)
                                        Spacer()
                                        if selected == i { Image(systemName: "checkmark") }
                                    }.padding(.vertical, 4)
                                }.buttonStyle(.plain)
                            }
                        } label: { Label("Browse sources (\(visible.nodes.count))", systemImage: "list.bullet") }
                        if !filter.topic.isEmpty { projectAction }
                    }
                }.padding().frame(maxWidth: large ? 1400 : 1150).frame(width: geo.size.width)
            }
        }
        .sensoryFeedback(.selection, trigger: active)
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Source type", selection: $filter.kind) { Text("All source types").tag(""); ForEach(graph.kinds, id: \.self) { Text($0).tag($0) } }
                } label: { Label(filter.kind.nonEmpty ?? "Source type", systemImage: "doc.on.doc") }
                Menu {
                    Picker("Topic", selection: $filter.topic) { Text("All topics").tag(""); ForEach(graph.topics, id: \.self) { Text($0).tag($0) } }
                } label: { Label(filter.topic.nonEmpty ?? "Topic", systemImage: "number") }
                Menu {
                    Picker("Relation", selection: $filter.relation) { ForEach(ResearchGraph.Relation.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                } label: { Label(filter.relation.rawValue, systemImage: "link") }
                Button { filter.pinned.toggle() } label: {
                    Label("Pinned", systemImage: filter.pinned ? "pin.fill" : "pin")
                }.tint(filter.pinned ? .indigo : .secondary)
            }.font(.subheadline).buttonStyle(.bordered)
        }
    }

    private func inspector(_ i: Int, edges: [ResearchGraph.Edge]) -> some View {
        let node = graph.nodes[i]
        let links = edges.filter { $0.a == i || $0.b == i }.sorted { $0.weight == $1.weight ? $0.id < $1.id : $0.weight > $1.weight }
        return VStack(alignment: .leading, spacing: 9) {
            Label(node.note.category ?? "Source", systemImage: node.note.sourceIcon).font(.caption.weight(.medium)).foregroundStyle(node.note.sourceTint)
            Text(node.note.title).font(.headline)
            ViewThatFits(in: .horizontal) {
                HStack { readButton(node.note); focusButton(links.count) }
                VStack(alignment: .leading) { readButton(node.note); focusButton(links.count) }
            }
            if links.isEmpty { Text("No connections with the current filters.").font(.caption).foregroundStyle(.secondary) }
            ForEach(links.prefix(4)) { edge in neighbor(edge, from: i) }
            if links.count > 4 {
                DisclosureGroup("More connections (\(links.count - 4))") {
                    ForEach(links.dropFirst(4)) { edge in neighbor(edge, from: i) }
                }.font(.callout)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(GraphCanvas.color(node.community).opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private func neighbor(_ edge: ResearchGraph.Edge, from i: Int) -> some View {
        let j = edge.other(i)
        return Button {
            selected = j
        } label: {
            HStack(alignment: .top) {
                Image(systemName: edge.isCitation ? "quote.opening" : "link").foregroundStyle(GraphCanvas.color(graph.nodes[j].community))
                VStack(alignment: .leading, spacing: 2) {
                    Text(graph.nodes[j].note.title).font(.callout.weight(.medium)).lineLimit(2)
                    Text(edge.explanation(from: i)).font(.caption).foregroundStyle(.secondary)
                }.multilineTextAlignment(.leading)
                Spacer(); Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
            }.contentShape(Rectangle()).padding(.vertical, 4)
        }.buttonStyle(.plain)
    }

    private func readButton(_ note: Note) -> some View {
        Button { reading = note } label: { Label("Read source", systemImage: "book") }.buttonStyle(.borderedProminent).tint(note.sourceTint)
    }
    private func focusButton(_ count: Int) -> some View {
        Button(neighborhood ? "Show full map" : "Focus on neighbors (\(count))") { neighborhood.toggle() }.buttonStyle(.bordered)
    }

    private func communityShelf(_ slice: ResearchGraph.Slice) -> some View {
        let visible = Set(slice.nodes)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Communities").font(.headline)
                Spacer()
                if filter.community != nil { Button("Show all") { filter.community = nil; neighborhood = false } }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 7)], alignment: .leading, spacing: 7) {
                ForEach(graph.communities) { group in
                    let count = group.members.filter(visible.contains).count
                    if count > 0 {
                        Button {
                            filter.community = filter.community == group.id ? nil : group.id
                            neighborhood = false
                            selected = nil
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(GraphCanvas.color(group.id)).frame(width: 9, height: 9)
                                Text(group.label).lineLimit(1); Spacer(); Text("\(count)").foregroundStyle(.secondary)
                            }.font(.caption.weight(.medium)).padding(8)
                                .background(GraphCanvas.color(group.id).opacity(filter.community == group.id ? 0.16 : 0.06), in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder private var projectAction: some View {
        if let project = state.notes.first(where: { $0.project != nil && $0.archived != true && $0.tags.map(KnowledgeIndex.normalize).contains(filter.topic) }) {
            NavigationLink { ProjectDetail(id: project.id) } label: { Label("Open project", systemImage: "folder") }
        } else {
            Button { creatingProject = true } label: { Label("Make project from " + filter.topic, systemImage: "folder.badge.plus") }
        }
    }

    private func reset() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
            filter = ResearchGraph.Filter()
            selected = nil
            neighborhood = false
            state.graphTopic = ""
            state.graphSource = nil
        }
    }
}
