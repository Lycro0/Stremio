import SwiftUI

// Infuse-style local collections and playlists. Stored as JSON in Application Support
// (collections.json). Not synced to Stremio.

fileprivate let colAccent = Color(red:207.0/255, green:16.0/255, blue:43.0/255)

struct CollectionItem: Codable, Hashable, Identifiable {
    var id: String
    var type: String
    var name: String
    var poster: URL?

    init(id: String, type: String, name: String, poster: URL?) {
        self.id = id; self.type = type; self.name = name; self.poster = poster
    }
    init(_ title: Title) {
        self.init(id: title.id, type: title.type, name: title.name, poster: title.poster)
    }
    /// Converts back to the app's `Title` (nil if the type is not movie/series).
    var title: Title? {
        var obj: [String:Any] = ["id":id, "type":type, "name":name]
        if let poster { obj["poster"] = poster.absoluteString }
        return Title(obj)
    }
}

struct MediaCollection: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var items: [CollectionItem]
    var isPlaylist: Bool
    var shuffle: Bool
    var loop: Bool

    init(id: UUID = UUID(), name: String, items: [CollectionItem] = [],
         isPlaylist: Bool = false, shuffle: Bool = false, loop: Bool = false) {
        self.id = id; self.name = name; self.items = items
        self.isPlaylist = isPlaylist; self.shuffle = shuffle; self.loop = loop
    }
}

@MainActor final class CollectionStore: ObservableObject {
    private(set) static var shared = CollectionStore()
    static func activateViewer() { shared = CollectionStore() }
    static func removeViewerFile(_ id: String) {
        guard id != Viewer.primary, UUID(uuidString: id) != nil else { return }
        try? FileManager.default.removeItem(at: file(id))
    }
    @Published var collections: [MediaCollection] = [] { didSet { save() } }

    private let url: URL = CollectionStore.file(ViewerPrefs.selectedID)
    private static func file(_ id: String) -> URL {
        let dir = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return dir.appendingPathComponent(id == Viewer.primary ? "collections.json" : "collections-\(id).json")
    }
    private var loading = false
    /// Set by AddToCollectionMenu's "New collection…"; a host view with
    /// `.newCollectionPrompt()` shows the name alert (context menus can't host alerts).
    @Published var pendingNewFor: Title?

    private init() {
        loading = true
        if let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([MediaCollection].self, from: data) {
            collections = list
        }
        loading = false
    }

    private func save() {
        guard !loading, let data = try? JSONEncoder().encode(collections) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func index(_ id: UUID) -> Int? { collections.firstIndex { $0.id == id } }

    func collection(_ id: UUID) -> MediaCollection? { index(id).map { collections[$0] } }

    @discardableResult
    func create(name: String, isPlaylist: Bool = false, with title: Title? = nil) -> MediaCollection {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var c = MediaCollection(name: trimmed.isEmpty ? "Untitled" : trimmed, isPlaylist: isPlaylist)
        if let title { c.items = [CollectionItem(title)] }
        collections.append(c)
        return c
    }
    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = index(id), !trimmed.isEmpty else { return }
        collections[i].name = trimmed
    }
    func delete(_ id: UUID) { collections.removeAll { $0.id == id } }
    func contains(_ title: Title, in id: UUID) -> Bool {
        collection(id)?.items.contains { $0.id == title.id } ?? false
    }
    func add(_ title: Title, to id: UUID) {
        guard let i = index(id), !collections[i].items.contains(where: { $0.id == title.id }) else { return }
        collections[i].items.append(CollectionItem(title))
    }
    func toggle(_ title: Title, in id: UUID) {
        if contains(title, in: id) { remove(itemId: title.id, from: id) } else { add(title, to: id) }
    }
    func remove(itemId: String, from id: UUID) {
        guard let i = index(id) else { return }
        collections[i].items.removeAll { $0.id == itemId }
    }
    func removeItems(at offsets: IndexSet, from id: UUID) {
        guard let i = index(id) else { return }
        collections[i].items.remove(atOffsets: offsets)
    }
    func moveItems(from source: IndexSet, to destination: Int, in id: UUID) {
        guard let i = index(id) else { return }
        collections[i].items.move(fromOffsets: source, toOffset: destination)
    }
    func update(_ id: UUID, _ change: (inout MediaCollection) -> Void) {
        guard let i = index(id) else { return }
        change(&collections[i])
    }
}

