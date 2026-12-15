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

    var body: some View {
        NavigationStack {
            Form {
                account
                Section("General") {
                    NavigationLink { Addons() } label: {
                        Label("Add-ons", systemImage: "puzzlepiece.extension")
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
        }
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
