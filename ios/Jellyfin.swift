import SwiftUI

// MARK: - Jellyfin / Emby media-server sources (Infuse-style)
//
// Both servers expose the same "MediaBrowser" REST family, so one client covers them.
// Secrets (server URL, user id, access token) live in the Keychain under
// "net.lycro.stremiooled.mediaservers"; the display list (name, kind, user name) lives in UserDefaults.
//
// Limitations:
// - Plain http:// servers need an App Transport Security exception in Info.plist (NSAllowsLocalNetworking
//   covers LAN IPs / .local names); https works as is.
// - Playback is a static direct stream (no server transcoding), so the file's codec must be one AVPlayer plays.
// - Cinema is opened with videoID nil (so it never writes into the Stremio library), which means it does not
//   seek to the server's resume point; the start position comes from the episode/movie start.
// - Progress goes back to the server from the player's .oledPlayback notifications (start / every 10s / stop).

private let msAccent = Color(red: 207.0/255, green: 16.0/255, blue: 43.0/255)

struct MediaServer: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var kind: String      // "Jellyfin" or "Emby"
    var userName: String
}

private struct MediaServerSecret: Codable {
    var url: String
    var userID: String
    var token: String
}

@MainActor final class MediaServerStore: ObservableObject {
    static let shared = MediaServerStore()
    private static let listKey = "mediaservers.list"
    private let keychain = KeychainStorage(service: "net.lycro.stremiooled.mediaservers")
    @Published private(set) var servers: [MediaServer] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.listKey),
           let list = try? JSONDecoder().decode([MediaServer].self, from: data) { servers = list }
    }

    nonisolated static var deviceID: String {
        let key = "mediaservers.deviceId"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }

    func client(for server: MediaServer) -> MSClient? {
        guard let data = keychain.data(server.id),
              let secret = try? JSONDecoder().decode(MediaServerSecret.self, from: data),
              let url = URL(string: secret.url) else { return nil }
        return MSClient(base: url, userID: secret.userID, token: secret.token)
    }

    func add(_ server: MediaServer, client: MSClient) {
        let secret = MediaServerSecret(url: client.base.absoluteString, userID: client.userID, token: client.token)
        keychain.set(try? JSONEncoder().encode(secret), server.id)
        servers.append(server)
        save()
    }

    func remove(_ server: MediaServer) {
        if let client = client(for: server) { Task { await client.logout() } }
        keychain.set(nil, server.id)
        servers.removeAll { $0.id == server.id }
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(servers), forKey: Self.listKey)
    }
}

// MARK: - REST client

struct MSItem: Identifiable, Hashable {
    let id: String
    let name: String
    let type: String
    let overview: String?
    let imageTag: String?
    let aspect: Double?
    let seriesName: String?
    let seriesID: String?
    let season: Int?
    let episode: Int?
    let year: Int?
    let runTimeTicks: Int64?
    let positionTicks: Int64?

    init?(_ raw: Any) {
        guard let o = raw as? [String:Any], let id = o["Id"] as? String else { return nil }
        self.id = id
        name = o["Name"] as? String ?? "Untitled"
        type = o["Type"] as? String ?? (o["CollectionType"] as? String ?? "")
        overview = o["Overview"] as? String
        imageTag = (o["ImageTags"] as? [String:String])?["Primary"]
        aspect = (o["PrimaryImageAspectRatio"] as? NSNumber)?.doubleValue
        seriesName = o["SeriesName"] as? String
        seriesID = o["SeriesId"] as? String
        season = (o["ParentIndexNumber"] as? NSNumber)?.intValue
        episode = (o["IndexNumber"] as? NSNumber)?.intValue
        year = (o["ProductionYear"] as? NSNumber)?.intValue
        runTimeTicks = (o["RunTimeTicks"] as? NSNumber)?.int64Value
        positionTicks = ((o["UserData"] as? [String:Any])?["PlaybackPositionTicks"] as? NSNumber)?.int64Value
    }

    var isFolderLike: Bool { type == "Series" || type == "Season" }
    var progress: Double? {
        guard let p = positionTicks, let r = runTimeTicks, p > 0, r > 0 else { return nil }
        return min(1, Double(p) / Double(r))
    }
    var episodeLine: String? {
        guard type == "Episode" else { return nil }
        if let s = season, let e = episode { return "S\(s)E\(e) - \(name)" }
        return name
    }
}

struct MSClient {
    let base: URL
    let userID: String
    let token: String
    private static let session = URLSession(configuration: .ephemeral)

