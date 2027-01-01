import Foundation

/// Изучаемый язык. Определяет озвучку, подпись поля транскрипции и то, какой словарь открывать.
enum StudyLanguage: String, Codable, CaseIterable, Identifiable, Sendable {
    case chinese = "zh", english = "en", german = "de", french = "fr", spanish = "es"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .chinese: "Китайский"
        case .english: "Английский"
        case .german: "Немецкий"
        case .french: "Французский"
        case .spanish: "Испанский"
        }
    }

    /// Код голоса для озвучки.
    var voice: String {
        switch self {
        case .chinese: "zh-CN"
        case .english: "en-US"
        case .german: "de-DE"
        case .french: "fr-FR"
        case .spanish: "es-ES"
        }
    }

    var wordPlaceholder: String { self == .chinese ? "汉字" : "Слово" }
    var transcriptionTitle: String { self == .chinese ? "Пиньинь" : "Транскрипция (необязательно)" }

    /// Язык, который видно по самому слову. Немецкий, французский и испанский от английского так не отличить.
    var isDetectable: Bool { self == .chinese || self == .english }

    /// Язык по письменности: иероглифы — китайский, остальное — английский, самый частый случай.
    /// Точный язык задаёт папка, в которой лежит набор.
    static func detect(_ text: String) -> StudyLanguage { Chinese.containsHanzi(text) ? .chinese : .english }
}
