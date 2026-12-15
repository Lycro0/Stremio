import SwiftUI

struct Detail: View {
    let title: Title
    @EnvironmentObject private var profile: Profile
    @State private var episodes = [Episode]()
    @State private var season = 1
    @State private var selected: Episode?
    @State private var streams = [Source]()
    @State private var playing: Source?
    @State private var finished: Source?
    @State private var preferred: Source?
    @State private var loading = true
    @State private var resolving = false
    @State private var failed = false
    @AppStorage("autoNext") private var autoNext = true

    private var seasons: [Int] { Set(episodes.map(\.season)).sorted() }

    private var presenceTitle: String {
        guard title.type == "series", let episode = selected else { return title.name }
        return "\(title.name) · S\(episode.season) E\(episode.number) · \(episode.name)"
    }

    var body: some View {
        List {
            HStack(spacing: 18) {
                AsyncImage(url: title.poster) { image in
                    image.resizable().scaledToFill()
                } placeholder: { Color(white: 0.08) }
                .frame(width: 94, height: 141).clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 8) {
                    Text(title.type.uppercased()).font(.caption.bold()).foregroundColor(.red)
                    Text(title.name).font(.title2.bold())
                }
            }.listRowBackground(Color.black)

            if loading {
                ProgressView()
            } else if failed {
                Button("Couldn’t load episodes. Retry") { Task { await load() } }
            } else if episodes.isEmpty {
                Text("No episodes available.")
            } else if title.type == "series" {
                Section {
                    Picker("Season", selection: $season) {
                        ForEach(seasons, id: \.self) { value in
                            Text(value == 0 ? "Specials" : "Season \(value)").tag(value)
                        }
                    }.onChange(of: season) { newSeason in
                        if selected?.season != newSeason { select(nil) }
                    }
                    Toggle("Play next episode", isOn: $autoNext)
                }
            }
            if title.type == "series" {
                ForEach(episodes.filter { $0.season == season }) { episode in
                    Button { select(episode) } label: {
                        HStack {
                            Text("\(episode.number)").monospacedDigit().foregroundStyle(.secondary)
                            Text(episode.name).foregroundColor(.white)
                            Spacer()
                            Image(systemName: selected?.id == episode.id ? "chevron.down" : "play.circle")
                        }
                    }
                    if selected?.id == episode.id { streamRows }
                }
            } else if selected != nil {
                Section("Streams") { streamRows }
            }
        }
        .scrollContentBackground(.hidden).background(Color.black)
        .navigationBarTitleDisplayMode(.inline)
        .task { if episodes.isEmpty { await load() } }
        .task(id: (selected?.id ?? "") + profile.installed.map { $0.id.uuidString }.joined()) {
            guard let current = selected else { return }
            resolving = true
            streams = []
            let results = await API.sources(profile.addons, title.type, current.id)
            guard !Task.isCancelled, selected?.id == current.id else { return }
            streams = results
            resolving = false
            if let previous = preferred {
                preferred = nil
                playing = results.first { $0.url.host == previous.url.host && $0.name == previous.name }
                    ?? results.first { $0.url.host == previous.url.host }
            }
        }
        .fullScreenCover(item: $playing, onDismiss: advance) { source in
            Cinema(source: source, videoID: selected?.id, mediaTitle: presenceTitle, mediaType: title.type) {
                finished = source
                playing = nil
            }
        }
    }

    @ViewBuilder private var streamRows: some View {
        if !profile.signedIn {
            Text("Sign in from Account to use your stream add-ons.")
        } else if resolving {
            ProgressView("Finding streams…")
        } else if streams.isEmpty {
            Text("No direct HTTPS streams found. Try another episode or refresh your add-ons in Account.")
                .font(.callout).foregroundStyle(.secondary)
        } else {
            ForEach(streams) { source in
                Button { playing = source } label: {
                    Label(source.name, systemImage: "play.fill").font(.callout)
                }
            }
        }
    }

    private func select(_ episode: Episode?, matching source: Source? = nil) {
        if selected?.id == episode?.id { return }
        preferred = source
        streams = []
        resolving = episode != nil
        selected = episode
    }

    private func advance() {
        defer { finished = nil }
        guard autoNext, let source = finished, let current = selected,
              let index = episodes.firstIndex(where: { $0.id == current.id }),
              episodes.indices.contains(index + 1) else { return }
        let next = episodes[index + 1]
        season = next.season
        select(next, matching: source)
    }

    private func load() async {
        loading = true
        failed = false
        defer { loading = false }
        do {
            episodes = try await API.episodes(title, addons: profile.installed)
            if title.type == "movie" { select(episodes.first) }
            else { season = seasons.first(where: { $0 > 0 }) ?? seasons.first ?? 1 }
        } catch { failed = true }
    }
}
