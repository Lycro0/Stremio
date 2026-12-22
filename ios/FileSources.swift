import SwiftUI
import UniformTypeIdentifiers
import Security

// Infuse-style file sources: local imported files, WebDAV servers, plain HTTP directory listings.

private let fsAccent = Color(red: 207.0/255, green: 16.0/255, blue: 43.0/255)

// MARK: - Local imported files

enum ImportedFiles {
    static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "mkv", "avi", "webm", "ts", "m2ts", "mts",
                                               "wmv", "flv", "mpg", "mpeg", "3gp", "ogv", "vob", "divx"]

    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Imported", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func isVideo(_ name: String) -> Bool {
        videoExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// Copies a file (security-scoped if needed) into Imported, returns the new URL.
    @discardableResult
    static func importFile(_ src: URL) throws -> URL {
        let scoped = src.startAccessingSecurityScopedResource()
        defer { if scoped { src.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        var dest = folder.appendingPathComponent(src.lastPathComponent)
        if src.standardizedFileURL == dest.standardizedFileURL { return dest }
        let stem = src.deletingPathExtension().lastPathComponent, ext = src.pathExtension
        var n = 1
        while fm.fileExists(atPath: dest.path) {
            n += 1
            dest = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
        }
        try fm.copyItem(at: src, to: dest)
        return dest
    }

    static func list() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        return items.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func size(_ url: URL) -> String {
        let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

// MARK: - Keychain

enum WebDAVKeychain {
    static let service = "net.lycro.stremiooled.webdav"

    static func set(_ password: String, account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(password.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete(account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
    }
}

// MARK: - Server model

struct FileServer: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case webdav, http }
    var id = UUID()
    var kind: Kind
    var name: String
    var url: String
    var user: String = ""

    var password: String { WebDAVKeychain.get(account: id.uuidString) ?? "" }
    var baseURL: URL? { URL(string: url.trimmingCharacters(in: .whitespaces)) }

    var authHeader: String? {
        guard !user.isEmpty else { return nil }
        return "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
    }

    /// URL with user:pass embedded. KSPlayer's KSOptions supports custom headers, but Player.swift
    /// builds its own KSOptions, so we pass credentials in the URL: both AVPlayer (KSAVPlayer) and
    /// FFmpeg's http protocol (KSMEPlayer) honor userinfo for Basic auth. We also seed the shared
    /// URLCredentialStorage so AVFoundation can answer challenges (Digest included).
    func playableURL(_ file: URL) -> URL {
        guard !user.isEmpty, var c = URLComponents(url: file, resolvingAgainstBaseURL: false) else { return file }
        c.user = user
        c.password = password
        if let host = c.host {
            let space = URLProtectionSpace(host: host, port: c.port ?? (c.scheme == "https" ? 443 : 80),
                                           protocol: c.scheme, realm: nil, authenticationMethod: nil)
            URLCredentialStorage.shared.setDefaultCredential(
                URLCredential(user: user, password: password, persistence: .forSession), for: space)
        }
        return c.url ?? file
    }
}

@MainActor final class FileServerStore: ObservableObject {
    static let shared = FileServerStore()
    private let key = "fileSources.servers"
    @Published var servers: [FileServer] = [] {
        didSet { if let d = try? JSONEncoder().encode(servers) { UserDefaults.standard.set(d, forKey: key) } }
    }

    init() {
        if let d = UserDefaults.standard.data(forKey: key),
           let s = try? JSONDecoder().decode([FileServer].self, from: d) { servers = s }
    }

    func save(_ server: FileServer, password: String) {
        if !server.user.isEmpty { WebDAVKeychain.set(password, account: server.id.uuidString) }
        else { WebDAVKeychain.delete(account: server.id.uuidString) }
        if let i = servers.firstIndex(where: { $0.id == server.id }) { servers[i] = server } else { servers.append(server) }
    }

    func remove(_ server: FileServer) {
        WebDAVKeychain.delete(account: server.id.uuidString)
        servers.removeAll { $0.id == server.id }
    }
}

// MARK: - Remote listing

struct RemoteEntry: Identifiable, Hashable {
    var id: URL { url }
    let name: String, url: URL, isFolder: Bool
    let size: Int64?
}

enum RemoteBrowser {
    static func list(_ server: FileServer, at url: URL) async throws -> [RemoteEntry] {
        switch server.kind {
        case .webdav: return try await propfind(server, url)
        case .http: return try await autoindex(server, url)
        }
    }

    private static func request(_ server: FileServer, _ url: URL, method: String = "GET") -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.httpMethod = method
        if let auth = server.authHeader { r.setValue(auth, forHTTPHeaderField: "Authorization") }
        return r
    }

    private static func check(_ resp: URLResponse) throws {
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            throw NSError(domain: "FileSources", code: h.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "Server returned HTTP \(h.statusCode)"])
        }
    }

    static func propfind(_ server: FileServer, _ url: URL) async throws -> [RemoteEntry] {
        var r = request(server, url, method: "PROPFIND")
        r.setValue("1", forHTTPHeaderField: "Depth")
        r.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data("""
        <?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop>\
        <d:displayname/><d:resourcetype/><d:getcontentlength/></d:prop></d:propfind>
        """.utf8)
        let (data, resp) = try await URLSession.shared.data(for: r)
        try check(resp)
        let parser = PropfindParser()
        let xml = XMLParser(data: data)
        xml.shouldProcessNamespaces = true
        xml.delegate = parser
        xml.parse()
        let selfPath = url.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return parser.items.compactMap { item -> RemoteEntry? in
            guard let u = URL(string: item.href, relativeTo: url)?.absoluteURL else { return nil }
            let p = u.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if p == selfPath || p.removingPercentEncoding == selfPath.removingPercentEncoding { return nil }
            let name = item.name.isEmpty ? (u.lastPathComponent.removingPercentEncoding ?? u.lastPathComponent) : item.name
            return RemoteEntry(name: name, url: u, isFolder: item.folder, size: item.size)
        }.sorted(by: order)
    }

    static func autoindex(_ server: FileServer, _ url: URL) async throws -> [RemoteEntry] {
        let (data, resp) = try await URLSession.shared.data(for: request(server, url))
        try check(resp)
        let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let regex = try NSRegularExpression(pattern: "<a\\s[^>]*href\\s*=\\s*[\"']([^\"']+)[\"']", options: [.caseInsensitive])
        var seen = Set<URL>(), out: [RemoteEntry] = []
        let base = url.absoluteString.hasSuffix("/") ? url : url.appendingPathComponent("")
        for m in regex.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let range = Range(m.range(at: 1), in: html) else { continue }
            let href = String(html[range]).replacingOccurrences(of: "&amp;", with: "&")
            if href.hasPrefix("?") || href.hasPrefix("#") || href.hasPrefix("mailto:") || href.hasPrefix("javascript:") { continue }
            if href == "../" || href == ".." || href == "/" { continue }
            guard let u = URL(string: href, relativeTo: base)?.absoluteURL,
                  u.host == base.host, u.path.hasPrefix(base.path), u.path != base.path, !seen.contains(u) else { continue }
            seen.insert(u)
            let folder = href.hasSuffix("/")
            let name = u.lastPathComponent.removingPercentEncoding ?? u.lastPathComponent
            out.append(RemoteEntry(name: name, url: u, isFolder: folder, size: nil))
        }
        return out.sorted(by: order)
    }

    private static func order(_ a: RemoteEntry, _ b: RemoteEntry) -> Bool {
        if a.isFolder != b.isFolder { return a.isFolder }
        return a.name.localizedStandardCompare(b.name) == .orderedAscending
    }
}

