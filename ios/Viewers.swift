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

    func remove(_ viewer: Viewer) {
        guard viewer.id != active.id, viewer.id != Viewer.primary,
              UUID(uuidString: viewer.id) != nil else { return }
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
        .clipShape(RoundedRectangle(cornerRadius: min(8, size * 0.19), style: .continuous))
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
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(120)), count: 2), spacing: 26) {
            ForEach(viewers.people) { viewer in
                Button { choose(viewer) } label: {
                    VStack(spacing: 10) {
                        ViewerAvatar(viewer: viewer, size: 108)
                            .overlay(RoundedRectangle(cornerRadius: 8)
                                .stroke(viewer.id == viewers.active.id ? profileRed : .clear, lineWidth: 2))
                            .overlay(alignment: .bottomTrailing) {
                                if edit {
                                    Image(systemName: "pencil").padding(8).background(.black, in: Circle())
                                }
                            }
                        Text(viewer.name).lineLimit(1).minimumScaleFactor(0.75)
                    }
                }
                .scaleEffect(selected == viewer.id && !reduceMotion ? 1.12 : 1)
                .opacity(selected == nil || selected == viewer.id ? 1 : 0)
                .accessibilityAddTraits(viewer.id == viewers.active.id ? .isSelected : [])
            }
            Button { manage(new: true) } label: {
                VStack(spacing: 10) {
                    Image(systemName: "plus").font(.largeTitle)
                        .frame(width: 108, height: 108)
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(.white.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    Text("Add Profile")
                }
            }.opacity(selected == nil ? 1 : 0)
        }.buttonStyle(.plain).font(.system(size: 13, weight: .medium))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { bounds in
                ScrollView {
                    VStack(spacing: 28) {
                        Text(edit ? "Edit profiles" : "Who’s watching?")
                            .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        grid
                        if edit {
                            Text("Each profile has separate settings, favourites and sign-in. Device-only libraries keep My List and progress on this phone. Cloud profiles on the same account share history and add-ons. Downloads, servers and parental controls are shared on this device.")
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

    private var isNew: Bool { !viewers.people.contains { $0.id == draft.id } }
    private var clean: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool {
        viewers.people.contains { $0.id != draft.id && $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame }
    }

    // Only the cropped thumbnail is stored. The original and its metadata are discarded.
    private func thumbnail(_ data: Data) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                       kCGImageSourceCreateThumbnailWithTransform: true,
                       kCGImageSourceThumbnailMaxPixelSize: 640]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let side = min(image.width, image.height)
        let crop = CGRect(x: CGFloat((image.width - side)/2), y: CGFloat((image.height - side)/2),
                          width: CGFloat(side), height: CGFloat(side))
        guard let square = image.cropping(to: crop) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 240), format: format)
        return renderer.image { _ in UIImage(cgImage: square).draw(in: CGRect(x: 0, y: 0, width: 240, height: 240)) }
            .jpegData(compressionQuality: 0.85)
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
                                    .overlay(RoundedRectangle(cornerRadius: 12)
                                        .stroke(draft.picture == nil && draft.icon == i ? profileRed : .clear, lineWidth: 2))
                            }.buttonStyle(.plain).accessibilityLabel(Text(Viewer.iconLabels[i]))
                        }
                    }.padding(.vertical, 8)
                }
                if !isNew && draft.id != Viewer.primary && draft.id != viewers.active.id {
                    Button("Delete profile", role: .destructive) { removing = true }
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
                        viewers.save(draft)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        dismiss()
                    }.disabled(loading || clean.isEmpty || duplicate)
                }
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
                if let data, let image = thumbnail(data) { draft.picture = image }
                else { failed = true }
                loading = false
            }
        }.preferredColorScheme(.dark).tint(profileRed)
    }
}