    static func authHeader(token: String?) -> String {
        var h = "MediaBrowser Client=\"stremio\", Device=\"iPhone\", DeviceId=\"\(MediaServerStore.deviceID)\", Version=\"1.0\""
        if let token { h += ", Token=\"\(token)\"" }
        return h
    }

    static func normalize(_ text: String) -> URL? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), let scheme = url.scheme, ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return url
    }

    private static func request(_ url: URL, method: String = "GET", body: [String:Any]? = nil, token: String?) async throws -> Any? {
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue(authHeader(token: token), forHTTPHeaderField: "X-Emby-Authorization")
        req.setValue(authHeader(token: token), forHTTPHeaderField: "Authorization")
        if let token { req.setValue(token, forHTTPHeaderField: "X-Emby-Token") }
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "MediaServer", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey:
                http.statusCode == 401 ? "Wrong username or password." : "Server returned HTTP \(http.statusCode)."])
        }
        return data.isEmpty ? nil : try? JSONSerialization.jsonObject(with: data)
    }

    /// Logs in and returns the client plus server name and product ("Jellyfin" / "Emby").
    static func authenticate(url: URL, username: String, password: String) async throws -> (MSClient, String, String) {
        // Emby historically also wanted "Password"; Jellyfin uses "Pw". Sending both is accepted by each.
        let raw = try await request(url.appendingPathComponent("Users/AuthenticateByName"), method: "POST",
                                    body: ["Username": username, "Pw": password, "Password": password], token: nil)
        guard let o = raw as? [String:Any], let token = o["AccessToken"] as? String,
              let user = o["User"] as? [String:Any], let uid = user["Id"] as? String else {
            throw NSError(domain: "MediaServer", code: 0, userInfo: [NSLocalizedDescriptionKey: "Unexpected login response."])
        }
        var name = url.host ?? "Media server", kind = "Jellyfin"
        if let info = try? await request(url.appendingPathComponent("System/Info/Public"), token: nil) as? [String:Any] {
            if let n = info["ServerName"] as? String, !n.isEmpty { name = n }
            let product = (info["ProductName"] as? String ?? "").lowercased()
            kind = product.contains("jellyfin") ? "Jellyfin" : (product.isEmpty ? "Jellyfin" : "Emby")
        }
        return (MSClient(base: url, userID: uid, token: token), name, kind)
    }

    func url(_ path: String, _ query: [String:String] = [:]) -> URL {
        var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return c.url!
    }

    func items(_ path: String, _ query: [String:String] = [:]) async throws -> [MSItem] {
        let raw = try await Self.request(url(path, query), token: token)
        let list = (raw as? [String:Any])?["Items"] as? [Any] ?? []
        return list.compactMap(MSItem.init)
    }

    func libraries() async throws -> [MSItem] { try await items("Users/\(userID)/Views") }

    func libraryItems(_ parent: String) async throws -> [MSItem] {
        try await items("Users/\(userID)/Items", ["ParentId": parent, "Recursive": "true",
            "IncludeItemTypes": "Movie,Series,Playlist", "Fields": "Overview,PrimaryImageAspectRatio",
            "SortBy": "SortName", "SortOrder": "Ascending"])
    }

    func playlist(_ id: String) async throws -> [MSItem] {
        var result = [MSItem]()
        var seenPages = Set<String>()
        while true {
            try Task.checkCancellation()
            let parameters = ["UserId":userID,"StartIndex":String(result.count),"Limit":"100"]
            let raw = try await Self.request(url("Playlists/\(id)/Items",parameters),token:token)
            guard let json = raw as? [String:Any], let page = json["Items"] as? [Any] else { throw URLError(.cannotParseResponse) }
            let parsed = page.compactMap(MSItem.init)
            guard parsed.count == page.count else { throw URLError(.cannotParseResponse) }
            if parsed.isEmpty {
                if let count = json["TotalRecordCount"] as? Int, result.count < count { throw URLError(.badServerResponse) }
                break
            }
            guard seenPages.insert(parsed.map { $0.id }.joined(separator:",")).inserted else { throw URLError(.badServerResponse) }
            result += parsed
            if let count = json["TotalRecordCount"] as? Int, result.count >= count { break }
        }
        return result.filter { $0.type == "Movie" || $0.type == "Episode" || $0.type == "Video" }
    }

    func resume() async throws -> [MSItem] {
        try await items("Users/\(userID)/Items/Resume", ["Limit": "20", "MediaTypes": "Video",
            "Fields": "Overview,PrimaryImageAspectRatio"])
    }

    func seasons(_ series: String) async throws -> [MSItem] {
        try await items("Shows/\(series)/Seasons", ["userId": userID])
    }

    func episodes(_ series: String, season: String) async throws -> [MSItem] {
        try await items("Shows/\(series)/Episodes", ["userId": userID, "seasonId": season, "Fields": "Overview"])
    }

    func image(_ id: String, height: Int = 450, tag: String? = nil) -> URL {
        var query = ["maxHeight": String(height), "quality": "90", "api_key": token]
        query["tag"] = tag
        return url("Items/\(id)/Images/Primary",query)
    }

    func streamURL(_ id: String) -> URL {
        url("Videos/\(id)/stream", ["static": "true", "api_key": token, "deviceId": MediaServerStore.deviceID])
    }

    func report(_ endpoint: String, item: String, ticks: Int64, paused: Bool = false) async {
        let body: [String:Any] = ["ItemId": item, "PositionTicks": ticks, "IsPaused": paused,
                                  "CanSeek": true, "PlayMethod": "DirectStream"]
        _ = try? await Self.request(url("Sessions/\(endpoint)"), method: "POST", body: body, token: token)
    }

    func logout() async {
        _ = try? await Self.request(url("Sessions/Logout"), method: "POST", token: token)
    }
}

