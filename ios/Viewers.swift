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
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct ViewerPicker: View {
    @EnvironmentObject private var viewers: ViewerDirectory
    @Environment(\.dismiss) private var dismiss
    let didSelect: (() -> Void)?
    init(didSelect: (() -> Void)? = nil) { self.didSelect = didSelect }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
            if !reduceMotion { try? await Task.sleep(nanoseconds: 220_000_000) }
            viewers.select(viewer)
            if let didSelect { didSelect() } else { dismiss() }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 124, maximum: 160), spacing: 16)], spacing: 28) {
            ForEach(viewers.people) { viewer in
                Button { choose(viewer) } label: {
                    VStack(spacing: 12) {
                        ViewerAvatar(viewer: viewer, size: 108)
                            .padding(4)
                            .overlay(Circle()
                                .stroke(viewer.id == viewers.active.id ? profileRed : .clear, lineWidth: 2))
                            .overlay(alignment: .bottomTrailing) {
                                if edit || viewer.pinReference != nil {
                                    Image(systemName: edit ? "pencil" : "lock.fill")
                                        .frame(width: 32, height: 32).background(NetflixTheme.card, in: Circle())
                                        .overlay(Circle().stroke(.black, lineWidth: 2))
                                }
                            }
                        Text(viewer.name).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.75)
                    }
                }
                .accessibilityLabel(viewer.name + (viewer.pinReference == nil ? "" : ", PIN protected"))
                .accessibilityHint(edit ? "Edit profile" : "Open profile")
                .scaleEffect(selected == viewer.id && !reduceMotion ? 1.12 : 1)
                .opacity(selected == nil || selected == viewer.id ? 1 : 0)
                .accessibilityAddTraits(viewer.id == viewers.active.id ? .isSelected : [])
            }
            Button { manage(new: true) } label: {
                VStack(spacing: 12) {
                    Image(systemName: "plus").font(.largeTitle)
                        .frame(width: 116, height: 116)
                        .overlay(Circle()
                            .stroke(.white.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    Text("Add Profile")
                }
            }.opacity(selected == nil ? 1 : 0)
        }.buttonStyle(.plain).font(.subheadline.weight(.semibold))
            .frame(maxWidth: 440)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { bounds in
                ScrollView {
                    VStack(spacing: 28) {
                        Text(edit ? "Edit profiles" : "Who’s watching?")
                            .font(.largeTitle.bold()).tracking(-0.6)
                            .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                        grid
                        if edit {
                            Text("Each profile has separate settings, favourites and sign-in. Device-only libraries keep My List and progress on this phone. Cloud profiles on the same account share history and add-ons. New downloads belong to this profile. Older downloads, servers and parental controls are shared on this device.")
                                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                                .frame(maxWidth: 440)
                        }
                    }.padding(20).frame(maxWidth: .infinity, minHeight: bounds.size.height)
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("STREMIO").font(.system(size: 21, weight: .black)).tracking(1).foregroundColor(profileRed)
                }
                if didSelect == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() }.tint(.white) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { manage(new: false) } label: {
                        Label(edit ? "Done" : "Edit profiles", systemImage: edit ? "checkmark" : "pencil")
                    }.tint(.white)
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
                        ViewerAvatar(viewer: draft, size: 120)
                        PhotosPicker(selection: $selection, matching: .images) {
                            Label(loading ? "Loading…" : "Choose photo", systemImage: "photo")
                        }.buttonStyle(.bordered)
                        if failed { Text("Couldn’t read this photo. Try another.").font(.footnote) }
                    }.frame(maxWidth: .infinity).padding(.vertical, 8)
                }.listRowBackground(Color.black)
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
                                    .overlay(Circle()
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
            .scrollContentBackground(.hidden).background(Color.black.ignoresSafeArea())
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
