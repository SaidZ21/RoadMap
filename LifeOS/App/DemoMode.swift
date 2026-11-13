import Foundation
import SwiftData

/// Демо-режим для снимков экрана в CI: `-demo <экран>` запускает приложение с временной базой
/// и примерными данными. В Release-сборке аргумент игнорируется.
enum DemoMode {
    static let screen: String? = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let i = args.firstIndex(of: "-demo"), i + 1 < args.count { return args[i + 1] }
        #endif
        return nil
    }()

    static var isActive: Bool { screen != nil }
    static let mainSetTitle = "Приветствия и знакомство"

    @MainActor
    static func seed(_ context: ModelContext) {
        let chinese = StudyFolder(name: "Китайский HSK 1", order: 0)
        chinese.colorKey = "red"
        chinese.symbol = "character.book.closed"
        let english = StudyFolder(name: "English B2", order: 1)
        english.colorKey = "blue"
        english.symbol = "globe"
        let travel = StudyFolder(name: "Путешествия", order: 2)
        travel.colorKey = "teal"
        travel.symbol = "airplane"
        [chinese, english, travel].forEach { context.insert($0) }

        func add(_ title: String, _ folder: StudyFolder, _ color: String, _ language: String,
                 _ rows: [(String, String, String, Int)], daysAgo: Double) {
            let set = StudySet(title: title)
            set.colorKey = color
            set.termLanguage = language
            set.folders = [folder]
            set.updatedAt = Date().addingTimeInterval(-daysAgo * 86_400)
            context.insert(set)
            for (i, row) in rows.enumerated() {
                let card = Flashcard(term: row.0, definition: row.2, order: i, studySet: set)
                card.transcription = row.1
                card.level = row.3
                card.isStarred = i == 2
                context.insert(card)
            }
        }

        add(mainSetTitle, chinese, "red", "zh-CN", [
            ("你好", "nǐ hǎo", "здравствуй", 3), ("谢谢", "xièxie", "спасибо", 3), ("再见", "zàijiàn", "до свидания", 3),
            ("对不起", "duìbuqǐ", "извините", 1), ("没关系", "méi guānxi", "ничего страшного", 1),
            ("我叫…", "wǒ jiào…", "меня зовут…", 0), ("认识你很高兴", "rènshi nǐ hěn gāoxìng", "рад знакомству", 0),
            ("你是哪国人？", "nǐ shì nǎ guó rén?", "из какой ты страны?", 0),
        ], daysAgo: 0)
        add("Еда и напитки", chinese, "orange", "zh-CN", [
            ("米饭", "mǐfàn", "варёный рис", 3), ("面条", "miàntiáo", "лапша", 1), ("茶", "chá", "чай", 3),
            ("水", "shuǐ", "вода", 3), ("苹果", "píngguǒ", "яблоко", 0), ("菜", "cài", "блюдо; овощи", 0),
        ], daysAgo: 1)
        add("Числа и время", chinese, "purple", "zh-CN", [
            ("一", "yī", "один", 3), ("二", "èr", "два", 3), ("三", "sān", "три", 3), ("今天", "jīntiān", "сегодня", 1),
            ("明天", "míngtiān", "завтра", 0),
        ], daysAgo: 2)
        add("Phrasal verbs", english, "blue", "en-US", [
            ("give up", "", "сдаваться", 3), ("look forward to", "", "с нетерпением ждать", 1),
            ("put off", "", "откладывать", 0), ("figure out", "", "разобраться", 1),
        ], daysAgo: 3)
        add("В аэропорту", travel, "teal", "en-US", [
            ("boarding pass", "", "посадочный талон", 1), ("gate", "", "выход на посадку", 3), ("delay", "", "задержка", 0),
        ], daysAgo: 4)

        context.insert(VocabularyWord(headword: "学习", pinyin: "xuéxí", meaningText: "учиться, изучать"))
        context.insert(VocabularyWord(headword: "朋友", pinyin: "péngyou", meaningText: "друг"))
        try? context.save()
    }
}
