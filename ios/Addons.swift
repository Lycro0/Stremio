import SwiftUI

struct Addons: View {
    @EnvironmentObject private var profile: Profile
    @Environment(\.openURL) private var openURL
    @State private var refreshing = false
    @State private var tab = 0
    @State private var community = [Addon]()
    @State private var communityRecords = [API.Object]()
    @State private var communityState = ""
    @State private var link = ""
    @State private var working = Set<String>()
    @State private var notice = ""
    @State private var pendingRemoval: Addon?
    private let accent = Color(red:0.98,green:0.16,blue:0.24)

    var body: some View {
        List {
            Picker("Add-ons", selection:$tab) {
                Text("Installed").tag(0)
                Text("Community").tag(1)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.black)
            installField
            if !profile.error.isEmpty { Text(profile.error).foregroundColor(.red).listRowBackground(Color.black) }
            if !notice.isEmpty { Text(notice).font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.black) }
            if tab == 0 { installedList } else { communityList }
        }
        .listStyle(.plain)
        .navigationTitle("Add-ons")
        .scrollContentBackground(.hidden).background(Color.black)
        .refreshable { await refresh() }
        .task(id:tab) { if tab == 1 && community.isEmpty { await loadCommunity() } }
        .toolbar {
            Button { Task { await refresh() } } label: { Label("Refresh",systemImage:"arrow.clockwise") }
                .disabled(refreshing || (tab == 0 && !profile.signedIn))
        }
        .confirmationDialog("Uninstall add-on?", isPresented:Binding(get:{ pendingRemoval != nil }, set:{ if !$0 { pendingRemoval = nil } }),
                            titleVisibility:.visible, presenting:pendingRemoval) { addon in
            Button("Uninstall \(addon.name)", role:.destructive) { Task { await uninstall(addon) } }
        }
    }

    private var installField: some View {
        HStack(spacing:8) {
            Image(systemName:"link").foregroundStyle(.secondary)
            TextField("Paste add-on URL", text:$link)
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

    @ViewBuilder private var installedList: some View {
        if profile.installed.isEmpty {
            Text(profile.signedIn ? "No add-ons loaded." : "Sign in to load your add-ons.")
                .foregroundStyle(.secondary).listRowBackground(Color.black)
        }
        ForEach(profile.installed) { addon in
            VStack(alignment:.leading, spacing:10) {
                AddonCard(addon:addon, accent:accent) {
                    if let url = addon.configureURL {
                        Button("Configure") { openURL(url) }.buttonStyle(.bordered).tint(.white)
                    }
                    if !addon.isProtected {
                        Button("Uninstall") { pendingRemoval = addon }
                            .buttonStyle(.bordered).tint(accent)
                            .disabled(working.contains(addon.transportUrl))
                    }
                }
                if let manifest = addon.manifest, !addon.catalogs.isEmpty {
                    DisclosureGroup("Catalogs (\(addon.catalogs.count))") {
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
                    .font(.subheadline).tint(.secondary)
                } else if addon.manifest == nil {
                    Text("This connection isn’t supported on iPhone.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .listRowBackground(Color.black).listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private var communityList: some View {
        if !communityState.isEmpty {
            Text(communityState).foregroundStyle(.secondary).listRowBackground(Color.black)
        }
        ForEach(Array(community.enumerated()), id:\.element.id) { index, addon in
            AddonCard(addon:addon, accent:accent) {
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

    private func installLink() async {
        guard let url = API.normalizeManifestURL(link) else { notice = "Enter a valid https:// or stremio:// add-on URL."; return }
        guard !working.contains("link") else { return }
        working.insert("link")
        defer { working.remove("link") }
        do {
            try await profile.install(manifestURL:url)
            link = ""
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
        if !["movie","series"].contains(catalog.type) || catalog.required.contains(where: { $0 != "search" }) {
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
            let result = try await catalog.load(manifest,search:term)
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