private final class PropfindParser: NSObject, XMLParserDelegate {
    struct Item { var href = "", name = "", folder = false, size: Int64? }
    var items: [Item] = []
    private var current: Item?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        switch name {
        case "response": current = Item()
        case "collection": current?.folder = true
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "href": if current?.href.isEmpty == true { current?.href = t }
        case "displayname": current?.name = t
        case "getcontentlength": current?.size = Int64(t)
        case "response": if let c = current { items.append(c) }; current = nil
        default: break
        }
        text = ""
    }
}

// MARK: - Views

struct FileSourcesView: View {
    @StateObject private var store = FileServerStore.shared
    @State private var files: [URL] = []
    @State private var importing = false
    @State private var playing: Source?
    @State private var editing: FileServer?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Button { importing = true } label: { Label("Import Video Files", systemImage: "square.and.arrow.down") }
                ForEach(files, id: \.self) { f in
                    Button { playing = Source(name: f.lastPathComponent, url: f) } label: {
                        HStack {
                            Image(systemName: "film").foregroundColor(fsAccent)
                            VStack(alignment: .leading) {
                                Text(f.lastPathComponent).foregroundColor(.white).lineLimit(2)
                                Text(ImportedFiles.size(f)).font(.caption).foregroundColor(.gray)
                            }
                        }
                    }
                }
                .onDelete { idx in
                    for i in idx { try? FileManager.default.removeItem(at: files[i]) }
                    reload()
                }
            } header: { Text("Files on this iPhone") } footer: {
                Text("You can also share videos to stremio from Files, AirDrop or other apps.")
            }

            Section("Network Shares") {
                ForEach(store.servers) { s in
                    NavigationLink {
                        if let u = s.baseURL { RemoteFolderView(server: s, url: u, title: s.name) }
                        else { Text("Invalid URL").foregroundColor(.gray) }
                    } label: {
                        Label {
                            VStack(alignment: .leading) {
                                Text(s.name).foregroundColor(.white)
                                Text("\(s.kind == .webdav ? "WebDAV" : "HTTP") - \(s.url)").font(.caption).foregroundColor(.gray).lineLimit(1)
                            }
                        } icon: { Image(systemName: s.kind == .webdav ? "server.rack" : "globe").foregroundColor(fsAccent) }
                    }
                    .swipeActions {
                        Button(role: .destructive) { store.remove(s) } label: { Label("Delete", systemImage: "trash") }
                        Button { editing = s } label: { Label("Edit", systemImage: "pencil") }
                    }
                }
                Button { editing = FileServer(kind: .webdav, name: "", url: "https://") } label: {
                    Label("Add WebDAV Server", systemImage: "plus.circle")
                }
                Button { editing = FileServer(kind: .http, name: "", url: "http://") } label: {
                    Label("Add HTTP Directory", systemImage: "plus.circle")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("File Sources")
        .onAppear(perform: reload)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .video, .audiovisualContent],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                for u in urls { do { try ImportedFiles.importFile(u) } catch { self.error = error.localizedDescription } }
                reload()
            case .failure(let e): error = e.localizedDescription
            }
        }
        .sheet(item: $editing) { s in ServerEditor(server: s) { saved, pw in store.save(saved, password: pw) } }
        .fullScreenCover(item: $playing) { src in Cinema(source: src, videoID: nil, mediaTitle: src.name) {} }
        .alert("Error", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(error ?? "") }
    }

    private func reload() { files = ImportedFiles.list() }
}

