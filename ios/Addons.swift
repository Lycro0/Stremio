import SwiftUI

struct Addons: View {
    @EnvironmentObject private var profile: Profile
    @State private var refreshing = false
    var body: some View {
        List {
            if !profile.error.isEmpty { Text(profile.error).foregroundColor(.red) }
            if profile.installed.isEmpty {
                Text(profile.signedIn ? "No add-ons loaded." : "Sign in to load your add-ons.")
            }
            ForEach(profile.installed) { addon in
                Section {
                    if !addon.resources.isEmpty {
                        Text(addon.resources.map { $0.capitalized }.joined(separator:" · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let manifest = addon.manifest {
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
                    } else {
                        Text("This connection isn’t supported on iPhone.").font(.footnote)
                    }
                } header: { Text(addon.name).textCase(nil).font(.headline).foregroundColor(.white) }
            }
        }
        .navigationTitle("Add-ons")
        .scrollContentBackground(.hidden).background(Color.black)
        .refreshable { await refresh() }
        .toolbar {
            Button { Task { await refresh() } } label: { Label("Refresh",systemImage:"arrow.clockwise") }
                .disabled(refreshing || !profile.signedIn)
        }
    }

    private func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        await profile.refresh()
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
