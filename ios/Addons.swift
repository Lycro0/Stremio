import SwiftUI

/// Manifest-resource categories used by the filter chips.
private enum AddonFilter: String, CaseIterable, Identifiable {
    case all = "All", streams = "Streams", catalogs = "Catalogs", subtitles = "Subtitles", metadata = "Metadata"
    var id: String { rawValue }
    var resource: String? {
        switch self {
        case .all: return nil
        case .streams: return "stream"
        case .catalogs: return "catalog"
        case .subtitles: return "subtitles"
        case .metadata: return "meta"
        }
    }
    func matches(_ addon: Addon) -> Bool {
        guard let resource else { return true }
        return addon.resources.contains(resource)
    }
}

/// Times a GET of an add-on manifest (or legacy transport) and reports ms or an error.
enum AddonHealth {
    static func check(_ raw: String) async -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("stremio://") { text = "https://" + text.dropFirst("stremio://".count) }
        guard let url = URL(string: text), url.scheme == "https" || url.scheme == "http", url.host != nil else {
            return "Unsupported link"
        }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        let start = Date()
        do {
            let (data, response) = try await API.session.data(for: request)
            let ms = Int(Date().timeIntervalSince(start) * 1000)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return "HTTP \(http.statusCode) · \(ms) ms"
            }
            if !Addon.isLegacyTransport(text), !((try? JSONSerialization.jsonObject(with: data)) is [String: Any]) {
                return "Invalid manifest · \(ms) ms"
            }
            return "OK · \(ms) ms"
        } catch {
            if (error as? URLError)?.code == .timedOut { return "Timed out" }
            return "Unable to connect"
        }
    }
}

struct Addons: View {
    @EnvironmentObject private var profile: Profile
    @Environment(\.openURL) private var openURL
    @State private var refreshing = false
    @State private var tab = 0
    @State private var community = [Addon]()
    @State private var communityRecords = [API.Object]()
    @State private var communityState = ""
    @State private var link = ""
    @State private var adding = false
    @State private var working = Set<String>()
    @State private var notice = ""
    @State private var pendingRemoval: Addon?
    @State private var query = ""
    @State private var filter = AddonFilter.all
    @State private var editMode = EditMode.inactive
    @State private var draft = [Addon]()
    @State private var savingOrder = false
    @State private var details: AddonDetailItem?
    @State private var health = [String: String]()
    private let accent = NetflixTheme.accent

    private var reordering: Bool { editMode == .active }

