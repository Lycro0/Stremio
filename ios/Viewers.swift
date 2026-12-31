import SwiftUI
import UIKit
import PhotosUI
import ImageIO

private let profileRed = NetflixTheme.accent

extension ViewerPrefs {
    static func session(_ id: String) -> SessionStore {
        if id == Viewer.primary { return .standard() }
        return SessionStore(secure: KeychainStorage(service: suite(id)), mirror: DefaultsStorage(defaults(id)))
    }
}

@MainActor final class ViewerDirectory: ObservableObject {
    private static let storage = "viewers.records.v1"
    @Published private(set) var people: [Viewer]
    @Published private(set) var active: Viewer
    @Published private(set) var session: Profile
    var defaults: UserDefaults { ViewerPrefs.defaults(active.id) }

    init() {
        let saved = UserDefaults.standard.data(forKey: Self.storage)
            .flatMap { try? JSONDecoder().decode([Viewer].self, from: $0) } ?? []
        let list = saved.isEmpty ? [Viewer(id: Viewer.primary, name: "Me")] : saved
        let initial = list.first { $0.id == ViewerPrefs.selectedID } ?? list[0]
        people = list
        active = initial
        UserDefaults.standard.set(initial.id, forKey: ViewerPrefs.selection)
        session = Profile(store: ViewerPrefs.session(initial.id), deviceOnly: initial.deviceOnly == true)
    }

    func select(_ viewer: Viewer) {
        guard active.id != viewer.id, people.contains(where: { $0.id == viewer.id }) else { return }
        UserDefaults.standard.set(viewer.id, forKey: ViewerPrefs.selection)
        CollectionStore.activateViewer()
        session = Profile(store: ViewerPrefs.session(viewer.id), deviceOnly: viewer.deviceOnly == true)
        active = viewer
    }

    func save(_ viewer: Viewer) {
        if let index = people.firstIndex(where: { $0.id == viewer.id }) {
            people[index] = viewer
            if active.id == viewer.id { active = viewer }
        } else {
            people.append(viewer)
        }
        persist()
    }

    private static let pins = KeychainStorage(service: "net.lycro.stremiooled.viewer-lock")

    func verify(_ viewer: Viewer, pin: String) -> Bool {
        guard let key = viewer.pinReference?.uuidString else { return false }
        return Self.pins.data(key) == Data(pin.utf8)
    }

    // A PIN is stored in Keychain only, never in the session's preferences mirror.
    // Stage a new reference first so a failed write leaves the old lock intact.
    func save(_ viewer: Viewer, newPIN: String?, removingPIN: Bool) -> Bool {
        var updated = viewer
        if let newPIN {
            let reference = UUID()
            let value = Data(newPIN.utf8)
            Self.pins.set(value, reference.uuidString)
            guard Self.pins.data(reference.uuidString) == value else { return false }
            updated.pinReference = reference
        } else if removingPIN {
            updated.pinReference = nil
        }
        save(updated)
        if let old = viewer.pinReference, updated.pinReference != old {
            Self.pins.set(nil, old.uuidString)
        }
        return true
    }

