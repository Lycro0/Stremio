import Foundation

/// The download URL is constructed locally. Only stable releases with a
/// published digest and the exact platform filename are accepted.
struct ReleaseAsset: Identifiable {
    let id: String
    let url: URL
    let bytes: Int
    let sha256: String

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
            let size: Int
            let digest: String?
        }
        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    static func version(_ raw: String) -> [Int]? {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { Int($0) }
        guard numbers.count == 3, numbers.allSatisfy({ $0 >= 0 }),
              numbers.map(String.init).joined(separator: ".") == raw else { return nil }
        return numbers
    }

    static func newer(_ data: Data, installed: String) throws -> Self? {
        let release = try JSONDecoder().decode(Release.self, from: data)
        let tag = release.tag_name
        let name = String(tag.dropFirst())
        guard tag.hasPrefix("v"), let current = version(installed), let latest = version(name),
              !release.draft, !release.prerelease else { throw URLError(.badServerResponse) }
        guard current.lexicographicallyPrecedes(latest) else { return nil }
        let filename = "Stremio-\(name).ipa"
        guard let file = release.assets.first(where: { $0.name == filename && $0.state == "uploaded" }),
              (1...268435456).contains(file.size),
              let digest = file.digest, digest.hasPrefix("sha256:"), digest.count == 71,
              digest.dropFirst(7).allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let url = URL(string: "https://github.com/Lycro0/Stremio/releases/download/\(tag)/\(filename)")
        else { throw URLError(.badServerResponse) }
        return Self(id: name, url: url, bytes: file.size, sha256: String(digest.dropFirst(7)).lowercased())
    }
}
