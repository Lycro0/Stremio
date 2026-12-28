enum SearchPresentation: Equatable {
    case recent, searching, unavailable, empty, results

    static func resolve(input: String, submitted: String, resultsFor: String,
                        hasRows: Bool, loading: Bool, hasTitles: Bool, failed: Bool) -> Self {
        guard !input.isEmpty else { return .recent }
        guard input == submitted, submitted == resultsFor, hasRows else { return .searching }
        if loading || hasTitles { return .results }
        return failed ? .unavailable : .empty
    }
}