    func remove(_ viewer: Viewer) {
        guard viewer.id != active.id, viewer.id != Viewer.primary,
              UUID(uuidString: viewer.id) != nil,
              !DownloadManager.shared.hasPersonalDownloads(viewer.id) else { return }
        if let key = viewer.pinReference { Self.pins.set(nil, key.uuidString) }
        ViewerPrefs.session(viewer.id).clear()
        for key in RatingKeys.allCases { _ = key.save("", for: viewer.id) }
        UserDefaults.standard.removePersistentDomain(forName: ViewerPrefs.suite(viewer.id))
        CollectionStore.removeViewerFile(viewer.id)
        people.removeAll { $0.id == viewer.id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(people) {
            UserDefaults.standard.set(data, forKey: Self.storage)
        }
    }
}

struct ViewerAvatar: View {
    let viewer: Viewer
    let size: CGFloat
    private var index: Int { Viewer.symbols.indices.contains(viewer.icon) ? viewer.icon : 0 }
    var body: some View {
        let tones: [Color] = [profileRed, Color(white: 0.32), Color(red: 0.57, green: 0.04, blue: 0.13)]
        ZStack {
            LinearGradient(colors: [tones[index % 3], Color(red: 0.09, green: 0.01, blue: 0.03)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let data = viewer.picture, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if index == 0 {
                Text(String(viewer.name.prefix(1)).uppercased()).font(.system(size: size * 0.5, weight: .bold, design: .rounded))
            } else {
                Image(systemName: Viewer.symbols[index]).font(.system(size: size * 0.43, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.14, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct ViewerPicker: View {
    @EnvironmentObject private var viewers: ViewerDirectory
    @Environment(\.dismiss) private var dismiss
    let didSelect: (() -> Void)?
    let showSettings: Bool
    init(didSelect: (() -> Void)? = nil, showSettings: Bool = true) {
        self.didSelect = didSelect
        self.showSettings = showSettings
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    // Pick once before sign-in. No profile or history data goes to the studio.
    private static let features: [(title: String, year: String)] = [
        ("Shrek", "2001"),
        ("Shrek 2", "2004"),
        ("The Croods", "2013"),
        ("Rise of the Guardians", "2012"),
        ("Kung Fu Panda", "2008"),
        ("Kung Fu Panda 2", "2011"),
        ("Madagascar", "2005"),
        ("Trolls", "2016"),
        ("Home", "2015"),
        ("How to Train Your Dragon", "2010"),
        ("How to Train Your Dragon 2", "2014"),
        ("Megamind", "2010"),
        ("The Boss Baby", "2017"),
        ("Abominable", "2019"),
        ("Spirit Stallion of the Cimarron", "2002"),
        ("The Prince of Egypt", "1998"),
        ("Puss in Boots", "2011"),
        ("Monsters vs Aliens", "2009"),
        ("Bee Movie", "2007"),
    ]
    @State private var feature = Int.random(in: 0..<ViewerPicker.features.count)
    private var film: (title: String, year: String) { Self.features[feature] }
    private var studio: String {
        let slug = film.title.lowercased().replacingOccurrences(of: " ", with: "-")
        return "https://www.dreamworks.com/storage/movies/\(slug)/\(slug)-"
    }
    @State private var posterVisible = false
    @State private var logoVisible = false
    @State private var selected: String?
    @State private var edit = false
    @State private var draft: Viewer?
    @State private var unlocked = false
    @State private var needsPIN = false
    @State private var pendingNew = false
    @State private var challenge: Viewer?
    @State private var verified: Viewer?

    private func manage(new: Bool) {
        if Parental.settingsLocked && !unlocked {
            pendingNew = new
            needsPIN = true
        } else if new {
            draft = Viewer(name: "", icon: viewers.people.count % Viewer.symbols.count, deviceOnly: true)
        } else {
            edit.toggle()
        }
    }

    private func choose(_ viewer: Viewer) {
        if viewer.pinReference != nil {
            challenge = viewer
        } else {
            open(viewer)
        }
    }

    private func open(_ viewer: Viewer) {
        guard selected == nil else { return }
        if edit { draft = viewer; return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82)) {
            selected = viewer.id
        }
        Task { @MainActor in
            if !reduceMotion { try? await Task.sleep(nanoseconds: 460_000_000) }
            viewers.select(viewer)
            if let didSelect { didSelect() } else { dismiss() }
        }
    }

    private func control(_ label: String, icon: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.title2)
                    .frame(width: size, height: size)
                    .background(.white.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.14))
                Text(label)
            }
        }
    }

    private func grid(width: CGFloat) -> some View {
        let size = min(80, max(54, width * 0.165))
        let count = min(viewers.people.count, width < 370 ? 3 : 4)
        let gap = min(24, width * 0.045)
        let columns = Array(repeating: GridItem(.fixed(size + 14), spacing: gap, alignment: .top), count: max(1, count))
        return VStack(spacing: 14) {
            Text(edit ? "Edit profiles" : "Choose your profile")
                .foregroundStyle(.white.opacity(0.8)).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(viewers.people) { viewer in
                    Button { choose(viewer) } label: {
                        VStack(spacing: 7) {
                            ViewerAvatar(viewer: viewer, size: size)
                                .overlay(alignment: .bottomTrailing) {
                                    if edit || viewer.pinReference != nil {
                                        Image(systemName: edit ? "pencil" : "lock.fill")
                                            .frame(width: 24, height: 24).background(NetflixTheme.card, in: Circle())
                                    }
                                }
                            Text(viewer.name).lineLimit(2).minimumScaleFactor(0.78)
                        }
                    }
                    .accessibilityLabel(viewer.name + (viewer.pinReference == nil ? "" : ", PIN protected"))
                    .accessibilityHint(edit ? "Edit profile" : "Open profile")
                    .accessibilityAddTraits(viewer.id == viewers.active.id ? .isSelected : [])
                }
            }
            HStack(spacing: gap + 14) {
                control("Add", icon: "plus", size: size) { manage(new: true) }
                control(edit ? "Done" : "Edit", icon: edit ? "checkmark" : "pencil", size: size) { manage(new: false) }
            }
            if edit {
                Text("Profiles have separate settings, favourites and sign-in. Device-only libraries stay on this phone. Cloud profiles on the same account share history and add-ons. Older downloads, servers and parental controls are shared.")
                    .foregroundStyle(.secondary).padding(.horizontal)
            }
        }.buttonStyle(.plain).multilineTextAlignment(.center).font(.footnote.weight(.medium))
    }

    @State private var settings = false

    private var switcher: some View {
        ScrollView {
            VStack(spacing: 20) {
                Button { choose(viewers.active) } label: {
                    VStack(spacing: 10) {
                        ViewerAvatar(viewer: viewers.active, size: 92)
                        Text(viewers.active.name).font(.title2.bold())
                        if viewers.active.pinReference != nil {
                            Label("PIN protected", systemImage: "lock.fill").font(.caption)
                        }
                    }.frame(maxWidth: .infinity).padding(16)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(alignment: .topTrailing) {
                            if edit { Image(systemName: "pencil").padding() }
                        }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: 18) {
                        ForEach(viewers.people.filter { $0.id != viewers.active.id }) { viewer in
                            Button { choose(viewer) } label: {
                                VStack(spacing: 7) {
                                    ViewerAvatar(viewer: viewer, size: 64)
                                        .overlay(alignment: .bottomTrailing) {
                                            if edit || viewer.pinReference != nil {
                                                Image(systemName: edit ? "pencil" : "lock.fill").padding(4)
                                                    .background(Color.black, in: Circle())
                                            }
                                        }
                                    Text(viewer.name).lineLimit(2).frame(width: 78)
                                }
                            }
                        }
                        control("Add Profile", icon: "plus", size: 64) { manage(new: true) }
                    }.font(.footnote).frame(minWidth: 0).padding(.horizontal, 4)
                }.fixedSize(horizontal: viewers.people.count < 3, vertical: true)
                Button(edit ? "Done" : "Manage Profiles") { manage(new: false) }
                    .font(.subheadline.bold()).padding(.horizontal, 16).frame(minHeight: 44)
                    .background(.white.opacity(0.1), in: Capsule())
                if showSettings {
                    Button { settings = true } label: {
                        HStack {
                            Label("App Settings", systemImage: "gearshape")
                            Spacer()
                            Image(systemName: "chevron.right")
                        }.padding().background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }.padding(16).buttonStyle(.plain)
        }
        .background(Color(white: 0.105).ignoresSafeArea())
        .sheet(isPresented: $settings) { SettingsView() }
    }

    var body: some View {
        NavigationStack {
            GeometryReader { bounds in
                Group {
                    if didSelect == nil {
                        switcher
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 0) {
                                Spacer(minLength: max(16, bounds.size.height * (edit ? 0.12 : 0.34)))
                                if !edit {
                                    ZStack {
                                        if !posterVisible || !logoVisible {
                                            StremioMark().frame(height: 52).foregroundStyle(.white)
                                        }
                                        CachedArtwork(url: URL(string: studio + "logo.png"),
                                                      name: "", slot: .logo, fit: true, onLoaded: { logoVisible = true })
                                            .opacity(posterVisible && logoVisible ? 1 : 0)
                                    }
                                    .frame(width: min(236, bounds.size.width * 0.5), height: 72)
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(posterVisible && logoVisible ? film.title : "Stremio")
                                    Text(posterVisible && logoVisible ? "DreamWorks Animation  ·  " + film.year : "B Y   L Y C R O")
                                        .font(.caption2.weight(.medium)).padding(.top, 8).padding(.bottom, 28)
                                }
                                grid(width: bounds.size.width)
                            }.padding(.bottom, 6).frame(maxWidth: .infinity, minHeight: bounds.size.height)
                        }
                        .background {
                            GeometryReader { geo in
                                ZStack(alignment: .top) {
                                    Color.black
                                    CachedArtwork(url: URL(string: studio + "hero-image-mobile.jpg"),
                                                  name: "", slot: .billboard, onLoaded: { posterVisible = true })
                                        .frame(width: geo.size.width, height: geo.size.height * 0.77).clipped()
                                        .mask(LinearGradient(stops: [
                                            .init(color: .white, location: 0.59),
                                            .init(color: .clear, location: 1)
                                        ], startPoint: .top, endPoint: .bottom))
                                    if posterVisible {
                                        LinearGradient(stops: [
                                            .init(color: .black.opacity(0.32), location: 0),
                                            .init(color: .clear, location: 0.16),
                                            .init(color: .clear, location: 0.66),
                                            .init(color: Color(red: 0.18, green: 0.30, blue: 0.44), location: 1)
                                        ], startPoint: .top, endPoint: .bottom)
                                    }
                                    if edit { Color.black.opacity(0.68) }
                                }.accessibilityHidden(true)
                            }.ignoresSafeArea()
                        }
                    }
                }
                .overlay {
                    if let viewer = viewers.people.first(where: { $0.id == selected }) {
                        Color.black.ignoresSafeArea()
                        ViewerAvatar(viewer: viewer, size: 84).transition(.scale.combined(with: .opacity))
                    }
                }
            }
            .navigationTitle(didSelect == nil ? "Profiles" : "")
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(didSelect == nil ? .visible : .hidden, for: .navigationBar)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if didSelect == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }.tint(.white).accessibilityLabel("Close")
                    }
                }
            }
            .disabled(selected != nil)
            .sheet(item: $challenge, onDismiss: {
                if let verified {
                    self.verified = nil
                    open(verified)
                }
            }) { viewer in
                PINPad(title: "Unlock " + viewer.name) { pin in
                    guard viewers.verify(viewer, pin: pin) else { return false }
                    verified = viewer
                    challenge = nil
                    return true
                }
            }
            .sheet(item: $draft) { viewer in
                ViewerEditor(draft: viewer).environmentObject(viewers)
            }
            .sheet(isPresented: $needsPIN, onDismiss: {
                if unlocked { manage(new: pendingNew) }
            }) {
                PINPad(title: "Enter PIN to manage profiles") { pin in
                    let valid = Parental.verify(pin: pin)
                    if valid { unlocked = true; needsPIN = false }
                    return valid
                }
            }
        }
        .preferredColorScheme(.dark).tint(profileRed)
    }
}

