import Foundation

/// Вариант разделителя, который выбирают в окне импорта.
protocol SeparatorChoice: Identifiable, Equatable {
    var title: String { get }
}

/// Разбор вставленного текста в карточки, как «Импорт» в Quizlet.
/// Чистая логика без интерфейса: строка `# Тема` начинает новую тему (новый набор).
enum CardImportParser {
    enum TermSeparator: String, CaseIterable, SeparatorChoice, Sendable {
        case tab, dash, colon, equals, comma, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .tab: "Табуляция"
            case .dash: "Тире  –"
            case .colon: "Двоеточие  :"
            case .equals: "Равно  ="
            case .comma: "Запятая  ,"
            case .custom: "Свой"
            }
        }
    }

    enum CardSeparator: String, CaseIterable, SeparatorChoice, Sendable {
        case newline, semicolon, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .newline: "Новая строка"
            case .semicolon: "Точка с запятой  ;"
            case .custom: "Свой"
            }
        }
    }

    struct Options: Equatable, Sendable {
        var term: TermSeparator = .tab
        var card: CardSeparator = .newline
        var customTerm: String = ""
        var customCard: String = ""
        var swap: Bool = false
        /// Три столбца: термин, транскрипция (пиньинь), определение.
        var transcription: Bool = false
    }

    struct Card: Identifiable, Equatable, Sendable {
        let id = UUID()
        var term: String
        var definition: String
        var transcription: String = ""
        var topic: String?
        var isValid: Bool { !term.isEmpty && !definition.isEmpty }
    }

    // MARK: Разбор

    static func parse(_ text: String, _ options: Options) -> [Card] {
        var cards: [Card] = []
        var topic: String?
        for chunk in split(text, options) {
            let line = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                let name = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { topic = name }
                continue
            }
            var (term, definition) = splitPair(line, options)
            var transcription = ""
            if options.transcription {
                let (second, rest) = splitPair(definition, options)
                if !rest.isEmpty { transcription = second; definition = rest }
            }
            if options.swap { swap(&term, &definition) }
            cards.append(Card(term: term, definition: definition, transcription: transcription, topic: topic))
        }
        return cards
    }

    private static func split(_ text: String, _ options: Options) -> [String] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        switch options.card {
        case .newline:
            return normalized.components(separatedBy: "\n")
        case .semicolon:
            return normalized.components(separatedBy: ";").flatMap { chunk -> [String] in
                // Заголовки тем остаются на отдельной строке и при разделителе «;».
                chunk.components(separatedBy: "\n")
            }
        case .custom:
            let sep = unescape(options.customCard)
            return sep.isEmpty ? normalized.components(separatedBy: "\n") : normalized.components(separatedBy: sep)
        }
    }

    /// Делит строку по первому вхождению разделителя.
    static func splitPair(_ line: String, _ options: Options) -> (String, String) {
        let range: Range<String.Index>?
        switch options.term {
        case .tab: range = line.range(of: "\t")
        case .dash: range = firstDash(in: line)
        case .colon: range = line.range(of: ":")
        case .equals: range = line.range(of: "=")
        case .comma: range = line.range(of: ",")
        case .custom:
            let sep = unescape(options.customTerm)
            range = sep.isEmpty ? nil : line.range(of: sep)
        }
        guard let range else { return (clean(line), "") }
        return (clean(String(line[..<range.lowerBound])), clean(String(line[range.upperBound...])))
    }

    /// Тире с пробелами вокруг (` - `, ` – `, ` — `), иначе первое длинное тире.
    /// Дефис внутри слова (well-known) не считается разделителем.
    private static func firstDash(in line: String) -> Range<String.Index>? {
        let spaced = [" - ", " – ", " — ", "\t-\t"].compactMap { line.range(of: $0) }
        if let first = spaced.min(by: { $0.lowerBound < $1.lowerBound }) { return first }
        return [line.range(of: "—"), line.range(of: "–")].compactMap { $0 }.min { $0.lowerBound < $1.lowerBound }
    }

    private static func clean(_ s: String) -> String {
        var value = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // Нумерация в начале строки: «1. word», «2) word».
        let digits = value.prefix { $0.isASCII && $0.isNumber }
        let rest = value.dropFirst(digits.count)
        if (1...4).contains(digits.count), rest.first == "." || rest.first == ")", rest.dropFirst().first?.isWhitespace == true {
            value = rest.dropFirst().trimmingCharacters(in: .whitespaces)
        }
        return value
    }

    private static func unescape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\t", with: "\t").replacingOccurrences(of: "\\n", with: "\n")
    }

    // MARK: Автоопределение

    /// Подбирает разделители, при которых распознаётся больше всего пар.
    static func detect(_ text: String) -> Options {
        var best = Options()
        var bestScore = -1.0
        let cardSeparators: [CardSeparator] = text.contains("\n") || !text.contains(";") ? [.newline, .semicolon] : [.semicolon, .newline]
        for card in cardSeparators {
            for term in TermSeparator.allCases where term != .custom {
                let options = Options(term: term, card: card)
                let cards = parse(text, options)
                guard !cards.isEmpty else { continue }
                let valid = cards.filter(\.isValid).count
                // Лёгкий приоритет «надёжным» разделителям при равенстве.
                let bonus: Double = switch term {
                case .tab: 0.3
                case .dash: 0.2
                case .colon, .equals: 0.1
                default: 0
                }
                // При «;» внутри определений строки не должны дробиться без нужды.
                let penalty = card == .semicolon && text.contains("\n") ? 0.25 : 0
                let score = Double(valid) / Double(cards.count) * 10 + bonus - penalty + Double(valid) * 0.001
                if score > bestScore {
                    bestScore = score
                    best = options
                }
            }
        }
        // Если в большинстве строк разделитель встречается дважды — это «термин, транскрипция, перевод».
        let cards = parse(text, best).filter(\.isValid)
        if cards.count > 0, best.term != .comma {
            let triple = cards.filter { !splitPair($0.definition, best).1.isEmpty }.count
            if Double(triple) / Double(cards.count) >= 0.6 { best.transcription = true }
        }
        return best
    }

    /// Ключ для поиска дубликатов: без регистра, лишних пробелов и различия ё/е.
    static func normalized(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Обратная операция: набор в текст для копирования.
    static func export(_ pairs: [(String, String)], separator: String = "\t") -> String {
        pairs.map { "\($0.0)\(separator)\($0.1)" }.joined(separator: "\n")
    }
}
