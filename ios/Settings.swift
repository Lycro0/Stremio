import SwiftUI

private struct DownloadUsage: View {
    @ObservedObject private var manager = DownloadManager.shared
    var body: some View {
        Text(ByteCountFormatter.string(fromByteCount: manager.storageUsed, countStyle: .file))
    }
}

struct SettingsView: View {
    @EnvironmentObject private var viewers: ViewerDirectory
    @AppStorage("home.preload") private var warmNext = true
    @AppStorage("home.synopsis") private var synopsis = true
    @AppStorage("home.scores") private var scores = true
    @AppStorage("clips.fill") private var fill = false
    @AppStorage("clips.loop") private var loop = false
    @AppStorage("preview.disableIndex") private var disableIndex = false
    @AppStorage("home.personalize") private var personalize = true
    @AppStorage("home.shuffle") private var shuffleHome = true
    @AppStorage("home.autoplay") private var homeAutoplay = true
    @AppStorage("home.rotate") private var rotate = true
    @AppStorage("discover.shuffle") private var shuffleDiscover = true
    @AppStorage("home.hideServerIcons") private var hideServers = false
    @State private var choosingViewer = false
    @State private var signingOut = false
    @EnvironmentObject var discord: DiscordPresence
    @EnvironmentObject var profile: Profile
    @AppStorage(DiscordPresence.sharingKey) private var sharePlayback = ViewerPrefs.selectedID == Viewer.primary
    @State private var email = ""
    @State private var password = ""
    @State private var direct = ""
    @State private var source: Source?
    @State private var query = ""
    @State private var resetBrowsing = false
    @AppStorage("browse.portraits") private var portraits = true
    @AppStorage("browse.hideSpoilers") private var hideSpoilers = false
    @AppStorage("clips.muted") private var muteClips = false
    @AppStorage("clips.autoplay") private var autoplay = true
    @AppStorage("clips.preload") private var preload = true
    @AppStorage("search.remember") private var rememberSearch = true

    private func matches(_ terms: String) -> Bool {
        query.split(whereSeparator: { $0.isWhitespace }).allSatisfy {
            terms.localizedStandardContains(String($0))
        }
    }

    @State private var unlocked = false

    var body: some View {
        if Parental.settingsLocked && Parental.hasPIN && !unlocked {
            PINPad(title: "Enter PIN to open Settings") { pin in
                let ok = Parental.verify(pin: pin)
                if ok { unlocked = true }
                return ok
            }
        } else {
            settingsContent
        }
    }

    private var settingsContent: some View {
        NavigationStack {
            Form {
                identitySections
                mediaSections
                browsingSections
                if matches(GroupName.integrations.rawValue) { integrations }
                advancedSections
                if !query.isEmpty && !hasResults {
                    Label("No matching settings", systemImage: "magnifyingglass").foregroundStyle(.secondary)
                }
            }
            .searchable(text: $query, prompt: "Find a setting")
            .tint(NetflixTheme.accent)
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Settings")
            .sheet(isPresented: $choosingViewer) { ViewerPicker(showSettings: false) }
            .confirmationDialog("Log out of stremio on this profile?", isPresented: $signingOut, titleVisibility: .visible) {
                Button("Log out", role: .destructive) { profile.logout() }
            }
            .fullScreenCover(item: $source) { item in Cinema(source: item, videoID: nil) {} }
            .confirmationDialog("Reset browsing for this profile?", isPresented: $resetBrowsing, titleVisibility: .visible) {
                Button("Reset browsing", role: .destructive) {
                    hideServers = false
                    hideSpoilers = false
                    portraits = true
                    personalize = true
                    shuffleHome = true
                    shuffleDiscover = true
                    homeAutoplay = true
                    synopsis = true
                    scores = true
                    warmNext = true
                    fill = false
                    loop = true
                    rotate = true
                    muteClips = false
                    autoplay = true
                    preload = true
                }
            } message: {
                Text("Restores Home, episode previews and Clips. Search history and privacy settings stay unchanged.")
            }
        }
    }

