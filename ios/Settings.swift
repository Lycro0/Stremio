import SwiftUI

/// Settings tab modelled on the official Stremio iOS layout: account first, then
/// integrations, add-ons and about. Only options that change behaviour are shown.
struct SettingsView: View {
    @EnvironmentObject private var viewers: ViewerDirectory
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
    private let accent = Color(red: 207.0/255, green: 16.0/255, blue: 43.0/255)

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
                account
                Section("General") {
                    NavigationLink { Addons() } label: {
                        LabeledContent("Add-ons", value: String(profile.installed.count))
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
                    Toggle("Hide media server icons on Home",isOn:$hideServers).tint(NetflixTheme.accent)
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
                Section("Open a video") {
                    TextField("HTTPS video or HLS link", text: $direct)
                        .keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if let url = URL(string: direct), url.scheme == "https", url.host != nil {
                        Button("Play video") { source = Source(name: "Video", url: url); direct = "" }
                    }
                }
                Section("About stremio") {
                    LabeledContent("Version", value: version)
                    Link("Source code (GPL-3.0)", destination: URL(string: "https://github.com/Lycro0/Stremio")!)
                    Link("Terms of Service", destination: URL(string: "https://www.stremio.com/tos")!)
                    Link("Privacy Policy", destination: URL(string: "https://www.stremio.com/privacy")!)
                }
            }
            .tint(accent)
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Settings")
            .sheet(isPresented: $choosingViewer) { ViewerPicker() }
            .confirmationDialog("Log out of stremio on this profile?", isPresented: $signingOut, titleVisibility: .visible) {
                Button("Log out", role: .destructive) { profile.logout() }
            }
            .fullScreenCover(item: $source) { item in Cinema(source: item, videoID: nil) {} }
            .onAppear { storageUsed = Self.downloadsSize() }
        }
    }

    @State private var storageUsed = ""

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
                Toggle("Auto-skip intros", isOn: $skipIntroAuto).tint(NetflixTheme.accent)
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
                Picker("Audio", selection: $audioLang) {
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
