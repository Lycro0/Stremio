import Foundation

private actor RequestCounter {
    var active = 0
    var maximum = 0
    func simulate(_ index: Int) async -> ProviderOutcome {
        active += 1
        maximum = max(maximum, active)
        defer { active -= 1 }
        try? await Task.sleep(nanoseconds: 5_000_000)
        if index == 0 { return .timeout }
        return ProviderOutcome.decode(Data(#"{"streams":[{"url":"https://fixtures.invalid/v","name":"HD","title":"https://fixtures.invalid/v?token=hidden"}]}"#.utf8), status: 200, provider: "fixture")
    }
}

@main enum SourceTests {
    @MainActor static func main() async {
        func parse(_ json: String, status: Int = 200) -> ProviderOutcome {
            ProviderOutcome.decode(Data(json.utf8), status: status, provider: "fixture")
        }
        guard case .timeout = ProviderOutcome.failure(URLError(.timedOut)),
              case .httpError(503) = parse("", status: 503),
              case .rateLimited = parse("", status: 429),
              case .authenticationRequired = parse("", status: 403),
              case .cancelled = ProviderOutcome.failure(CancellationError()) else { fatalError("SRC-01") }
        print("SRC-01 PASS")
        guard case .empty = parse(#"{"streams":[]}"#) else { fatalError("SRC-02") }
        print("SRC-02 PASS")
        guard case .unsupported(1) = parse(#"{"streams":[{"infoHash":"abc"}]}"#) else { fatalError("SRC-03") }
        print("SRC-03 PASS")
        let counter = RequestCounter()
        var results: [Int:ProviderOutcome] = [:]
        await ProviderBatch.run(indices: Array(0..<18), fetch: { await counter.simulate($0) },
                                receive: { results[$0] = $1 })
        let maximum = await counter.maximum
        let retryIndices = results.filter { $0.value.retryable }.map(\.key)
        guard results.count == 18, maximum <= 6, retryIndices == [0],
              case .playable(let sources)? = results[1], sources.count == 1,
              !sources[0].name.contains("hidden") else { fatalError("SRC-04") }
        await ProviderBatch.run(indices: retryIndices, fetch: { _ in .empty },
                                receive: { results[$0] = $1 })
        guard case .playable(let kept)? = results[1], kept.first?.id == sources.first?.id else { fatalError("SRC-04 retry") }
        print("SRC-04 PASS")
        guard case .malformed = parse("bad"),
              case .malformed = parse("{}"),
              case .malformed = parse(#"{"streams":[{}]}"#) else { fatalError("SRC-05") }
        print("SRC-05 PASS")
        ranking()
    }

    private static func ranking() {
        func card(_ name: String) -> SourceCard {
            SourceCard(Source(name: name, url: URL(string: "https://fixtures.invalid/stream")!))
        }
        let small = card("Episode 720p WEB-DL 1 GB English")
        let uhd = card("Episode 2160p.HEVC.DV.KOR ATMOS 5.1 GB")
        let unknown = card("24K Uncached Multi")
        let cards = [unknown, uhd, small]
        precondition(unknown.resolution == nil && !unknown.traits.contains("Cached"))
        precondition(uhd.resolution == 2160 && uhd.traits.contains("Dolby Vision"))
        precondition(!uhd.traits.contains("5.1") && uhd.traits.contains("KO"))
        precondition(SourceCard.select(cards, order: .size, quality: .all).map(\.id) == [small.id, uhd.id, unknown.id])
        precondition(SourceCard.select(cards, order: .quality, quality: .all).first?.id == uhd.id)
        precondition(SourceCard.select(cards, order: .recommended, quality: .compact).map(\.id) == [small.id])
        precondition(SourceCard.select(cards, order: .recommended, quality: .hd).isEmpty)
        let korean = StreamRank.parse("1080p JPN KOR")
        let multi = StreamRank.parse("1080p MULTI DUAL AUDIO")
        precondition(StreamRank.score(korean, lang: "ko-KR") == StreamRank.score(multi, lang: "ko-KR") + 20)
        precondition(StreamRank.score(multi, lang: "eng") == StreamRank.score(multi, lang: ""))
        precondition(StreamRank.score(korean, lang: "jpn") == StreamRank.score(korean, lang: "ja"))
        print("SRC-06 PASS")
    }
}