    private enum GroupName: String, CaseIterable {
        case profiles = "profiles switch edit avatar pin"
        case account = "account email password sign in login out"
        case playback = "playback player audio video subtitles captions language speed gestures streaming buffer hdr remux skip intro"
        case downloads = "downloads offline storage files"
        case sources = "sources add-ons addons media servers jellyfin emby files network shares"
        case library = "library collections playlists parental controls family pin"
        case browsing = "keyboard shortcuts hotkeys shuffle discover browsing ratings imdb tvmaze mdblist omdb rotten tomatoes letterboxd metacritic trakt tmdb api key appearance home hide media server icons episode spoilers clips mute sound autoplay preload accessibility reset"
        case privacy = "privacy remember search history recent"
        case integrations = "integrations discord rich presence sharing"
        case direct = "advanced open a video https hls link"
        case about = "about stremio version build updates source code terms of service privacy policy"
    }

    private var hasResults: Bool { GroupName.allCases.contains { matches($0.rawValue) } }

    @ViewBuilder private var identitySections: some View {
        if matches(GroupName.profiles.rawValue) {
            Section {
                Button { choosingViewer = true } label: {
                    HStack(spacing: 14) {
                        ViewerAvatar(viewer: viewers.active, size: 58)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(viewers.active.name).font(.title3.bold()).lineLimit(1)
                            Text("Switch or edit profiles").font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").foregroundStyle(.secondary)
                    }.padding(.vertical, 6)
                }.buttonStyle(.plain)
            }
        }
        if matches(GroupName.account.rawValue) { account }
    }

    @ViewBuilder private var mediaSections: some View {
        if matches(GroupName.playback.rawValue) || matches(GroupName.downloads.rawValue) {
            Section("Playback & downloads") {
                NavigationLink { PlayerSettingsView() } label: {
                    Label("Player, audio & subtitles", systemImage: "play.rectangle")
                }
                NavigationLink { DownloadsView() } label: {
                    LabeledContent { DownloadUsage() } label: {
                        Label("Downloads", systemImage: "arrow.down.circle")
                    }
                }
            }
        }
        if matches(GroupName.sources.rawValue) {
            Section("Sources") {
                NavigationLink { Addons() } label: {
                    LabeledContent { Text(String(profile.installed.count)) } label: {
                        Label("Add-ons", systemImage: "puzzlepiece.extension")
                    }
                }
                NavigationLink { MediaServersView() } label: {
                    Label("Media servers", systemImage: "server.rack")
                }
                NavigationLink { FileSourcesView() } label: {
                    Label("Files & network shares", systemImage: "folder")
                }
            }
        }
        if matches(GroupName.library.rawValue) {
            Section("Library") {
                NavigationLink { CollectionsView() } label: {
                    Label("Collections & playlists", systemImage: "square.stack")
                }
                NavigationLink { ParentalSettingsView() } label: {
                    Label("Parental controls", systemImage: "lock.shield")
                }
            }
        }
    }

    @ViewBuilder private var browsingSections: some View {
        if matches(GroupName.browsing.rawValue) {
            Section {
                Toggle("Shuffle unseen Home features", isOn: $shuffleHome)
                if shuffleHome {
                    Toggle("Favor lists with titles you watch or save", isOn: $personalize)
                }
                Toggle("Shuffle unseen Discover titles", isOn: $shuffleDiscover)
                Toggle("Autoplay Home and title trailers", isOn: $homeAutoplay)
                Toggle("Preload the next Home trailer", isOn: $warmNext)
                Toggle("Show Home descriptions", isOn: $synopsis)
                Toggle("Show Home ratings", isOn: $scores)
                Toggle("Rotate featured titles", isOn: $rotate)
                NavigationLink("Keyboard shortcuts") { ExternalKeyboardSettings() }
                NavigationLink("Title ratings") { RatingSettings() }
                Toggle("Hide media server icons on Home", isOn: $hideServers)
                Toggle("Cast portraits from Cinemeta Live and TMDB", isOn: $portraits)
                Toggle("Hide unwatched episode previews", isOn: $hideSpoilers)
                Toggle("Autoplay trailers in Clips", isOn: $autoplay)
                Toggle("Loop clips", isOn: $loop)
                Toggle("Fill screen in Clips", isOn: $fill)
                Toggle("Mute all trailers", isOn: $muteClips)
                Toggle("Preload the next clip", isOn: $preload)
                Toggle("Rotten Tomatoes scores and trailers", isOn: Binding(get: { !disableIndex }, set: { disableIndex = !$0 }))
                Button("Reset browsing settings") { resetBrowsing = true }
            } header: { Text("Browsing") } footer: {
                Text("Reduce Motion pauses autoplay. Turn off preloading to use less data. Rotten Tomatoes receives the title and year. Trailers stream from Fandango. Changes apply to new lookups.")
            }
        }
        if matches(GroupName.privacy.rawValue) {
            Section {
                Toggle("Remember recent searches", isOn: $rememberSearch)
                    .onChange(of: rememberSearch) { enabled in
                        if !enabled { SearchRecents.save([]) }
                    }
            } header: { Text("Privacy") } footer: {
                Text("Turning this off clears recent searches for this profile on this iPhone.")
            }
        }
    }

