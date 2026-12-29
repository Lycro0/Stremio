import Foundation

extension Title {
    /// Movie and series catalogs can legitimately reuse the same provider ID.
    var catalogIdentity: String { type + "|" + id }
}

enum Browse {
    /// Only show positions if the provider actually identifies an ordered chart.
    static func isChart(name: String, key: String) -> Bool {
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber }
        let tag = key.lowercased()
        return tag == "top10" || tag == "top-10" || words.contains("top10")
            || zip(words, words.dropFirst()).contains { $0 == "top" && $1 == "10" }
    }

    static func imdbID(_ query: String) -> String? {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = clean.components(separatedBy: "/")
        let candidate: String
        if parts.count >= 5, ["https:", "http:"].contains(parts[0]), parts[1].isEmpty,
           ["imdb.com", "www.imdb.com", "m.imdb.com"].contains(parts[2]), parts[3] == "title" {
            candidate = String(parts[4].prefix { $0 != "?" && $0 != "#" })
        } else { candidate = clean }
        guard (9...12).contains(candidate.count), EpisodeIdentityResolver.imdbParent(candidate) else { return nil }
        return candidate
    }

    /// Use exact episode numbers for large seasons, preserving the provider's
    /// order and opaque IDs. A title lookup is never needed for numeric input.
    static func episodes(in season: [Episode], matching input: String,
                         title: (Episode) -> String?) -> [Episode] {
        let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty { return season }
        if let n = Int(term) { return season.filter { $0.number == n } }
        return season.filter { title($0)?.localizedStandardContains(term) == true }
    }

    /// Stream results into their reserved slots without starting every provider
    /// at once. Cancellation stops both new requests and stale UI publications.
    @MainActor static func load<Item, Result>(
        _ inputs: [Item], limit: Int = 6,
        fetch: @escaping (Item) async -> Result,
        receive: (Item, Result) -> Void
    ) async {
        await withTaskGroup(of: (Int, Result).self) { group in
            var next = 0
            while next < inputs.count || !group.isEmpty {
                guard !Task.isCancelled else { group.cancelAll(); return }
                if next < inputs.count {
                    let index = next
                    group.addTask { (index, await fetch(inputs[index])) }
                    next += 1
                    if next < min(inputs.count, max(1, limit)) { continue }
                }
                guard let (index, result) = await group.next(), !Task.isCancelled else { return }
                receive(inputs[index], result)
            }
        }
    }
}
