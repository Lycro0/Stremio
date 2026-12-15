import SwiftUI
import AVKit

@main struct OLED: App {
    @StateObject var discord = DiscordPresence()
    @StateObject var profile = Profile()
    var body: some Scene {
        WindowGroup {
            TabView {
                Browse().tabItem { Label("Discover", systemImage:"sparkles.tv") }
                Browse(library:true).tabItem { Label("Library",systemImage:"rectangle.stack") }
                NavigationStack { Addons() }.tabItem { Label("Add-ons",systemImage:"puzzlepiece.extension") }
                Account().tabItem { Label("Account",systemImage:"person.crop.circle") }
            }
            .environmentObject(profile).environmentObject(discord)
            .preferredColorScheme(.dark)
            .tint(Color(red:0.98,green:0.16,blue:0.24))
        }
    }
}

struct Browse: View {
    var library = false
    @EnvironmentObject var profile: Profile
    @State private var type = "movie"
    @State private var query = ""
    @State private var titles = [Title]()
    @State private var message = ""
    @State private var loading = false
    init(library: Bool = false) { self.library = library }
    var items: [Title] {
        library ? profile.library.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) } : titles
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                if !library {
                    Picker("Type",selection:$type) {
                        Text("Movies").tag("movie")
                        Text("Series").tag("series")
                    }.pickerStyle(.segmented).padding(.horizontal)
                }
                if loading { ProgressView().padding() }
                if items.isEmpty && !loading {
                    Text(library ? (profile.signedIn ? "No saved titles here." : "Sign in from Account to load your library.") : message)
                        .foregroundStyle(.secondary).padding()
                }
                LazyVGrid(columns:[GridItem(.adaptive(minimum:104),spacing:12)],spacing:20) {
                    ForEach(items) { title in
                        NavigationLink(value:title) {
                            VStack(alignment:.leading,spacing:7) {
                                Color(white:0.075).aspectRatio(2/3,contentMode:.fit).overlay {
                                    AsyncImage(url:title.poster) { image in image.resizable().scaledToFill() }
                                    placeholder: { Image(systemName:"film").foregroundColor(.gray) }
                                }.clipShape(RoundedRectangle(cornerRadius:11))
                                Text(title.name).font(.caption.weight(.semibold)).lineLimit(2,reservesSpace:true)
                                    .multilineTextAlignment(.leading)
                            }
                        }.buttonStyle(.plain)
                    }
                }.padding()
            }
            .background(Color.black)
            .navigationTitle(library ? "Library" : "Discover")
            .navigationDestination(for:Title.self) { Detail(title:$0) }
            .searchable(text:$query,prompt:"Search titles")
            .refreshable { if library { await profile.refresh() } else { await load() } }
            .task(id:type + ":" + query) { if !library { await load() } }
        }
    }
    func load() async {
        loading = true
        do {
            if !query.isEmpty { try await Task.sleep(nanoseconds:350_000_000) }
            let data = try await API.catalog(type,query.trimmingCharacters(in:.whitespacesAndNewlines))
            try Task.checkCancellation()
            titles = data
            message = "No results found."
        } catch {
            if Task.isCancelled { return }
            titles = []
            message = "Couldn’t load titles. Pull down to retry."
        }
        loading = false
    }
}

struct Account: View {
    @EnvironmentObject var discord: DiscordPresence
    @EnvironmentObject var profile: Profile
    @State private var email = ""
    @State private var password = ""
    @State private var direct = ""
    @State private var source: Source?
    var body: some View {
        NavigationStack {
            Form {
                Section("Stremio") {
                    if profile.signedIn {
                        Label("Signed in",systemImage:"checkmark.circle.fill")
                        Text("\(profile.library.count) titles · \(profile.installed.count) installed add-ons")
                        NavigationLink("Installed add-ons") { Addons() }
                        Button("Refresh library and add-ons") { Task { await profile.refresh() } }
                        Button("Sign out",role:.destructive) { discord.disconnect(); profile.logout() }
                    } else {
                        TextField("Email",text:$email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        SecureField("Password",text:$password)
                        Button("Sign in") {
                            let input = password
                            password = ""
                            Task { await profile.login(email.trimmingCharacters(in:.whitespacesAndNewlines),input) }
                        }.disabled(email.isEmpty || password.isEmpty || profile.busy)
                        if profile.busy { ProgressView() }
                        Text("Your session stays in memory until you sign out or the app closes.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if !profile.error.isEmpty { Text(profile.error).foregroundColor(.red) }
                }
                Section {
                    switch discord.status {
                    case 1:
                        ProgressView("Connecting to Discord")
                        Button("Cancel") { discord.disconnect() }
                    case 2, 4:
                        Label(discord.status == 2 ? "Sharing on Discord" : "Discord rejected an update", systemImage:"person.2.fill")
                        Button("Stop sharing and disconnect",role:.destructive) { discord.disconnect() }
                    case 5:
                        Text("Discord framework unavailable. Check your signed IPA.")
                    default:
                        if discord.status == 3 { Text("Couldn’t connect to Discord. Please try again.") }
                        Button("Link Discord and share playback") { discord.link() }
                    }
                } header: { Text("Discord Rich Presence") } footer: {
                    Text("While linked, your profile can show the title, episode and playback time. Sharing is optional and lasts for this session.")
                }
                Section("Open a video") {
                    TextField("HTTPS video or HLS link", text:$direct).keyboardType(.URL).autocorrectionDisabled().textInputAutocapitalization(.never)
                    if let url = URL(string:direct), url.scheme == "https", url.host != nil {
                        Button("Play video") { source = Source(name:"Video",url:url); direct = "" }
                    }
                }
                Section { Text("Stremio OLED · Lycro0").foregroundStyle(.secondary) }
            }.scrollContentBackground(.hidden).background(Color.black).navigationTitle("Account")
            .fullScreenCover(item:$source) { item in Cinema(source:item,videoID:nil) {} }
        }
    }
}