    var body: some View {
        List {
            Picker("Add-ons", selection:$tab) {
                Text("Installed").tag(0)
                Text("Community").tag(1)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.black)
            .disabled(reordering)
            if !reordering {
                if adding { installField }
                searchField
                filterChips
            }
            if !profile.error.isEmpty { Text(profile.error).foregroundColor(.red).listRowBackground(Color.black) }
            if !notice.isEmpty { Text(notice).font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.black) }
            if tab == 0 {
                if reordering { reorderList } else { installedList }
            } else { communityList }
        }
        .listStyle(.plain)
        .environment(\.editMode, $editMode)
        .navigationTitle("Add-ons")
        .scrollContentBackground(.hidden).background(Color.black)
        .refreshable { if !reordering { await refresh() } }
        .task(id:tab) { if tab == 1 && community.isEmpty { await loadCommunity() } }
        .toolbar {
            ToolbarItemGroup(placement:.navigationBarTrailing) {
                if tab == 0 && profile.signedIn && profile.installed.count > 1 {
                    if reordering {
                        Button("Cancel") { editMode = .inactive; draft = [] }.disabled(savingOrder)
                        Button("Save") { Task { await saveOrder() } }.disabled(savingOrder).tint(accent)
                    } else {
                        Button { draft = profile.installed; editMode = .active } label: {
                            Label("Reorder",systemImage:"arrow.up.arrow.down")
                        }
                    }
                }
                if !reordering {
                    Button {
                        adding.toggle()
                        if !adding { link = "" }
                    } label: {
                        Label(adding ? "Close installer" : "Install from URL", systemImage: adding ? "xmark" : "plus")
                    }.disabled(!profile.signedIn)
                    Button { Task { await refresh() } } label: { Label("Refresh",systemImage:"arrow.clockwise") }
                        .disabled(refreshing || (tab == 0 && !profile.signedIn))
                }
            }
        }
        .confirmationDialog("Uninstall add-on?", isPresented:Binding(get:{ pendingRemoval != nil }, set:{ if !$0 { pendingRemoval = nil } }),
                            titleVisibility:.visible, presenting:pendingRemoval) { addon in
            Button("Uninstall \(addon.name)", role:.destructive) { Task { await uninstall(addon) } }
        }
        .sheet(item:$details) { item in
            AddonDetails(addon:item.addon, record:item.record, accent:accent)
                .environmentObject(profile)
        }
    }

    private var installField: some View {
        HStack(spacing:8) {
            Image(systemName:"link").foregroundStyle(.secondary)
            SecureField("Paste add-on URL", text:$link)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .keyboardType(.URL).submitLabel(.go)
                .onSubmit { Task { await installLink() } }
            Button("Install") { Task { await installLink() } }
                .buttonStyle(.borderedProminent).tint(accent)
                .disabled(link.trimmingCharacters(in:.whitespaces).isEmpty || !profile.signedIn || working.contains("link"))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius:12).fill(Color.white.opacity(0.08)))
        .listRowBackground(Color.black).listRowSeparator(.hidden)
    }

    private var searchField: some View {
        HStack(spacing:8) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField(tab == 0 ? "Filter installed add-ons" : "Search community add-ons", text:$query)
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius:12).fill(Color.white.opacity(0.08)))
        .listRowBackground(Color.black).listRowSeparator(.hidden)
    }

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators:false) {
            HStack(spacing:8) {
                ForEach(AddonFilter.allCases) { item in
                    Button { filter = item } label: {
                        Text(item.rawValue).font(.subheadline.weight(.semibold))
                            .padding(.horizontal,14).padding(.vertical,7)
                            .foregroundColor(filter == item ? .white : .secondary)
                            .background(Capsule().fill(filter == item ? accent : Color.white.opacity(0.08)))
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(filter == item ? .isSelected : [])
                }
            }
        }
        .listRowBackground(Color.black).listRowSeparator(.hidden)
    }

    private func visible(_ addon: Addon) -> Bool {
        guard filter.matches(addon) else { return false }
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        if term.isEmpty { return true }
        return addon.name.localizedCaseInsensitiveContains(term)
            || addon.summary.localizedCaseInsensitiveContains(term)
            || addon.addonID.localizedCaseInsensitiveContains(term)
    }

    /// Keep full configuration links inside the details sheet only.
    @ViewBuilder private func moreMenu(_ addon: Addon, record: API.Object?) -> some View {
        Menu {
            Button { details = AddonDetailItem(addon:addon, record:record) } label: { Label("Details",systemImage:"info.circle") }
            if record == nil, let url = addon.configureURL {
                Button { openURL(url) } label: { Label("Configure", systemImage:"slider.horizontal.3") }
            }
            if record == nil && !addon.isProtected {
                Button(role: .destructive) { pendingRemoval = addon } label: {
                    Label("Uninstall", systemImage:"trash")
                }.disabled(working.contains(addon.transportUrl))
            }
            Button { Task { await checkHealth(addon) } } label: { Label("Check health",systemImage:"waveform.path.ecg") }
        } label: {
            Image(systemName:"ellipsis.circle").font(.title3).foregroundColor(.white).frame(width: 44, height: 44).accessibilityLabel("More options for " + addon.name)
        }
    }

    @ViewBuilder private func healthLabel(_ addon: Addon) -> some View {
        if let status = health[addon.transportUrl] {
            Text(status).font(.caption).foregroundColor(status.hasPrefix("OK") ? .green : accent)
        }
    }

    private func addonCaption(_ addon: Addon) -> String {
        if addon.isLegacy { return "Legacy connection" }
        if addon.manifest == nil && addon.subtitleManifest == nil { return "Unavailable on iPhone" }
        if addon.subtitleManifest?.host == "127.0.0.1" { return "Local server required on this device" }
        let types = addon.resources.map { $0.capitalized }.joined(separator: " · ")
        return types.isEmpty ? "Add-on details" : types
    }

    @ViewBuilder private var installedList: some View {
        if profile.installed.isEmpty {
            Text(profile.signedIn ? "No add-ons loaded." : "Sign in to load your add-ons.")
                .foregroundStyle(.secondary).listRowBackground(Color.black)
        }
        if filter == .subtitles, profile.signedIn, query.isEmpty,
           !profile.installed.contains(where: { $0.subtitleManifest?.host == "opensubtitles-v3.strem.io" }) {
            Button {
                Task { await installLink("https://opensubtitles-v3.strem.io/manifest.json") }
            } label: {
                Label("Install OpenSubtitles v3", systemImage: "plus.circle")
            }.disabled(working.contains("link")).listRowBackground(Color.black)
        }
        ForEach(profile.installed.filter(visible)) { addon in
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Button { details = AddonDetailItem(addon: addon, record: nil) } label: {
                        HStack(spacing: 12) {
                            AsyncImage(url: addon.logo) { image in
                                image.resizable().scaledToFit()
                            } placeholder: {
                                Image(systemName: addon.resources.contains("subtitles") ? "captions.bubble.fill" : "puzzlepiece.extension.fill")
                                    .foregroundStyle(accent)
                            }
                            .frame(width: 36, height: 36)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(addon.name).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(2)
                                Text(addonCaption(addon)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                healthLabel(addon)
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    if working.contains(addon.transportUrl) { ProgressView() }
                    moreMenu(addon, record: nil)
                }
                if let manifest = addon.manifest, !addon.catalogs.isEmpty {
                    DisclosureGroup("Catalogues (\(addon.catalogs.count))") {
                        ForEach(addon.catalogs) { catalog in
                            NavigationLink {
                                AddonCatalog(manifest:manifest,catalog:catalog)
                            } label: {
                                VStack(alignment:.leading) {
                                    Text(catalog.name)
                                    Text(catalog.type.capitalized).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .font(.footnote).tint(.secondary).padding(.leading, 48)
                }
            }.padding(.vertical, 3).listRowBackground(Color.black)
        }
        if !profile.installed.isEmpty && !profile.installed.contains(where: visible) {
            Text("No installed add-ons match.").foregroundStyle(.secondary).listRowBackground(Color.black)
        }
    }

    @ViewBuilder private var reorderList: some View {
        Text("Drag to set priority. Stremio uses this order for streams and catalogs.")
            .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.black)
        if savingOrder { ProgressView().listRowBackground(Color.black) }
        ForEach(draft) { addon in
            HStack(spacing:12) {
                AsyncImage(url:addon.logo) { image in image.resizable().scaledToFit() } placeholder: {
                    Image(systemName:"puzzlepiece.extension.fill").foregroundStyle(accent)
                }
                .frame(width:32, height:32).clipShape(RoundedRectangle(cornerRadius:7))
                VStack(alignment:.leading, spacing:2) {
                    Text(addon.name).foregroundColor(.white).lineLimit(1)
                    Text(addon.resources.map { $0.capitalized }.joined(separator:" · "))
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                if addon.isProtected {
                    Spacer(minLength:0)
                    Image(systemName:"lock.fill").font(.caption).foregroundStyle(.secondary)
                }
            }
            .listRowBackground(Color.black)
        }
        .onMove { from, to in draft.move(fromOffsets:from, toOffset:to) }
    }

    @ViewBuilder private var communityList: some View {
        if !communityState.isEmpty {
            Text(communityState).foregroundStyle(.secondary).listRowBackground(Color.black)
        }
        let indices = community.indices.filter { visible(community[$0]) }
        if community.count > 0 && indices.isEmpty {
            Text("No community add-ons match.").foregroundStyle(.secondary).listRowBackground(Color.black)
        }
        ForEach(indices, id:\.self) { index in
            let addon = community[index]
            AddonCard(addon:addon, accent:accent) {
                healthLabel(addon)
                Spacer(minLength:0)
                moreMenu(addon, record:index < communityRecords.count ? communityRecords[index] : nil)
                if profile.isInstalled(transportUrl:addon.transportUrl) {
                    Label("Installed", systemImage:"checkmark").font(.subheadline).foregroundStyle(.secondary)
                } else if addon.configurable, let url = addon.configureURL {
                    Button("Configure") { openURL(url) }.buttonStyle(.borderedProminent).tint(accent)
                } else {
                    Button("Install") { Task { await installCommunity(index) } }
                        .buttonStyle(.borderedProminent).tint(accent)
                        .disabled(!profile.signedIn || working.contains(addon.transportUrl))
                }
            }
            .listRowBackground(Color.black).listRowSeparator(.hidden)
        }
    }

    private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        if tab == 1 { await loadCommunity() } else { await profile.refresh() }
    }

    private func loadCommunity() async {
        communityState = community.isEmpty ? "Loading community add-ons…" : ""
        do {
            let records = try await API.communityRecords()
            communityRecords = records
            community = records.map(Addon.init)
            communityState = community.isEmpty ? "No community add-ons found." : ""
        } catch {
            if !Task.isCancelled { communityState = "Couldn’t load community add-ons. Pull down to retry." }
        }
    }

    private func checkHealth(_ addon: Addon) async {
        let key = addon.transportUrl
        health[key] = "Checking…"
        health[key] = await AddonHealth.check(key)
    }

    /// Re-reads the account collection, applies the drafted order by transport URL, and saves it.
    /// Records not in the draft (e.g. added elsewhere meanwhile) keep their relative order at the end.
    private func saveOrder() async {
        guard let token = profile.authKey, !savingOrder else { return }
        savingOrder = true
        defer { savingOrder = false }
        do {
            let records = try await API.addonRecords(authKey:token)
            var buckets = [String: [API.Object]]()
            for record in records { buckets[record["transportUrl"] as? String ?? "", default:[]].append(record) }
            var ordered = [API.Object]()
            for addon in draft {
                if var list = buckets[addon.transportUrl], !list.isEmpty {
                    ordered.append(list.removeFirst())
                    buckets[addon.transportUrl] = list
                }
            }
            for record in records {
                let key = record["transportUrl"] as? String ?? ""
                if var list = buckets[key], !list.isEmpty {
                    ordered.append(list.removeFirst())
                    buckets[key] = list
                }
            }
            guard ordered.count == records.count else { throw URLError(.cannotParseResponse) }
            try await API.setAddonRecords(authKey:token, ordered)
            await profile.refresh()
            editMode = .inactive
            draft = []
            notice = "Add-on order saved."
        } catch { notice = "Couldn’t save the new order. Try again." }
    }

    private func installLink(_ preset: String? = nil) async {
        guard let url = API.normalizeManifestURL(preset ?? link) else { notice = "Enter a valid https:// or stremio:// add-on URL."; return }
        guard !working.contains("link") else { return }
        working.insert("link")
        defer { working.remove("link") }
        do {
            try await profile.install(manifestURL:url)
            if preset == nil { link = ""; adding = false }
            notice = "Add-on installed."
        } catch { notice = "Couldn’t install that add-on. Check the URL and try again." }
    }

    private func installCommunity(_ index: Int) async {
        guard index < communityRecords.count, index < community.count else { return }
        let key = community[index].transportUrl
        working.insert(key)
        defer { working.remove(key) }
        do {
            try await profile.install(record:communityRecords[index])
            notice = "\(community[index].name) installed."
        } catch { notice = "Couldn’t install \(community[index].name)." }
    }

    private func uninstall(_ addon: Addon) async {
        working.insert(addon.transportUrl)
        defer { working.remove(addon.transportUrl) }
        do {
            try await profile.uninstall(addon)
            notice = "\(addon.name) removed."
        } catch { notice = "Couldn’t remove \(addon.name)." }
    }
}

private struct AddonDetailItem: Identifiable {
    let id = UUID()
    let addon: Addon
    let record: API.Object?
}

/// Per-add-on details: resources, types, id prefixes, catalogs, version, links, health.
private struct AddonDetails: View {
    let addon: Addon
    let record: API.Object?
    let accent: Color
    @EnvironmentObject private var profile: Profile
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var manifest: API.Object?
    @State private var loadState = ""
    @State private var health = ""
    @State private var copied = false

    private struct ResourceRow: Identifiable {
        let id = UUID()
        let name: String, types: [String], prefixes: [String]
    }

    private var resourceRows: [ResourceRow] {
        guard let data = manifest else { return [] }
        return (data["resources"] as? [Any] ?? []).compactMap { item in
            let full = item as? API.Object
            guard let name = item as? String ?? full?["name"] as? String else { return nil }
            return ResourceRow(name:name,
                               types:full?["types"] as? [String] ?? data["types"] as? [String] ?? [],
                               prefixes:full?["idPrefixes"] as? [String] ?? data["idPrefixes"] as? [String] ?? [])
        }
    }

    private var types: [String] { manifest?["types"] as? [String] ?? [] }
    private var prefixes: [String] { manifest?["idPrefixes"] as? [String] ?? [] }
    private var catalogs: [API.Object] { manifest?["catalogs"] as? [API.Object] ?? [] }

    var body: some View {
        NavigationStack {
            List {
                Section("Add-on") {
                    row("Name", addon.name)
                    if !addon.summary.isEmpty { Text(addon.summary).font(.footnote).foregroundStyle(.secondary) }
                    if !addon.addonID.isEmpty { row("ID", addon.addonID) }
                    row("Version", addon.version.isEmpty ? "—" : addon.version)
                    if addon.isProtected { row("Protected", "Yes") }
                    if addon.isOfficial { row("Official", "Yes") }
                    row("Configurable", addon.configurable ? "Yes" : "No")
                    if let url = addon.configureURL {
                        Button { openURL(url) } label: { Label("Open configure page",systemImage:"slider.horizontal.3") }
                            .tint(accent)
                    }
                }
                .listRowBackground(Color.white.opacity(0.07))
                Section("Link") {
                    Text(URL(string: addon.transportUrl)?.host ?? "Custom source")
                        .font(.footnote.monospaced()).foregroundStyle(.secondary)
                    if let url = URL(string: addon.transportUrl), !addon.transportUrl.isEmpty {
                        DisclosureGroup("Share or copy full link") {
                            Text("This link may contain account keys. Only share it with people you trust.")
                                .font(.caption).foregroundStyle(.secondary)
                            ShareLink(item: url) {
                                Label("Share add-on link", systemImage: "square.and.arrow.up")
                            }
                            Button {
                                UIPasteboard.general.setItems([["public.utf8-plain-text": addon.transportUrl]],
                                    options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
                                copied = true
                            } label: {
                                Label(copied ? "Copied for two minutes" : "Copy on this iPhone", systemImage: copied ? "checkmark" : "doc.on.doc")
                            }.buttonStyle(.borderless)
                            .task(id: copied) {
                                guard copied else { return }
                                try? await Task.sleep(nanoseconds: 2_000_000_000)
                                if !Task.isCancelled { copied = false }
                            }
                        }.tint(accent)
                    }
                    Button { Task { health = "Checking…"; health = await AddonHealth.check(addon.transportUrl) } } label: {
                        HStack {
                            Label("Check health",systemImage:"waveform.path.ecg")
                            Spacer()
                            if !health.isEmpty {
                                Text(health).font(.caption).foregroundColor(health.hasPrefix("OK") ? .green : accent)
                            }
                        }
                    }
                    .tint(accent)
                }
                .listRowBackground(Color.white.opacity(0.07))
                if !loadState.isEmpty {
                    Text(loadState).foregroundStyle(.secondary).listRowBackground(Color.black)
                }
                if !resourceRows.isEmpty {
                    Section("Resources") {
                        ForEach(resourceRows) { item in
                            VStack(alignment:.leading, spacing:3) {
                                Text(item.name.capitalized).foregroundColor(.white)
                                if !item.types.isEmpty {
                                    Text("Types: " + item.types.joined(separator:", ")).font(.caption).foregroundStyle(.secondary)
                                }
                                if !item.prefixes.isEmpty {
                                    Text("ID prefixes: " + item.prefixes.joined(separator:", ")).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.07))
                }
                if !types.isEmpty || !prefixes.isEmpty {
                    Section("Supports") {
                        if !types.isEmpty { row("Types", types.joined(separator:", ")) }
                        if !prefixes.isEmpty { row("ID prefixes", prefixes.joined(separator:", ")) }
                    }
                    .listRowBackground(Color.white.opacity(0.07))
                }
                if !catalogs.isEmpty {
                    Section("Catalogs (\(catalogs.count))") {
                        ForEach(Array(catalogs.enumerated()), id:\.offset) { _, catalog in
                            VStack(alignment:.leading, spacing:2) {
                                Text(catalog["name"] as? String ?? catalog["id"] as? String ?? "Catalog").foregroundColor(.white)
                                Text(((catalog["type"] as? String) ?? "").capitalized + " · " + ((catalog["id"] as? String) ?? ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.07))
                }
            }
            .scrollContentBackground(.hidden).background(Color.black)
            .navigationTitle(addon.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.tint(accent) }
            .task { await loadManifest() }
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment:.top) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength:12)
            Text(value).foregroundColor(.white).multilineTextAlignment(.trailing)
        }
    }

    /// Uses the given record, else the account record with the same transport URL, else the manifest itself.
    private func loadManifest() async {
        if let data = record?["manifest"] as? API.Object { manifest = data; return }
        loadState = "Loading manifest…"
        if let token = profile.authKey, let records = try? await API.addonRecords(authKey:token),
           let match = records.first(where: { $0["transportUrl"] as? String == addon.transportUrl }),
           let data = match["manifest"] as? API.Object {
            manifest = data
            loadState = ""
            return
        }
        if let url = addon.manifest ?? addon.subtitleManifest, let data = try? await API.fetch(url) {
            manifest = data
            loadState = ""
            return
        }
        loadState = "Couldn’t load manifest details."
    }
}

private struct AddonCard<Actions: View>: View {
    let addon: Addon
    let accent: Color
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        VStack(alignment:.leading, spacing:10) {
            HStack(alignment:.top, spacing:12) {
                AsyncImage(url:addon.logo) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Image(systemName:"puzzlepiece.extension.fill").font(.title2).foregroundStyle(accent)
                }
                .frame(width:52, height:52)
                .background(RoundedRectangle(cornerRadius:10).fill(Color.white.opacity(0.06)))
                .clipShape(RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading, spacing:3) {
                    Text(addon.name).font(.headline).foregroundColor(.white).lineLimit(2)
                    if !addon.version.isEmpty {
                        Text("v" + addon.version).font(.caption).foregroundStyle(.secondary)
                    }
                    if !addon.resources.isEmpty {
                        Text(addon.resources.map { $0.capitalized }.joined(separator:" · "))
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength:0)
            }
            if !addon.summary.isEmpty {
                Text(addon.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
            }
            HStack(spacing:10) { Spacer(minLength:0); actions() }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius:14).fill(Color.white.opacity(0.07)))
    }
}

private struct AddonCatalog: View {
    let manifest: URL
    let catalog: Addon.Catalog
    @State private var titles = [Title]()
    @State private var query = ""
    @State private var message = ""
    @State private var loading = false

    var body: some View {
        List {
            if loading { ProgressView() }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
            ForEach(titles) { title in
                NavigationLink { Detail(title:title) } label: { Text(title.name) }
            }
        }
        .scrollContentBackground(.hidden).background(Color.black)
        .navigationTitle(catalog.name)
        .searchable(text:$query,prompt:"Search catalog")
        .task(id:query) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = false
        titles = []
        message = ""
        if !catalog.canBrowse && !catalog.canSearch {
            message = "This catalog type or filter isn’t supported yet."
            return
        }
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        if term.isEmpty && catalog.required.contains("search") {
            message = "Enter a search to load this catalog."
            return
        }
        loading = true
        do {
            if !term.isEmpty { try await Task.sleep(nanoseconds:350_000_000) }
            let batch = try await catalog.load(manifest,search:catalog.canSearch ? term : "")
            let result = catalog.canSearch || term.isEmpty ? batch : batch.filter { $0.name.localizedCaseInsensitiveContains(term) }
            try Task.checkCancellation()
            titles = result
            if titles.isEmpty { message = "No matching movies or series." }
        } catch {
            if Task.isCancelled { return }
            message = "Couldn’t load this catalog. Pull down to retry."
        }
        loading = false
    }
}