    @ViewBuilder private var advancedSections: some View {
        if matches(GroupName.direct.rawValue) {
            Section("Open a video") {
                TextField("HTTPS video or HLS link", text: $direct)
                    .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                if let url = URL(string: direct), url.scheme == "https", url.host != nil {
                    Button("Play video") { source = Source(name: "Video", url: url); direct = "" }
                }
            }
        }
        if matches(GroupName.about.rawValue) {
            Section("About stremio") {
                LabeledContent("Version", value: version)
                UpdateSettings()
                Link("Profile artwork · DreamWorks Animation", destination: URL(string: "https://www.dreamworks.com/movies/how-to-train-your-dragon")!)
                Link("Source code (GPL-3.0)", destination: URL(string: "https://github.com/Lycro0/Stremio")!)
                Link("Terms of Service", destination: URL(string: "https://www.stremio.com/tos")!)
                Link("Privacy Policy", destination: URL(string: "https://www.stremio.com/privacy")!)
            }
        }
    }

    @ViewBuilder private var account: some View {
        Section {
            if profile.signedIn {
                DisclosureGroup {
                    Button("Sync library and add-ons") { Task { await profile.refresh() } }
                    Button("Log out", role: .destructive) { signingOut = true }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Account").font(.headline)
                        Text("\(profile.library.count) titles · \(profile.installed.count) add-ons")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } else {
                TextField("Email", text: $email)
                    .keyboardType(.emailAddress).textContentType(.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Password", text: $password).textContentType(.password)
                Button {
                    let input = password
                    password = ""
                    Task { await profile.login(email.trimmingCharacters(in: .whitespacesAndNewlines), input) }
                } label: {
                    HStack {
                        Text("Log in").fontWeight(.semibold)
                        Spacer()
                        if profile.busy { ProgressView() }
                    }
                }
                .disabled(email.isEmpty || password.isEmpty || profile.busy)
                Link("Sign up", destination: URL(string: "https://www.stremio.com/register")!)
                Link("Forgot password?", destination: URL(string: "https://www.strem.io/reset-password/")!)
            }
            if !profile.error.isEmpty { Text(profile.error).foregroundColor(.red) }
        } header: { if !profile.signedIn { Text("Sign in to stremio") } } footer: {
            if !profile.signedIn {
                Text("This profile stays signed in on this iPhone until you log out.")
            }
        }
    }

    @ViewBuilder private var integrations: some View {
        Section {
            switch discord.status {
            case 1:
                HStack { Text("Waiting for Discord…"); Spacer(); ProgressView() }
                Button("Cancel") { discord.disconnect() }
            case 2, 4:
                Label(discord.status == 2 ? "Discord linked" : "Discord rejected an update",
                      systemImage: "checkmark.circle.fill")
                Toggle("Share what I'm watching", isOn: $sharePlayback).tint(NetflixTheme.accent)
                    .onChange(of: sharePlayback) { _ in discord.sharingChanged() }
                Button("Disconnect Discord", role: .destructive) { discord.disconnect() }
            case 5:
                Text("Discord framework unavailable. Check your signed IPA.").foregroundStyle(.secondary)
            default:
                if discord.status == 3 { Text("Couldn't connect to Discord. Please try again.").foregroundColor(.red) }
                Button("Link Discord") { discord.link() }
            }
        } header: { Text("Integrations · Discord Rich Presence") } footer: {
            Text("The Discord connection is shared on this iPhone. Each profile controls whether to show playback on Discord.")
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }
}

/// Infuse-style player preferences. Keys are shared with Player/Subtitles/Downloads.
struct PlayerSettingsView: View {
    @AppStorage("player.autoNext") private var autoNext = true
    @AppStorage("player.skipIntroAuto") private var skipIntroAuto = false
    @AppStorage("player.gestures") private var gestures = true
    @AppStorage("player.defaultSpeed") private var defaultSpeed = 1.0
    @AppStorage("player.preferOriginal") private var original = true
    @AppStorage("player.remember") private var remember = true
    @AppStorage("player.preferredAudioLang") private var audioLang = ""
    @AppStorage("player.preferredSubLang") private var subLang = "en"
    @AppStorage("player.subtitlePolicy") private var subtitlePolicy = "full"
    @AppStorage("player.backgroundPlay") private var backgroundPlay = true
    @AppStorage("player.doubleTapCenter") private var doubleTapCenter = "playPause"
    @AppStorage("player.holdSpeed") private var holdSpeed = 2.0
    @AppStorage("player.bufferSeconds") private var bufferSeconds = 30.0
    @AppStorage("player.hdr") private var hdr = true
    @AppStorage("player.remuxPlanning") private var remuxPlanning = false
    @AppStorage("player.nativeFirst") private var nativeFirst = false
    @AppStorage("player.preferFFmpeg") private var preferFFmpeg = false
    @AppStorage("player.audioBoost") private var audioBoost = false

    private static let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    static let languages: [(code: String, name: String)] = [
        ("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"),
        ("it", "Italian"), ("pt", "Portuguese"), ("nl", "Dutch"), ("sv", "Swedish"),
        ("no", "Norwegian"), ("da", "Danish"), ("fi", "Finnish"), ("pl", "Polish"),
        ("cs", "Czech"), ("hu", "Hungarian"), ("ro", "Romanian"), ("el", "Greek"),
        ("tr", "Turkish"), ("ru", "Russian"), ("uk", "Ukrainian"), ("ar", "Arabic"),
        ("he", "Hebrew"), ("hi", "Hindi"), ("th", "Thai"), ("vi", "Vietnamese"),
        ("id", "Indonesian"), ("ja", "Japanese"), ("ko", "Korean"), ("zh", "Chinese"),
    ]

    var body: some View {
        Form {
            Section("Playback") {
                Toggle("Auto-play next episode", isOn: $autoNext).tint(NetflixTheme.accent)
                Toggle("Auto-skip intros and recaps", isOn: $skipIntroAuto).tint(NetflixTheme.accent)
                Toggle("Gestures (seek, brightness, volume)", isOn: $gestures).tint(NetflixTheme.accent)
                Picker("Default speed", selection: $defaultSpeed) {
                    ForEach(Self.speeds, id: \.self) { Text(String(format: "%gx", $0)).tag($0) }
                }
                Toggle("Background playback", isOn: $backgroundPlay).tint(NetflixTheme.accent)
                Picker("Double-tap center", selection: $doubleTapCenter) {
                    Text("Play/Pause").tag("playPause")
                    Text("Zoom").tag("fill")
                }
                Picker("Hold for fast-forward", selection: $holdSpeed) {
                    Text("Off").tag(0.0)
                    Text("1.5x").tag(1.5)
                    Text("2x").tag(2.0)
                    Text("3x").tag(3.0)
                }
            }
            Section("Playback diagnostics") {
                ShareLink(item: PlaybackMetrics.shared.export) {
                    Label("Share playback measurements", systemImage: "square.and.arrow.up")
                }
                Text("Last 256 samples in memory. No titles, links or account identifiers.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Video & audio") {
                Picker("Buffer", selection: $bufferSeconds) {
                    Text("10 s").tag(10.0)
                    Text("30 s").tag(30.0)
                    Text("60 s").tag(60.0)
                    Text("120 s").tag(120.0)
                }
                Toggle("HDR & Dolby Vision", isOn: $hdr).tint(NetflixTheme.accent)
                Toggle("Always use FFmpeg engine", isOn: $preferFFmpeg).tint(NetflixTheme.accent)
                Toggle("Native compatibility routing (experimental)", isOn: $nativeFirst).tint(NetflixTheme.accent)
                    .disabled(preferFFmpeg)
                Toggle("Local remux eligibility (diagnostics only)", isOn: $remuxPlanning).tint(NetflixTheme.accent)
                if remuxPlanning {
                    Text("Reports local MKV candidates in playback stats. No conversion or server is enabled.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Toggle("Volume boost", isOn: $audioBoost).tint(NetflixTheme.accent)
                // Info.plist already opts into ProMotion. iOS schedules AVPlayer playback
                // and may override display-link pacing. AVDisplayManager is unavailable here.
            }
            Section("Languages") {
                Toggle("Remember player changes", isOn: $remember)
                Toggle("Prefer original audio", isOn: $original)
                Picker(original ? "Fallback audio" : "Audio", selection: $audioLang) {
                    Text("Default").tag("")
                    ForEach(Self.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                if !subLang.isEmpty {
                    Picker("Caption preference", selection: $subtitlePolicy) {
                        Text("Full dialogue").tag("full")
                        Text("Prefer SDH").tag("preferSDH")
                        Text("Forced only for matching audio").tag("forcedOnly")
                    }
                }
                Picker("Subtitles", selection: $subLang) {
                    Text("Off").tag("")
                    ForEach(Self.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
            }
            Section {
                NavigationLink("Subtitle appearance") { SubtitleSettingsPanel() }
            }
            Section {
                NavigationLink { DownloadsView() } label: {
                    LabeledContent { DownloadUsage() } label: { Text("Downloads") }
                }
            } footer: {
                Text("Accounts stay signed in across updates.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Player")
    }
}

/// Distinct key choices for physical keyboards. Store each choice in the
/// viewer's defaults suite, just like the rest of the player settings.
private struct ExternalKeyboardSettings: View {
    @AppStorage("keys.search") private var search = "Ctrl+K"
    @AppStorage("keys.skip") private var skip = "Return"
    @AppStorage("keys.play") private var play = "Space"
    @AppStorage("keys.rewind") private var rewind = "Left"
    @AppStorage("keys.forward") private var forward = "Right"

    private func choice(_ name: String, _ binding: Binding<String>, _ options: [String]) -> some View {
        Picker(name, selection: binding) {
            ForEach(options + ["Off"], id: \.self) { Text($0).tag($0) }
        }
    }

    var body: some View {
        Form {
            Section("Browsing") {
                choice("Search", $search, ["Ctrl+K", "Cmd+K", "Ctrl+F", "Cmd+F"])
            }
            Section("Playback") {
                choice("Skip or play next", $skip, ["Return", "N", "S"])
                choice("Play or pause", $play, ["Space", "K", "P"])
                choice("Back 10 seconds", $rewind, ["Left", "J", "A"])
                choice("Forward 10 seconds", $forward, ["Right", "L", "D"])
            }
            Button("Restore default shortcuts") {
                search = "Ctrl+K"
                skip = "Return"
                play = "Space"
                rewind = "Left"
                forward = "Right"
            }
        }.navigationTitle("Keyboard shortcuts").navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    @ViewBuilder func externalKey(_ key: String) -> some View {
        switch key {
        case "Off": self
        case "Return": keyboardShortcut(.return, modifiers: [])
        case "Space": keyboardShortcut(.space, modifiers: [])
        case "Left": keyboardShortcut(.leftArrow, modifiers: [])
        case "Right": keyboardShortcut(.rightArrow, modifiers: [])
        default:
            let modifiers: EventModifiers = key.hasPrefix("Cmd+") ? .command : key.hasPrefix("Ctrl+") ? .control : []
            if let letter = key.lowercased().last {
                keyboardShortcut(KeyEquivalent(letter), modifiers: modifiers)
            } else { self }
        }
    }
}
