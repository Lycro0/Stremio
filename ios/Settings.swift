import SwiftUI

/// Settings tab modelled on the official Stremio iOS layout: account first, then
/// integrations, add-ons and about. Only options that change behaviour are shown.
struct SettingsView: View {
    @EnvironmentObject var discord: DiscordPresence
    @EnvironmentObject var profile: Profile
    @AppStorage(DiscordPresence.sharingKey) private var sharePlayback = true
    @State private var email = ""
    @State private var password = ""
    @State private var direct = ""
    @State private var source: Source?
    private let accent = Color(red: 0.98, green: 0.16, blue: 0.24)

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
                account
                Section("General") {
                    NavigationLink { Addons() } label: {
                        Label("Add-ons", systemImage: "puzzlepiece.extension")
                    }
                    NavigationLink { PlayerSettingsView() } label: {
                        Label("Player", systemImage: "play.rectangle")
                    }
                    NavigationLink { DownloadsView() } label: {
                        LabeledContent {
                            Text(storageUsed)
                        } label: {
                            Label("Downloads", systemImage: "arrow.down.circle")
                        }
                    }
                }
                Section("Sources") {
                    NavigationLink { MediaServersView() } label: {
                        Label("Media servers (Jellyfin/Emby)", systemImage: "server.rack")
                    }
                    NavigationLink { FileSourcesView() } label: {
                        Label("Files & network shares", systemImage: "folder")
                    }
                }
                Section("Library") {
                    NavigationLink { CollectionsView() } label: {
                        Label("Collections & playlists", systemImage: "square.stack")
                    }
                    NavigationLink { ParentalSettingsView() } label: {
                        Label("Parental controls", systemImage: "lock.shield")
                    }
                }
                integrations
                addonHelpers
                Section("Open a video") {
                    TextField("HTTPS video or HLS link", text: $direct)
                        .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if let url = URL(string: direct), url.scheme == "https", url.host != nil {
                        Button("Play video") { source = Source(name: "Video", url: url); direct = "" }
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: version)
                    Link("Source code (GPL-3.0)", destination: URL(string: "https://github.com/Lycro0/stremio-native-oled")!)
                    Link("Terms of Service", destination: URL(string: "https://www.stremio.com/tos")!)
                    Link("Privacy Policy", destination: URL(string: "https://www.stremio.com/privacy")!)
                }
            }
            .tint(accent)
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Settings")
            .fullScreenCover(item: $source) { item in Cinema(source: item, videoID: nil) {} }
            .onAppear { storageUsed = Self.downloadsSize() }
        }
    }

    @State private var storageUsed = ""
    @State private var installing: String?
    @State private var installError: String?

    private static let subtitleAddons: [(name: String, url: String)] = [
        ("OpenSubtitles v3", "https://opensubtitles-v3.strem.io/manifest.json"),
        ("OpenSubtitles (legacy)", "https://opensubtitles.strem.io/stremio/v1"),
    ]

    @ViewBuilder private var addonHelpers: some View {
        Section {
            ForEach(Self.subtitleAddons, id: \.url) { item in
                if profile.isInstalled(transportUrl: item.url) {
                    LabeledContent(item.name) {
                        Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                } else {
                    Button {
                        guard let url = URL(string: item.url) else { return }
                        installing = item.url
                        Task {
                            do { try await profile.install(manifestURL: url) }
                            catch { installError = error.localizedDescription }
                            installing = nil
                        }
                    } label: {
                        HStack {
                            Text("Install \(item.name)")
                            Spacer()
                            if installing == item.url { ProgressView() }
                        }
                    }
                    .disabled(installing != nil || !profile.signedIn)
                }
            }
        } header: { Text("Add-ons") } footer: {
            Text("One-tap install for subtitle add-ons. Requires being logged in.")
        }
        .alert("Couldn't install add-on", isPresented: Binding(
            get: { installError != nil }, set: { if !$0 { installError = nil } }
        )) {
            Button("OK", role: .cancel) { installError = nil }
        } message: { Text(installError ?? "") }
    }

    /// Bytes used by downloaded files in Documents (where DownloadManager stores them).
    static func downloadsSize() -> String {
        let fm = FileManager.default
        guard let root = fm.urls(for: .documentDirectory, in: .userDomainMask).first,
              let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
        else { return "" }
        var total: Int64 = 0
        for case let url as URL in walker {
            total += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    @ViewBuilder private var account: some View {
        Section {
            if profile.signedIn {
                HStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: 40)).foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Signed in").font(.headline)
                        Text("\(profile.library.count) titles · \(profile.installed.count) add-ons")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Button("Sync library and add-ons") { Task { await profile.refresh() } }
                Button("Log out", role: .destructive) { discord.disconnect(); profile.logout() }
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
        } header: { Text("Account") } footer: {
            if !profile.signedIn {
                Text("Your session stays in memory until you log out or the app closes.")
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
                Toggle("Share what I'm watching", isOn: $sharePlayback)
                    .onChange(of: sharePlayback) { _ in discord.sharingChanged() }
                Button("Disconnect Discord", role: .destructive) { discord.disconnect() }
            case 5:
                Text("Discord framework unavailable. Check your signed IPA.").foregroundStyle(.secondary)
            default:
                if discord.status == 3 { Text("Couldn't connect to Discord. Please try again.").foregroundColor(.red) }
                Button("Link Discord") { discord.link() }
            }
        } header: { Text("Integrations · Discord Rich Presence") } footer: {
            Text("Linking opens Discord (or Safari) so you can choose the right account. While sharing, your profile shows the title and playback time. Lasts for this session.")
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
    @AppStorage("player.preferredAudioLang") private var audioLang = ""
    @AppStorage("player.preferredSubLang") private var subLang = "en"
    @AppStorage("player.backgroundPlay") private var backgroundPlay = true
    @AppStorage("player.doubleTapCenter") private var doubleTapCenter = "playPause"
    @AppStorage("player.holdSpeed") private var holdSpeed = 2.0
    @AppStorage("player.bufferSeconds") private var bufferSeconds = 30.0
    @AppStorage("player.hdr") private var hdr = true
    @AppStorage("player.preferFFmpeg") private var preferFFmpeg = false
    @AppStorage("player.audioBoost") private var audioBoost = false
    @AppStorage("player.matchFrameRate") private var matchFrameRate = false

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
                Toggle("Auto-play next episode", isOn: $autoNext)
                Toggle("Auto-skip intros", isOn: $skipIntroAuto)
                Toggle("Gestures (seek, brightness, volume)", isOn: $gestures)
                Picker("Default speed", selection: $defaultSpeed) {
                    ForEach(Self.speeds, id: \.self) { Text(String(format: "%gx", $0)).tag($0) }
                }
                Toggle("Background playback", isOn: $backgroundPlay)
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
            Section("Video & audio") {
                Picker("Buffer", selection: $bufferSeconds) {
                    Text("10 s").tag(10.0)
                    Text("30 s").tag(30.0)
                    Text("60 s").tag(60.0)
                    Text("120 s").tag(120.0)
                }
                Toggle("HDR & Dolby Vision", isOn: $hdr)
                Toggle("Always use FFmpeg engine", isOn: $preferFFmpeg)
                Toggle("Volume boost", isOn: $audioBoost)
                Toggle("Match frame rate", isOn: $matchFrameRate)
            }
            Section("Languages") {
                Picker("Audio", selection: $audioLang) {
                    Text("Default").tag("")
                    ForEach(Self.languages, id: \.code) { Text($0.name).tag($0.code) }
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
                    LabeledContent("Downloads", value: SettingsView.downloadsSize())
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