private struct ServerEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var server: FileServer
    @State private var password = ""
    let onSave: (FileServer, String) -> Void

    init(server: FileServer, onSave: @escaping (FileServer, String) -> Void) {
        _server = State(initialValue: server)
        _password = State(initialValue: server.password)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: $server.kind) {
                        Text("WebDAV").tag(FileServer.Kind.webdav)
                        Text("HTTP Directory").tag(FileServer.Kind.http)
                    }
                    TextField("Name", text: $server.name)
                    TextField("URL", text: $server.url)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("Login (optional)") {
                    TextField("Username", text: $server.user).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(server.name.isEmpty ? "New Server" : server.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var s = server
                        if s.name.trimmingCharacters(in: .whitespaces).isEmpty { s.name = s.baseURL?.host ?? "Server" }
                        onSave(s, password)
                        dismiss()
                    }.disabled(server.baseURL?.host == nil)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct RemoteFolderView: View {
    let server: FileServer
    let url: URL
    let title: String
    @State private var entries: [RemoteEntry] = []
    @State private var loading = true
    @State private var error: String?
    @State private var playing: Source?

    var body: some View {
        List {
            if let error { Text(error).foregroundColor(.gray) }
            ForEach(entries) { e in
                if e.isFolder {
                    NavigationLink { RemoteFolderView(server: server, url: e.url, title: e.name) } label: {
                        Label(e.name, systemImage: "folder.fill")
                    }
                } else if ImportedFiles.isVideo(e.name) {
                    Button { playing = Source(name: e.name, url: server.playableURL(e.url)) } label: {
                        HStack {
                            Image(systemName: "film").foregroundColor(fsAccent)
                            VStack(alignment: .leading) {
                                Text(e.name).foregroundColor(.white).lineLimit(2)
                                if let s = e.size {
                                    Text(ByteCountFormatter.string(fromByteCount: s, countStyle: .file)).font(.caption).foregroundColor(.gray)
                                }
                            }
                        }
                    }
                } else {
                    Label(e.name, systemImage: "doc").foregroundColor(.gray)
                }
            }
        }
        .overlay { if loading { ProgressView() } }
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .fullScreenCover(item: $playing) { src in Cinema(source: src, videoID: nil, mediaTitle: src.name) {} }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do { entries = try await RemoteBrowser.list(server, at: url); error = nil }
        catch { self.error = error.localizedDescription }
    }
}
