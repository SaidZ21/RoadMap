import Foundation

/// Толковый английский словарь Free Dictionary API (dictionaryapi.dev): транскрипция, толкования и примеры.
/// Перевода на русский в нём нет, его даёт системный переводчик.
enum EnglishDictionary {
    struct Entry: Equatable, Sendable {
        struct Meaning: Equatable, Sendable, Identifiable {
            let partOfSpeech: String
            let definitions: [String]
            var id: String { partOfSpeech + (definitions.first ?? "") }
        }

        let word: String
        let phonetic: String
        let meanings: [Meaning]
        let examples: [String]

        /// Толкования одним текстом — для заметки на карточке.
        var summary: String {
            meanings.map { "\($0.partOfSpeech): " + $0.definitions.prefix(3).joined(separator: "; ") }.joined(separator: "\n")
        }
    }

    enum LookupError: LocalizedError {
        case notFound, server(Int)
        var errorDescription: String? {
            switch self {
            case .notFound: "Такого слова в словаре нет."
            case .server(let code): "Словарь временно не отвечает (код \(code))."
            }
        }
    }

    static func search(_ word: String) async throws -> Entry {
        let clean = word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty, let base = URL(string: "https://api.dictionaryapi.dev/api/v2/entries/en") else { throw LookupError.notFound }
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: base.appending(component: clean), timeoutInterval: 15))
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        if code == 404 { throw LookupError.notFound }
        guard code == 200 else { throw LookupError.server(code) }
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> Entry {
        struct Item: Decodable {
            struct Phonetic: Decodable { let text: String? }
            struct Definition: Decodable { let definition: String; let example: String? }
            struct Meaning: Decodable { let partOfSpeech: String?; let definitions: [Definition] }
            let word: String
            let phonetic: String?
            let phonetics: [Phonetic]?
            let meanings: [Meaning]
        }
        let items = try JSONDecoder().decode([Item].self, from: data)
        guard let first = items.first else { throw LookupError.notFound }
        let transcriptions = items.flatMap { [$0.phonetic] + ($0.phonetics ?? []).map(\.text) }.compactMap { $0 }
        let meanings = items.flatMap(\.meanings)
        return Entry(word: first.word, phonetic: transcriptions.first { !$0.isEmpty } ?? "",
                     meanings: meanings.map { .init(partOfSpeech: $0.partOfSpeech ?? "", definitions: $0.definitions.map(\.definition)) },
                     examples: meanings.flatMap(\.definitions).compactMap(\.example).filter { !$0.isEmpty })
    }
}