// MARK: - Progress reporter

/// Listens to the player's .oledPlayback snapshots for one item and mirrors them to the server.
@MainActor fileprivate final class MSProgressReporter {
    private let client: MSClient
    private let itemID: String
    private let title: String
    private var observer: NSObjectProtocol?
    private var lastTicks: Int64 = 0
    private var lastSent = Date.distantPast
    private var stopped = false

    init(client: MSClient, itemID: String, title: String, startTicks: Int64) {
        self.client = client; self.itemID = itemID; self.title = title; lastTicks = startTicks
    }

    func start() {
        let c = client, id = itemID, t = lastTicks
        Task { await c.report("Playing", item: id, ticks: t) }
        observer = NotificationCenter.default.addObserver(forName: .oledPlayback, object: nil, queue: .main) { [weak self] note in
            guard let snap = note.object as? PlaybackSnapshot else { return }
            Task { @MainActor in self?.handle(snap) }
        }
    }

    private func handle(_ snap: PlaybackSnapshot) {
        guard !stopped, snap.videoID == nil, snap.mediaTitle == title else { return }
        lastTicks = Int64(max(0, snap.position) * 10_000_000)
        let c = client, id = itemID, ticks = lastTicks
        switch snap.phase {
        case .stopped: finish()
        case .paused, .playing:
            guard Date().timeIntervalSince(lastSent) >= 10 else { return }
            lastSent = Date()
            let paused = snap.phase == .paused
            Task { await c.report("Playing/Progress", item: id, ticks: ticks, paused: paused) }
        case .buffering: break
        }
    }

    func finish() {
        guard !stopped else { return }
        stopped = true
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        let c = client, id = itemID, ticks = lastTicks
        Task { await c.report("Playing/Stopped", item: id, ticks: ticks) }
    }
}

private struct MSPlayback: Identifiable {
    let id = UUID()
    let item: MSItem
    let client: MSClient
}

/// Presents Cinema for a server item and runs the progress reporter around it.
private struct MSPlayerHost: View {
    let playback: MSPlayback
    @EnvironmentObject private var profile: Profile
    @State private var reporter: MSProgressReporter?

    private var title: String { playback.item.seriesName ?? playback.item.name }

    var body: some View {
        let item = playback.item, client = playback.client
        Cinema(source: Source(name: "Jellyfin", url: client.streamURL(item.id)), videoID: nil,
               mediaTitle: title, mediaType: item.type == "Episode" ? "series" : "movie",
               showName: item.seriesName, episodeTitle: item.episodeLine,
               poster: client.image(item.seriesID ?? item.id), onEnd: {})
            .environmentObject(profile)
            .onAppear {
                guard reporter == nil else { return }
                let r = MSProgressReporter(client: client, itemID: item.id, title: title, startTicks: 0)
                reporter = r
                r.start()
            }
            .onDisappear { reporter?.finish() }
    }
}

// MARK: - Views

struct MediaServersView: View {
    @StateObject private var store = MediaServerStore.shared
    @State private var adding = false

