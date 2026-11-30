import SwiftUI

struct TopicGraphView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selected: Note?
    @State private var creatingProject = false
    @State private var query = ""
    var body: some View {
        let groups = KnowledgeIndex.groups(state.notes)
        let topics = groups.keys.sorted { (groups[$0]?.count ?? 0) == (groups[$1]?.count ?? 0) ? $0 < $1 : (groups[$0]?.count ?? 0) > (groups[$1]?.count ?? 0) }
        let visible = topics.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        let focus = visible.contains(state.graphTopic) ? state.graphTopic : visible.first ?? ""
        let sources = groups[focus] ?? []
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Text("Topic graph").font(.system(.largeTitle, design: .serif))
                    Text("\(topics.count) topics across your library").font(.subheadline).foregroundStyle(.secondary)
                    if !visible.isEmpty {
                        HStack {
                            Menu {
                                Picker("Topic", selection: Binding(get: { focus }, set: { state.graphTopic = $0 })) {
                                    ForEach(visible, id: \.self) { Text("\($0) (\(groups[$0]?.count ?? 0))").tag($0) }
                                }
                            } label: { Label(focus, systemImage: "circle.hexagongrid").font(.headline) }
                            Spacer()
                            if let project = state.notes.first(where: { $0.project != nil && $0.archived != true && $0.tags.map(KnowledgeIndex.normalize).contains(focus) }) {
                                NavigationLink { ProjectDetail(id: project.id) } label: { Label("Open project", systemImage: "folder") }
                            } else {
                                Button { creatingProject = true } label: { Label("Make project", systemImage: "folder.badge.plus") }
                            }
                        }
                        ZStack {
                            TopicNeighborhood(topic: focus, notes: Array(sources.prefix(4))) { selected = $0 }
                                .id(focus).transition(.opacity)
                        }.animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: focus)
                        HStack { Text("Connected sources").font(.headline); Spacer(); Text("\(sources.count)").foregroundStyle(.secondary) }
                        ForEach(sources) { note in
                            Button { selected = note } label: { SourceRow(note: note) }.buttonStyle(.plain)
                            Divider()
                        }
                    } else {
                        ContentUnavailableView("No topics found", systemImage: "point.3.connected.trianglepath.dotted", description: Text(query.isEmpty ? "Topics appear as you collect sources." : "Try another topic name."))
                    }
                }.padding().frame(maxWidth: 820).frame(maxWidth: .infinity)
            }
            .navigationTitle("Topics")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .searchable(text: $query, prompt: "Find a topic")
            .sheet(item: $selected) { NoteDetailView(note: $0) }
            .sheet(isPresented: $creatingProject) { ProjectEditor(source: nil, topic: focus) }
        }
    }
}

private struct TopicNeighborhood: View {
    let topic: String
    let notes: [Note]
    let open: (Note) -> Void
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let center = CGPoint(x: w/2, y: h/2)
            let positions = [CGPoint(x: w * 0.26, y: h * 0.18), CGPoint(x: w * 0.74, y: h * 0.82), CGPoint(x: w * 0.74, y: h * 0.18), CGPoint(x: w * 0.26, y: h * 0.82)]
            ZStack {
                Path { path in
                    for i in notes.indices { path.move(to: center); path.addLine(to: positions[i]) }
                }.stroke(.indigo.opacity(0.38), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                Text(topic).font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, 12).padding(.vertical, 6)
                    .foregroundStyle(.white).background(.indigo, in: Capsule()).position(center)
                ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                    Button { open(note) } label: {
                        Text(note.title).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
                            .padding(6).frame(width: min(230, w * 0.42), height: 48)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                            .overlay { RoundedRectangle(cornerRadius: 8).stroke(.indigo.opacity(0.24)) }
                    }.buttonStyle(.plain).position(positions[index])
                }
            }
        }.frame(height: 200).background(.indigo.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }
}
