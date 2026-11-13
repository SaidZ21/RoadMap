import Foundation
import SwiftData

extension SchemaV1 {
    /// Папка со словарными наборами. Один набор может лежать в нескольких папках.
    @Model final class StudyFolder {
        var uid: UUID = UUID()
        var name: String = ""
        var colorKey: String = "blue"
        var symbol: String = "folder"
        var order: Int = 0
        var createdAt: Date = Date()
        @Relationship(inverse: \StudySet.folders) var sets: [StudySet]? = []

        init(name: String, order: Int = 0) {
            self.name = name
            self.order = order
        }
    }

    /// Набор карточек на одну тему.
    @Model final class StudySet {
        var uid: UUID = UUID()
        var title: String = ""
        var detail: String = ""
        var colorKey: String = "indigo"
        /// Код языка для озвучки (BCP 47), например en-US.
        var termLanguage: String = "zh-CN"
        var definitionLanguage: String = "ru-RU"
        var createdAt: Date = Date()
        var updatedAt: Date = Date()
        var lastStudiedAt: Date?
        var folders: [StudyFolder]? = []
        @Relationship(deleteRule: .cascade, inverse: \Flashcard.studySet) var cards: [Flashcard]? = []

        init(title: String) {
            self.title = title
        }
    }

    /// Карточка «термин — определение» с полями интервального повторения.
    @Model final class Flashcard {
        var uid: UUID = UUID()
        var term: String = ""
        var definition: String = ""
        /// Пиньинь или транскрипция, показывается под термином.
        var transcription: String = ""
        var example: String = ""
        var isStarred: Bool = false
        var order: Int = 0
        var createdAt: Date = Date()
        /// 0 — новая, 1–2 — изучается, 3 и выше — выучена.
        var level: Int = 0
        var ease: Double = 2.5
        var intervalDays: Int = 0
        var dueAt: Date?
        var reviews: Int = 0
        var lapses: Int = 0
        var lastReviewedAt: Date?
        var studySet: StudySet?

        init(term: String, definition: String, order: Int = 0, studySet: StudySet? = nil) {
            self.term = term
            self.definition = definition
            self.order = order
            self.studySet = studySet
        }
    }

    /// Одно занятие: для аналитики и серии дней.
    @Model final class StudyLog {
        var uid: UUID = UUID()
        var day: Date = Date()
        var mode: String = "flashcards"
        var setID: UUID?
        var seen: Int = 0
        var correct: Int = 0
        var seconds: Int = 0

        init(mode: StudyMode, setID: UUID?, seen: Int, correct: Int, seconds: Int) {
            self.mode = mode.rawValue
            self.setID = setID
            self.seen = seen
            self.correct = correct
            self.seconds = seconds
        }
    }
}

typealias StudyFolder = SchemaV1.StudyFolder
typealias StudySet = SchemaV1.StudySet
typealias Flashcard = SchemaV1.Flashcard
typealias StudyLog = SchemaV1.StudyLog

enum StudyMode: String, Sendable {
    case flashcards, learn, write, test, match, review
}

enum CardMastery: CaseIterable, Sendable {
    case new, learning, known

    var title: String {
        switch self {
        case .new: "Новые"
        case .learning: "Учу"
        case .known: "Знаю"
        }
    }
    var colorKey: String {
        switch self {
        case .new: "gray"
        case .learning: "orange"
        case .known: "green"
        }
    }
}

extension Flashcard {
    var mastery: CardMastery {
        switch level {
        case ..<1: .new
        case 1...2: .learning
        default: .known
        }
    }

    /// Отметка из режима «Карточки»: свайп вправо — знаю, влево — ещё учу.
    func mark(known: Bool, at date: Date = Date()) {
        reviews += 1
        lastReviewedAt = date
        if known {
            level = max(level + 1, 3)
        } else {
            if level >= 3 { lapses += 1 }
            level = 1
        }
    }
}

extension StudySet {
    var cardList: [Flashcard] {
        (cards ?? []).filter { !$0.isDeleted }.sorted { ($0.order, $0.createdAt) < ($1.order, $1.createdAt) }
    }
    var folderList: [StudyFolder] { (folders ?? []).filter { !$0.isDeleted } }
    var displayTitle: String { title.isEmpty ? "Без названия" : title }

    func count(_ mastery: CardMastery) -> Int { cardList.filter { $0.mastery == mastery }.count }

    var knownShare: Double {
        let list = cardList
        return list.isEmpty ? 0 : Double(list.filter { $0.mastery == .known }.count) / Double(list.count)
    }

    var nextOrder: Int { (cardList.map(\.order).max() ?? -1) + 1 }

    func contains(term: String) -> Bool {
        let key = CardImportParser.normalized(term)
        return cardList.contains { CardImportParser.normalized($0.term) == key }
    }

    /// Добавляет карточки в конец набора.
    @discardableResult
    func append(_ parsed: [CardImportParser.Card], context: ModelContext) -> Int {
        var order = nextOrder
        for item in parsed {
            let card = Flashcard(term: item.term, definition: item.definition, order: order, studySet: self)
            card.transcription = item.transcription
            context.insert(card)
            order += 1
        }
        updatedAt = Date()
        return parsed.count
    }
}

extension StudyFolder {
    var setList: [StudySet] { (sets ?? []).filter { !$0.isDeleted }.sorted { $0.updatedAt > $1.updatedAt } }
    var displayName: String { name.isEmpty ? "Без названия" : name }
    var cardCount: Int { setList.reduce(0) { $0 + $1.cardList.count } }
}

/// Языки, для которых в iOS есть встроенные голоса.
enum StudyLanguage {
    static let all: [(code: String, title: String)] = [
        ("zh-CN", "Китайский"), ("en-US", "Английский (США)"), ("en-GB", "Английский (Великобритания)"), ("ru-RU", "Русский"),
        ("de-DE", "Немецкий"), ("fr-FR", "Французский"), ("es-ES", "Испанский"), ("it-IT", "Итальянский"),
        ("pt-BR", "Португальский"), ("tr-TR", "Турецкий"), ("ar-SA", "Арабский"), ("zh-TW", "Китайский (традиционный)"),
        ("ja-JP", "Японский"), ("ko-KR", "Корейский"), ("pl-PL", "Польский"), ("uk-UA", "Украинский"),
        ("nl-NL", "Нидерландский"), ("sv-SE", "Шведский"), ("he-IL", "Иврит"), ("hi-IN", "Хинди"),
    ]

    /// Язык терминов по алфавиту: иероглифы, кириллица, латиница.
    static func guess(_ terms: [String]) -> String {
        var han = 0, cyrillic = 0, latin = 0, kana = 0, hangul = 0
        for scalar in terms.prefix(50).joined().unicodeScalars {
            switch scalar.value {
            case 0x4E00...0x9FFF, 0x3400...0x4DBF: han += 1
            case 0x3040...0x30FF: kana += 1
            case 0xAC00...0xD7AF: hangul += 1
            case 0x0400...0x04FF: cyrillic += 1
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F: latin += 1
            default: break
            }
        }
        if kana > 0 { return "ja-JP" }
        if hangul > 0 { return "ko-KR" }
        let best = max(han, cyrillic, latin)
        if best == 0 || best == han { return "zh-CN" }
        return best == cyrillic ? "ru-RU" : "en-US"
    }

    static func title(_ code: String) -> String { all.first { $0.code == code }?.title ?? code }
    static func short(_ code: String) -> String { String(code.prefix(2)).uppercased() }
}