    var body: some View {
        List {
            if store.servers.isEmpty {
                Text("Add a Jellyfin or Emby server to browse and stream your own library.")
                    .foregroundColor(.gray).listRowBackground(Color.black)
            }
            ForEach(store.servers) { server in
                NavigationLink {
                    MSServerView(server: server, client: store.client(for: server))
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "server.rack").foregroundColor(msAccent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(server.name).foregroundColor(.white)
                            Text("\(server.kind) - \(server.userName)").font(.caption).foregroundColor(.gray)
                        }
                    }
                }
                .listRowBackground(Color(white: 0.07))
            }
            .onDelete { idx in idx.map { store.servers[$0] }.forEach(store.remove) }
        }
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Media servers")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { adding = true } label: { Image(systemName: "plus") }.tint(msAccent)
            }
        }
        .sheet(isPresented: $adding) { MSAddServerView(store: store) }
        .preferredColorScheme(.dark)
    }
}

private struct MSAddServerView: View {
    @ObservedObject var store: MediaServerStore
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("http://192.168.1.10:8096", text: $address)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password)
                } footer: {
                    Text("Jellyfin and Emby both work. The password is only sent to the server; the app stores the access token in the Keychain.")
                }
                .listRowBackground(Color(white: 0.07))
                if let error {
                    Text(error).foregroundColor(msAccent).listRowBackground(Color.black)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Add server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("Sign in", action: signIn).disabled(address.isEmpty || username.isEmpty)
                    }
                }
            }
        }
        .tint(msAccent)
        .preferredColorScheme(.dark)
    }

    private func signIn() {
        guard let url = MSClient.normalize(address) else { error = "That doesn't look like a server address."; return }
        busy = true; error = nil
        Task {
            do {
                let (client, name, kind) = try await MSClient.authenticate(url: url, username: username, password: password)
                store.add(MediaServer(id: UUID().uuidString, name: name, kind: kind, userName: username), client: client)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

private struct MSServerView: View {
    let server: MediaServer
    let client: MSClient?
    @State private var libraries: [MSItem] = []
    @State private var resume: [MSItem] = []
    @State private var error: String?
    @State private var playing: MSPlayback?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let error { Text(error).foregroundColor(msAccent).padding(.horizontal) }
                if let client, !resume.isEmpty {
                    Text("Continue watching").font(.headline).foregroundColor(.white).padding(.horizontal)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(resume) { item in
                                Button { playing = MSPlayback(item: item, client: client) } label: {
                                    MSResumeCard(item: item, client: client)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                if let client {
                    Text("Libraries").font(.headline).foregroundColor(.white).padding(.horizontal)
                    VStack(spacing: 1) {
                        ForEach(libraries) { lib in
                            NavigationLink { MSLibraryView(library: lib, client: client) } label: {
                                HStack {
                                    Text(lib.name).foregroundColor(.white)
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundColor(.gray)
                                }
                                .padding().background(Color(white: 0.07))
                            }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12)).padding(.horizontal)
                }
            }
            .padding(.vertical)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(server.name)
        .refreshable { await load() }
        .task { await load() }
        .fullScreenCover(item: $playing, onDismiss: { Task { await load() } }) { MSPlayerHost(playback: $0) }
    }

    private func load() async {
        guard let client else { error = "Missing credentials. Remove and re-add this server."; return }
        do {
            async let libs = client.libraries()
            async let res = client.resume()
            libraries = try await libs
            resume = (try? await res) ?? []
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}

private struct MSResumeCard: View {
    let item: MSItem
    let client: MSClient

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AsyncImage(url: client.image(item.id, height: 300)) { $0.resizable().scaledToFill() } placeholder: { Color(white: 0.1) }
                .frame(width: 200, height: 112).clipped()
                .overlay(alignment: .bottomLeading) {
                    if let p = item.progress {
                        GeometryReader { g in
                            Rectangle().fill(msAccent).frame(width: g.size.width * p, height: 3)
                                .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            Text(item.seriesName ?? item.name).font(.subheadline).foregroundColor(.white).lineLimit(1)
            if let line = item.episodeLine { Text(line).font(.caption).foregroundColor(.gray).lineLimit(1) }
        }
        .frame(width: 200)
    }
}

private struct MSPosterCell: View {
    let item: MSItem
    let client: MSClient

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            AsyncImage(url: client.image(item.id,tag:item.imageTag)) { $0.resizable().scaledToFill() } placeholder: {
                ZStack { Color(white: 0.1); Text(item.name).font(.caption2).foregroundColor(.gray).padding(4) }
            }
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottom) {
                if let p = item.progress {
                    GeometryReader { g in
                        Rectangle().fill(msAccent).frame(width: g.size.width * p, height: 3)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
            Text(item.name).font(.caption).foregroundColor(.white).lineLimit(1)
            if let y = item.year { Text(String(y)).font(.caption2).foregroundColor(.gray) }
        }
    }
}

private struct MSLibraryView: View {
    let library: MSItem
    let client: MSClient
    @State private var items: [MSItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var query = ""
    @State private var playing: MSPlayback?

    private func fetchLibrary() async {
        do {
            if library.type == "Playlist" { items = try await client.playlist(library.id) }
            else { items = try await client.libraryItems(library.id) }
            error = nil
        } catch { self.error = "Could not load this collection. Pull to retry." }
        loading = false
    }
    private var shown: [MSItem] {
        query.isEmpty ? items : items.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        ScrollView {
            if loading { ProgressView().padding(.top, 40) }
            if let error { Text(error).foregroundColor(msAccent).padding() }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 12)], spacing: 16) {
                ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
                    if item.type == "Playlist" {
                        NavigationLink { MSLibraryView(library:item,client:client) } label: {
                            MSPosterCell(item:item,client:client)
                        }.buttonStyle(.plain)
                    } else if item.type == "Series" {
                        NavigationLink { MSSeriesView(series: item, client: client) } label: {
                            MSPosterCell(item: item, client: client)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button { playing = MSPlayback(item: item, client: client) } label: {
                            MSPosterCell(item: item, client: client)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding()
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(library.name)
        .searchable(text: $query)
        .task {
            guard items.isEmpty else { return }
            await fetchLibrary()
        }
        .refreshable { await fetchLibrary() }
        .toolbar {
            if library.type == "Playlist" && !items.isEmpty {
                Button { items.shuffle() } label: { Label("Shuffle playlist",systemImage:"shuffle") }
            }
        }
        .fullScreenCover(item: $playing) { MSPlayerHost(playback: $0) }
    }
}

private struct MSSeriesView: View {
    let series: MSItem
    let client: MSClient
    @State private var seasons: [MSItem] = []
    @State private var season: String?
    @State private var episodes: [MSItem] = []
    @State private var error: String?
    @State private var playing: MSPlayback?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    AsyncImage(url: client.image(series.id)) { $0.resizable().scaledToFill() } placeholder: { Color(white: 0.1) }
                        .frame(width: 110, height: 165).clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(series.name).font(.title3.bold()).foregroundColor(.white)
                        if let y = series.year { Text(String(y)).foregroundColor(.gray) }
                        if let o = series.overview { Text(o).font(.caption).foregroundColor(.gray).lineLimit(7) }
                    }
                }
                .padding(.horizontal)
                if let error { Text(error).foregroundColor(msAccent).padding(.horizontal) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(seasons) { s in
                            Button(s.name) { Task { await select(s.id) } }
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .background(Capsule().fill(season == s.id ? msAccent : Color(white: 0.12)))
                                .foregroundColor(.white)
                        }
                    }
                    .padding(.horizontal)
                }
                LazyVStack(spacing: 12) {
                    ForEach(episodes) { ep in
                        Button { playing = MSPlayback(item: ep, client: client) } label: { episodeRow(ep) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
            .padding(.vertical)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(series.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard seasons.isEmpty else { return }
            do {
                seasons = try await client.seasons(series.id)
                if let first = seasons.first { await select(first.id) }
            } catch { self.error = error.localizedDescription }
        }
        .fullScreenCover(item: $playing, onDismiss: { if let s = season { Task { await select(s) } } }) {
            MSPlayerHost(playback: $0)
        }
    }

    private func episodeRow(_ ep: MSItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AsyncImage(url: client.image(ep.id, height: 240)) { $0.resizable().scaledToFill() } placeholder: { Color(white: 0.1) }
                .frame(width: 140, height: 79).clipped()
                .overlay(alignment: .bottomLeading) {
                    if let p = ep.progress {
                        GeometryReader { g in
                            Rectangle().fill(msAccent).frame(width: g.size.width * p, height: 3)
                                .frame(maxHeight: .infinity, alignment: .bottom)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 4) {
                Text(ep.episode.map { "\($0). \(ep.name)" } ?? ep.name).font(.subheadline).foregroundColor(.white).lineLimit(2)
                if let o = ep.overview { Text(o).font(.caption).foregroundColor(.gray).lineLimit(3) }
            }
            Spacer(minLength: 0)
        }
    }

    private func select(_ id: String) async {
        season = id
        do { episodes = try await client.episodes(series.id, season: id) } catch { self.error = error.localizedDescription }
    }
}
