struct TrackKey: Equatable {
    let name: String
    let language: String
    func match(in choices: [Self]) -> Int? {
        let exact = choices.indices.filter { choices[$0] == self }
        if exact.count == 1 { return exact.first }
        guard !language.isEmpty else { return nil }
        let sameLanguage = choices.indices.filter { choices[$0].language == language }
        return sameLanguage.count == 1 ? sameLanguage.first : nil
    }
}
