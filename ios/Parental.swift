import SwiftUI
import UIKit
import Security

// MARK: - Parental controls model

enum Parental {
    private static let d = UserDefaults.standard
    private static let keychainService = "net.lycro.stremiooled.parental"
    private static let keychainAccount = "pin"

    static let ratings: [String] = ["G", "PG", "PG-13", "R", "NC-17", "TV-Y", "TV-G", "TV-PG", "TV-14", "TV-MA"]

    static var enabled: Bool {
        get { d.bool(forKey: "parental.enabled") && hasPIN }
        set { d.set(newValue, forKey: "parental.enabled") }
    }
    static var maxRating: String {
        get { d.string(forKey: "parental.maxRating") ?? "PG-13" }
        set { d.set(newValue, forKey: "parental.maxRating") }
    }
    static var strict: Bool {
        get { d.bool(forKey: "parental.strict") }
        set { d.set(newValue, forKey: "parental.strict") }
    }
    static var hideAdult: Bool {
        get { d.object(forKey: "parental.hideAdult") as? Bool ?? true }
        set { d.set(newValue, forKey: "parental.hideAdult") }
    }
    static var requirePINForSettings: Bool {
        get { d.bool(forKey: "parental.requireSettingsPIN") }
        set { d.set(newValue, forKey: "parental.requireSettingsPIN") }
    }
    /// True when Settings should be gated behind the PIN.
    static var settingsLocked: Bool { enabled && requirePINForSettings }