private struct ViewerEditor: View {
    @EnvironmentObject private var viewers: ViewerDirectory
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Viewer
    init(draft: Viewer) { _draft = State(initialValue: draft) }
    @State private var selection: PhotosPickerItem?
    @State private var failed = false
    @State private var loading = false
    @State private var removing = false
    @State private var choosingPIN = false
    @State private var newPIN: String?
    @State private var removingPIN = false
    @State private var pinError = false
    @State private var crop: ProfileCrop?

    private var isNew: Bool { !viewers.people.contains { $0.id == draft.id } }
    private var clean: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool {
        viewers.people.contains { $0.id != draft.id && $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame }
    }

    // Only the cropped thumbnail is stored. The original and its metadata are discarded.
    private nonisolated static func thumbnail(_ data: Data) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 1024]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private var hasPIN: Bool { newPIN != nil || (draft.pinReference != nil && !removingPIN) }

    private var pinSection: some View {
        Section {
            Button(hasPIN ? "Change profile PIN" : "Set profile PIN") { choosingPIN = true }
            if hasPIN {
                Button("Remove profile PIN", role: .destructive) {
                    removingPIN = true
                    newPIN = nil
                }
            }
        } footer: {
            Text("An optional PIN protects opening and editing this profile on this iPhone. Save to apply changes. Downloads saved before version 3 and media servers remain shared.")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 16) {
                        PhotosPicker(selection: $selection, matching: .images) {
                            ViewerAvatar(viewer: draft, size: 92)
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "pencil").font(.headline).frame(width: 30, height: 30)
                                        .foregroundStyle(.black).background(.white, in: Circle()).offset(x: 6, y: 6)
                                }
                        }.buttonStyle(.plain).accessibilityLabel("Choose profile photo")
                        if loading { ProgressView() }
                        if failed { Text("Couldn’t read this photo. Try another.").font(.footnote) }
                    }.frame(maxWidth: .infinity).padding(.vertical, 8)
                }.listRowBackground(Color.clear)
                Section("Name") {
                    TextField("Profile name", text: $draft.name)
                        .onChange(of: draft.name) { value in
                            if value.count > 30 { draft.name = String(value.prefix(30)) }
                        }
                    if duplicate { Text("Choose a different name.").font(.footnote).foregroundStyle(.secondary) }
                }
                Section {
                    if isNew {
                        Toggle("Device-only library", isOn: Binding(get: { draft.deviceOnly == true },
                                                                    set: { draft.deviceOnly = $0 })).tint(NetflixTheme.accent)
                    } else {
                        LabeledContent("Library", value: draft.deviceOnly == true ? "This iPhone" : "Stremio account")
                    }
                } footer: {
                    Text(draft.deviceOnly == true
                        ? "My List and progress stay separate on this iPhone. Account add-ons remain available after sign-in. Trakt playback events are off for this profile."
                        : "My List and progress sync with your Stremio account.")
                }
                pinSection
                Section("Choose an avatar") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 68))], spacing: 14) {
                        ForEach(Viewer.symbols.indices, id: \.self) { i in
                            Button {
                                selection = nil
                                draft.picture = nil
                                draft.icon = i
                                failed = false
                            } label: {
                                ViewerAvatar(viewer: Viewer(name: clean.isEmpty ? "A" : clean, icon: i), size: 62)
                                    .overlay(RoundedRectangle(cornerRadius: 9)
                                        .stroke(draft.picture == nil && draft.icon == i ? profileRed : .clear, lineWidth: 2))
                            }.buttonStyle(.plain).accessibilityLabel(Text(Viewer.iconLabels[i]))
                        }
                    }.padding(.vertical, 8)
                }
                if !isNew && draft.id != Viewer.primary && draft.id != viewers.active.id {
                    if DownloadManager.shared.hasPersonalDownloads(draft.id) {
                        Text("Open this profile and remove its downloads before deleting the profile.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Button("Delete profile", role: .destructive) { removing = true }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Color(white: 0.085).ignoresSafeArea())
            .navigationTitle(isNew ? "Add profile" : "Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        draft.name = clean
                        guard viewers.save(draft, newPIN: newPIN, removingPIN: removingPIN) else {
                            pinError = true
                            return
                        }
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        dismiss()
                    }.disabled(loading || clean.isEmpty || duplicate)
                }
            }
            .sheet(isPresented: $choosingPIN) {
                ProfilePINSetup { value in
                    newPIN = value
                    removingPIN = false
                    choosingPIN = false
                }
            }
            .sheet(item: $crop, onDismiss: { selection = nil }) { photo in
                AvatarCropView(photo: photo) { draft.picture = $0 }
            }
            .alert("Couldn’t save PIN. Unlock this iPhone and try again.", isPresented: $pinError) {
                Button("OK") {}
            }
            .confirmationDialog("Delete this profile and its local preferences, collections and sign-in? Your online account will remain.", isPresented: $removing, titleVisibility: .visible) {
                Button("Delete profile", role: .destructive) { viewers.remove(draft); dismiss() }
            }
            .task(id: selection) {
                loading = selection != nil
                guard let selected = selection else { return }
                failed = false
                let data = try? await selected.loadTransferable(type: Data.self)
                guard !Task.isCancelled, selection == selected else { return }
                if let data, let image = await Task.detached(priority: .userInitiated, operation: {
                    Self.thumbnail(data)
                }).value {
                    guard !Task.isCancelled, selection == selected else { return }
                    crop = ProfileCrop(image: image)
                } else if !Task.isCancelled { failed = true; selection = nil }
                loading = false
            }
        }.preferredColorScheme(.dark).tint(profileRed)
    }
}

