import Foundation
import NaturalLanguage

/// Текст, разложенный для чтения по словам: абзацы, в них слова с чтением над каждым иероглифом.
struct AnnotatedText: Equatable, Sendable {
    /// Иероглиф (или слово целиком, если чтение не делится по слогам) и чтение над ним.
    struct Unit: Equatable, Sendable {
        let text: String
        let reading: String
    }

    struct Word: Equatable, Sendable, Identifiable {
        let id: Int
        let text: String
        let units: [Unit]
        /// Знаки препинания после слова: остаются на одной строке с ним.
        var trailing = ""
        let isWord: Bool
    }

    struct Paragraph: Equatable, Sendable, Identifiable {
        let id: Int
        let words: [Word]
    }

    let paragraphs: [Paragraph]

    /// `readings` — пиньинь из своих карточек: он точнее автоматического, который ошибается в многозначных иероглифах.
    init(_ text: String, language: StudyLanguage, readings: [String: String] = [:]) {
        var nextID = 0
        paragraphs = text.split(whereSeparator: \.isNewline).enumerated().compactMap { index, line in
            let line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { return nil }
            var words: [Word] = []
            for (piece, isWord) in Self.pieces(line, language) {
                if !isWord, !words.isEmpty {
                    words[words.count - 1].trailing += piece
                } else {
                    let units = isWord && language == .chinese ? Self.units(piece, reading: readings[piece]) : [Unit(text: piece, reading: "")]
                    words.append(Word(id: nextID, text: piece, units: units, isWord: isWord))
                    nextID += 1
                }
            }
            return Paragraph(id: index, words: words)
        }
    }

    private static func pieces(_ line: String, _ language: StudyLanguage) -> [(text: String, isWord: Bool)] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = line
        tokenizer.setLanguage(language == .chinese ? .simplifiedChinese : NLLanguage(rawValue: language.rawValue))
        var result: [(String, Bool)] = []
        var cursor = line.startIndex
        tokenizer.enumerateTokens(in: line.startIndex..<line.endIndex) { range, _ in
            if cursor < range.lowerBound { result.append((String(line[cursor..<range.lowerBound]), false)) }
            let word = String(line[range])
            result.append((word, language == .chinese ? Chinese.containsHanzi(word) : word.contains(where: \.isLetter)))
            cursor = range.upperBound
            return true
        }
        if cursor < line.endIndex { result.append((String(line[cursor...]), false)) }
        return result
    }

    /// Пиньинь по слогам над иероглифами: «学习» → 学 xué, 习 xí.
    static func units(_ word: String, reading: String?) -> [Unit] {
        let automatic = Chinese.pinyin(for: word)
        let own = reading.flatMap { $0.isEmpty ? nil : $0 }
        for candidate in [own, automatic].compactMap({ $0 }) {
            let syllables = candidate.split(separator: " ")
            if syllables.count == word.count {
                // Свой пиньинь без пробелов («xuéxí») на слоги не делится: годится автоматический, если звучит так же.
                if let own, candidate == automatic, own.filter({ $0.isLetter }) != automatic.filter({ $0.isLetter }) { break }
                return zip(word, syllables).map { Unit(text: String($0), reading: String($1)) }
            }
        }
        return [Unit(text: word, reading: own ?? automatic)]
    }
}