    // MARK: Rating levels (movie and TV scales share one ladder)
    static func level(_ raw: String?) -> Int? {
        guard var s = raw?.uppercased().trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.hasPrefix("RATED ") { s = String(s.dropFirst(6)) }
        s = s.replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "_", with: "-")
        if s.hasPrefix("TV") && !s.hasPrefix("TV-") { s = "TV-" + s.dropFirst(2) }
        switch s {
        case "TV-Y": return 0
        case "G", "TV-G", "TV-Y7", "TV-Y7-FV", "U": return 1
        case "PG", "TV-PG": return 2
        case "PG-13", "TV-14", "12", "12A": return 3
        case "R", "TV-MA", "15", "16": return 4
        case "NC-17", "X", "18", "18+", "XXX": return 5
        default: return nil // NR, Unrated, unknown
        }
    }

    static func isAdultGenre(_ g: String) -> Bool {
        let l = g.lowercased()
        return l.contains("erotic") || l.contains("adult") || l.contains("porn") || l.contains("hentai") || l == "xxx"
    }

    static func allows(certification: String?, genres: [String]) -> Bool {
        guard enabled else { return true }
        if hideAdult && genres.contains(where: isAdultGenre) { return false }
        let cap = level(maxRating) ?? 3
        guard let lv = level(certification) else { return !strict }
        return lv <= cap
    }

    // MARK: PIN (Keychain)
    static var hasPIN: Bool { readPIN() != nil }

    static func verify(pin: String) -> Bool {
        guard let stored = readPIN() else { return false }
        return stored == pin
    }

    @discardableResult
    static func setPIN(_ pin: String) -> Bool {
        guard pin.count == 4, pin.allSatisfy(\.isNumber), let data = pin.data(using: .utf8) else { return false }
        let identity: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        let result = SecItemUpdate(identity as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard result == errSecItemNotFound else { return result == errSecSuccess }
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func removePIN() {
        deletePIN()
        d.set(false, forKey: "parental.enabled")
    }

    private static func deletePIN() {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(q as CFDictionary)
    }

    private static func readPIN() -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

private let parentalAccent = NetflixTheme.accent

// MARK: - PIN pad

struct PINPad: View {
    let title: String
    let onSubmit: (String) -> Bool
    @State private var entry = ""
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    init(title: String, onSubmit: @escaping (String) -> Bool) {
        self.title = title
        self.onSubmit = onSubmit
    }

    private let rows: [[String]] = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["", "0", "del"]]

    var body: some View {
        ScrollView {
        VStack(spacing: 20) {
            Text(title).font(.title3.weight(.semibold)).foregroundColor(.white)
            HStack(spacing: 18) {
                ForEach(0..<4, id: \.self) { i in
                    Circle()
                        .strokeBorder(failed ? parentalAccent : Color.white.opacity(0.6), lineWidth: 1.5)
                        .background(Circle().fill(i < entry.count ? (failed ? parentalAccent : Color.white) : Color.clear))
                        .frame(width: 14, height: 14)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("PIN")
            .accessibilityValue("\(entry.count) of 4 digits")
            Text(failed ? "Incorrect PIN" : " ").font(.footnote).foregroundColor(parentalAccent)
            VStack(spacing: 14) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: 22) {
                        ForEach(row, id: \.self) { key in keyView(key) }
                    }
                }
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity)
        }
        .background(Color.black.ignoresSafeArea())
    }

    @ViewBuilder private func keyView(_ key: String) -> some View {
        if key.isEmpty {
            Button("Cancel") { dismiss() }
                .foregroundColor(.white).frame(width: 72, height: 72)
                .keyboardShortcut(.cancelAction)
        } else {
            Button { tap(key) } label: {
                Group {
                    if key == "del" { Image(systemName: "delete.left").font(.title2) }
                    else { Text(key).font(.title.weight(.medium)) }
                }
                .foregroundColor(.white)
                .frame(width: 72, height: 72)
                .background(Circle().fill(key == "del" ? Color.clear : Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(key == "del" ? "Delete digit" : key)
        }
    }

    private func tap(_ key: String) {
        if key == "del" { if !entry.isEmpty { entry.removeLast() }; return }
        guard entry.count < 4 else { return }
        failed = false
        entry.append(key)
        if entry.count == 4 {
            let pin = entry
            // Clear before the callback can swap sheets or reset the view.
            entry = ""
            if !onSubmit(pin) {
                failed = true
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                UIAccessibility.post(notification: .announcement, argument: "Incorrect PIN")
            }
        }
    }
}

// MARK: - PIN setup (enter + confirm)

private struct PINSetupView: View {
    let onDone: (Bool) -> Void
    @State private var first: String?

    var body: some View {
        NavigationView {
            Group {
                if let first {
                    PINPad(title: "Confirm PIN") { pin in
                        guard pin == first else { self.first = nil; return false }
                        onDone(Parental.setPIN(pin))
                        return true
                    }
                    .id("confirm")
                } else {
                    PINPad(title: "Choose a 4-digit PIN") { pin in first = pin; return true }
                        .id("first")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onDone(false) }.foregroundColor(parentalAccent)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - Settings

struct ParentalSettingsView: View {
    private enum Sheet: Identifiable {
        case setup, verifyThenDisable, verifyThenChange, verifyThenRemove
        var id: Int { hashValue }
    }

    @State private var enabled = Parental.enabled
    @State private var maxRating = Parental.maxRating
    @State private var strict = Parental.strict
    @State private var hideAdult = Parental.hideAdult
    @State private var requireSettings = Parental.requirePINForSettings
    @State private var hasPIN = Parental.hasPIN
    @State private var sheet: Sheet?

    var body: some View {
        Form {
            Section(footer: Text("Titles above the selected rating are blurred and need the PIN to open.")) {
                Toggle("Parental Controls", isOn: Binding(
                    get: { enabled },
                    set: { on in
                        if on { if hasPIN { Parental.enabled = true; enabled = true } else { sheet = .setup } }
                        else { sheet = .verifyThenDisable }
                    }))
                    .tint(parentalAccent)
            }
            if enabled {
                Section(header: Text("Restrictions")) {
                    Picker("Maximum Rating", selection: $maxRating) {
                        ForEach(Parental.ratings, id: \.self) { Text($0).tag($0) }
                    }
                    .onChange(of: maxRating) { Parental.maxRating = $0 }
                    Toggle("Block Unrated Titles", isOn: $strict)
                        .onChange(of: strict) { Parental.strict = $0 }
                    Toggle("Hide Adult Genres", isOn: $hideAdult)
                        .onChange(of: hideAdult) { Parental.hideAdult = $0 }
                    Toggle("Require PIN for Settings", isOn: $requireSettings)
                        .onChange(of: requireSettings) { Parental.requirePINForSettings = $0 }
                }
                .tint(parentalAccent)
            }
            if hasPIN {
                Section(header: Text("PIN")) {
                    Button("Change PIN") { sheet = .verifyThenChange }.foregroundColor(parentalAccent)
                    Button("Remove PIN", role: .destructive) { sheet = .verifyThenRemove }
                }
            }
        }
        .navigationTitle("Parental Controls")
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(item: $sheet) { s in sheetView(s) }
    }

    @ViewBuilder private func sheetView(_ s: Sheet) -> some View {
        switch s {
        case .setup:
            PINSetupView { ok in
                sheet = nil
                hasPIN = Parental.hasPIN
                if ok { Parental.enabled = true }
                enabled = Parental.enabled
            }
        case .verifyThenDisable:
            PINPad(title: "Enter PIN") { pin in
                guard Parental.verify(pin: pin) else { return false }
                Parental.enabled = false; enabled = false; sheet = nil
                return true
            }
        case .verifyThenChange:
            PINPad(title: "Enter Current PIN") { pin in
                guard Parental.verify(pin: pin) else { return false }
                sheet = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { sheet = .setup }
                return true
            }
        case .verifyThenRemove:
            PINPad(title: "Enter PIN") { pin in
                guard Parental.verify(pin: pin) else { return false }
                Parental.removePIN()
                hasPIN = false; enabled = false; sheet = nil
                return true
            }
        }
    }
}

// MARK: - Gate

struct ParentalGate<Content: View>: View {
    let certification: String?
    let genres: [String]
    let content: Content
    @State private var unlocked = false
    @State private var asking = false

    init(certification: String?, genres: [String], @ViewBuilder content: () -> Content) {
        self.certification = certification
        self.genres = genres
        self.content = content()
    }

    private var locked: Bool { !unlocked && !Parental.allows(certification: certification, genres: genres) }

    var body: some View {
        ZStack {
            content
                .blur(radius: locked ? 24 : 0)
                .allowsHitTesting(!locked)
            if locked {
                Button { asking = true } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "lock.fill").font(.title)
                        Text("Restricted").font(.subheadline.weight(.semibold))
                        Text("Tap to enter PIN").font(.caption).foregroundColor(.white.opacity(0.6))
                    }
                    .foregroundColor(.white)
                    .padding(20)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.7)))
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $asking) {
            PINPad(title: "Enter PIN") { pin in
                guard Parental.verify(pin: pin) else { return false }
                unlocked = true; asking = false
                return true
            }
        }
    }
}
