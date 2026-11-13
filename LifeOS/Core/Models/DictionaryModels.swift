import Foundation
import SwiftData

extension SchemaV1 {
    /// Слово китайского языка, сохранённое из поиска по БКРС (bkrs.info) или добавленное вручную.
    @Model final class VocabularyWord {
        var uid: UUID = UUID()
        /// Заголовочное слово (иероглифы или русское слово при обратном поиске).
        var headword: String = ""
        var pinyin: String = ""
        /// Перевод как HTML-фрагмент со страницы словаря — сохраняет пометы, примеры и форматирование.
        var meaningHTML: String = ""
        /// Перевод обычным текстом — для списка, поиска и резервной копии.
        var meaningText: String = ""
        var comment: String = ""
        var isFavorite: Bool = false
        var sourceURL: String = ""
        var createdAt: Date = Date()

        init(headword: String, pinyin: String = "", meaningHTML: String = "", meaningText: String = "", sourceURL: String = "") {
            self.headword = headword
            self.pinyin = pinyin
            self.meaningHTML = meaningHTML
            self.meaningText = meaningText
            self.sourceURL = sourceURL
        }
    }
}

extension VocabularyWord {
    /// Первая строка перевода для компактных списков.
    var shortMeaning: String {
        meaningText.split(separator: "\n").first.map(String.init) ?? meaningText
    }

    var bkrsURL: URL? {
        if !sourceURL.isEmpty, let url = URL(string: sourceURL) { return url }
        return BKRSService.pageURL(for: headword)
    }
}