private struct ProfilePINSetup: View {
    let done: (String) -> Void
    @State private var first: String?

    var body: some View {
        if let first {
            PINPad(title: "Confirm profile PIN") { value in
                guard value == first else { return false }
                done(value)
                return true
            }.id("confirm")
        } else {
            PINPad(title: "Choose a 4-digit PIN") { value in
                first = value
                return true
            }.id("choose")
        }
    }
}

private struct ProfileCrop: Identifiable {
    let id = UUID()
    let image: CGImage
}

private struct AvatarCropView: View {
    let photo: ProfileCrop
    let done: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var zoom = 1.0
    @State private var x = 0.5
    @State private var y = 0.5

    private var square: CGImage {
        let image = photo.image
        let side = Int(Double(min(image.width, image.height)) / zoom)
        let area = CGRect(x: Int(Double(image.width - side) * x), y: Int(Double(image.height - side) * y),
                          width: side, height: side)
        return image.cropping(to: area) ?? image
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(decorative: square, scale: 1).resizable().scaledToFit()
                        .frame(maxWidth: 260).clipShape(Circle())
                    Slider(value: $zoom, in: 1...3) { Text("Zoom") }
                        minimumValueLabel: { Image(systemName: "minus.magnifyingglass") }
                        maximumValueLabel: { Image(systemName: "plus.magnifyingglass") }
                    Slider(value: $x) { Text("Horizontal position") }
                        minimumValueLabel: { Image(systemName: "arrow.left") }
                        maximumValueLabel: { Image(systemName: "arrow.right") }
                    Slider(value: $y) { Text("Vertical position") }
                        minimumValueLabel: { Image(systemName: "arrow.up") }
                        maximumValueLabel: { Image(systemName: "arrow.down") }
                }.padding(24)
            }
            .navigationTitle("Frame your photo").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use Photo") {
                        let format = UIGraphicsImageRendererFormat()
                        format.scale = 1
                        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 360), format: format)
                        let image = renderer.image { _ in
                            UIImage(cgImage: square).draw(in: CGRect(x: 0, y: 0, width: 360, height: 360))
                        }
                        if let data = image.jpegData(compressionQuality: 0.9) { done(data); dismiss() }
                    }
                }
            }
        }
    }
}