// MARK: - Shared poster cell

fileprivate struct ColPoster: View {
    let url: URL?
    var radius: CGFloat = 10
    var body: some View {
        Color.white.opacity(0.06)
            .aspectRatio(2/3, contentMode: .fit)
            .overlay(
                AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: {
                    Image(systemName: "film").foregroundColor(.gray)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

// MARK: - Collections grid

struct CollectionsView: View {
    @ObservedObject private var store = CollectionStore.shared
    @State private var newName = ""
    @State private var newIsPlaylist = false
    @State private var creating = false
    @State private var renaming: MediaCollection?
    @State private var renameText = ""
    @State private var deleting: MediaCollection?

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 14)]

    var body: some View {
        ScrollView {
            if store.collections.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "rectangle.stack").font(.system(size: 48)).foregroundColor(.gray)
                    Text("No collections yet").font(.headline).foregroundColor(.white)
                    Text("Long-press a title and choose “Add to collection”, or tap + to create one.")
                        .font(.subheadline).foregroundColor(.gray).multilineTextAlignment(.center)
                }
                .padding(32).padding(.top, 60)
            } else {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(store.collections) { c in
                        NavigationLink { CollectionDetailView(collectionId: c.id) } label: { card(c) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button { renameText = c.name; renaming = c } label: {
                                    Label("Rename", systemImage: "pencil")
                                }
                                Button {
                                    store.update(c.id) { $0.isPlaylist.toggle() }
                                } label: {
                                    Label(c.isPlaylist ? "Make collection" : "Make playlist",
                                          systemImage: c.isPlaylist ? "rectangle.stack" : "list.number")
                                }
                                Button(role: .destructive) { deleting = c } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                    }
                }
                .padding()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Collections")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button { newName = ""; newIsPlaylist = false; creating = true } label: {
                        Label("New collection", systemImage: "rectangle.stack.badge.plus")
                    }
                    Button { newName = ""; newIsPlaylist = true; creating = true } label: {
                        Label("New playlist", systemImage: "text.badge.plus")
                    }
                } label: { Image(systemName: "plus") }
            }
        }
        .alert(newIsPlaylist ? "New playlist" : "New collection", isPresented: $creating) {
            TextField("Name", text: $newName)
            Button("Create") { store.create(name: newName, isPlaylist: newIsPlaylist) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") { if let c = renaming { store.rename(c.id, to: renameText) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let c = deleting { store.delete(c.id) }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        }
        .tint(colAccent)
        .preferredColorScheme(.dark)
    }

    private func card(_ c: MediaCollection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    ColPoster(url: i < c.items.count ? c.items[i].poster : nil, radius: 6)
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05)))
            HStack(spacing: 5) {
                if c.isPlaylist { Image(systemName: "list.number").font(.caption).foregroundColor(colAccent) }
                Text(c.name).font(.subheadline.weight(.semibold)).foregroundColor(.white).lineLimit(1)
            }
            Text("\(c.items.count) item\(c.items.count == 1 ? "" : "s")").font(.caption).foregroundColor(.gray)
        }
    }
}

// MARK: - Collection detail

struct CollectionDetailView: View {
    let collectionId: UUID
    @ObservedObject private var store = CollectionStore.shared
    @State private var editing = false
    @State private var playTarget: Title?

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    private var collection: MediaCollection? { store.collection(collectionId) }

    var body: some View {
        Group {
            if let c = collection {
                if editing { editList(c) } else { grid(c) }
            } else {
                Text("Collection deleted").foregroundColor(.gray)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(collection?.name ?? "")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(editing ? "Done" : "Edit") { withAnimation { editing.toggle() } }
                    .disabled(collection?.items.isEmpty ?? true && !editing)
            }
        }
        .navigationDestination(isPresented: Binding(get: { playTarget != nil },
                                                     set: { if !$0 { playTarget = nil } })) {
            if let t = playTarget { Detail(title: t) }
        }
        .tint(colAccent)
        .preferredColorScheme(.dark)
    }

    private func grid(_ c: MediaCollection) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if c.isPlaylist { playlistBar(c) }
                if c.items.isEmpty {
                    Text("Nothing here yet. Long-press a title in your library to add it.")
                        .foregroundColor(.gray).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.top, 60).padding(.horizontal)
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(Array(c.items.enumerated()), id: \.element.id) { idx, item in
                            cell(item, index: c.isPlaylist ? idx + 1 : nil)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        store.remove(itemId: item.id, from: c.id)
                                    } label: { Label("Remove from \(c.isPlaylist ? "playlist" : "collection")", systemImage: "minus.circle") }
                                }
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder private func cell(_ item: CollectionItem, index: Int?) -> some View {
        let label = VStack(alignment: .leading, spacing: 6) {
            ColPoster(url: item.poster)
                .overlay(alignment: .topLeading) {
                    if let index {
                        Text("\(index)").font(.caption2.weight(.bold)).foregroundColor(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(colAccent)).padding(5)
                    }
                }
            Text(item.name).font(.caption).foregroundColor(.white).lineLimit(1)
        }
        if let t = item.title {
            NavigationLink { Detail(title: t) } label: { label }.buttonStyle(.plain)
        } else {
            label.opacity(0.5)
        }
    }

    private func playlistBar(_ c: MediaCollection) -> some View {
        HStack(spacing: 10) {
            Button { playAll(c) } label: {
                Label("Play all", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold)).foregroundColor(.white)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(Capsule().fill(colAccent))
            }
            .buttonStyle(.plain)
            .disabled(c.items.isEmpty)
            Spacer()
            toggleChip("shuffle", on: c.shuffle) { store.update(c.id) { $0.shuffle.toggle() } }
            toggleChip("repeat", on: c.loop) { store.update(c.id) { $0.loop.toggle() } }
        }
        .padding(.horizontal)
    }

    private func toggleChip(_ symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold))
                .foregroundColor(on ? .white : .gray)
                .frame(width: 38, height: 38)
                .background(Circle().fill(on ? colAccent : Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
    }

    /// Opens Detail of the first item (or a random one when shuffle is on).
    /// Auto-advance between titles is not implemented; `loop` is stored for future use.
    private func playAll(_ c: MediaCollection) {
        let titles = c.items.compactMap(\.title)
        playTarget = c.shuffle ? titles.randomElement() : titles.first
    }

    private func editList(_ c: MediaCollection) -> some View {
        List {
            ForEach(c.items) { item in
                HStack(spacing: 12) {
                    ColPoster(url: item.poster, radius: 5).frame(width: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).foregroundColor(.white).lineLimit(1)
                        Text(item.type.capitalized).font(.caption).foregroundColor(.gray)
                    }
                }
                .listRowBackground(Color.black)
            }
            .onMove { store.moveItems(from: $0, to: $1, in: c.id) }
            .onDelete { store.removeItems(at: $0, from: c.id) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
    }
}

// MARK: - Add to collection menu

struct AddToCollectionMenu: View {
    let title: Title
    @ObservedObject private var store = CollectionStore.shared

    init(title: Title) { self.title = title }

    var body: some View {
        Menu {
            ForEach(store.collections) { c in
                Button { store.toggle(title, in: c.id) } label: {
                    if store.contains(title, in: c.id) {
                        Label(c.name, systemImage: "checkmark")
                    } else {
                        Text(c.name)
                    }
                }
            }
            if !store.collections.isEmpty { Divider() }
            Button { store.pendingNewFor = title } label: {
                Label("New collection…", systemImage: "plus")
            }
        } label: {
            Label("Add to collection", systemImage: "rectangle.stack.badge.plus")
        }
    }
}

/// Hosts the "New collection…" name prompt requested by AddToCollectionMenu.
fileprivate struct NewCollectionPrompt: ViewModifier {
    @ObservedObject private var store = CollectionStore.shared
    @State private var name = ""
    func body(content: Content) -> some View {
        content.alert("New collection", isPresented: Binding(
            get: { store.pendingNewFor != nil },
            set: { if !$0 { store.pendingNewFor = nil } })) {
            TextField("Name", text: $name)
            Button("Create") {
                if let t = store.pendingNewFor { store.create(name: name, with: t) }
                name = ""; store.pendingNewFor = nil
            }
            Button("Cancel", role: .cancel) { name = ""; store.pendingNewFor = nil }
        }
    }
}

extension View {
    /// Apply once on a screen that shows AddToCollectionMenu (e.g. inside a context menu).
    func newCollectionPrompt() -> some View { modifier(NewCollectionPrompt()) }
}
