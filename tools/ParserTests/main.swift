// Проверка CardImportParser без Xcode-проекта:
// swiftc LifeOS/Core/Services/CardImportParser.swift tools/ParserTests/main.swift -o parser-tests && ./parser-tests
import Foundation

var failures = 0
func expect(_ condition: Bool, _ message: String, line: Int = #line) {
    if !condition { failures += 1; print("FAIL line \(line): \(message)") }
}
typealias P = CardImportParser

// Табуляция (экспорт Quizlet / Excel)
do {
    let text = "apple\tяблоко\nbook\tкнига\n\ncat\tкошка"
    let o = P.detect(text)
    expect(o.term == .tab && o.card == .newline, "tab detect: \(o)")
    let cards = P.parse(text, o)
    expect(cards.count == 3 && cards.allSatisfy(\.isValid), "tab parse \(cards)")
    expect(cards[1].term == "book" && cards[1].definition == "книга", "tab values")
}
// Тире: дефис внутри слова не делит
do {
    let text = "well-known - известный\nmother-in-law — свекровь\nrun – бежать"
    let o = P.detect(text)
    expect(o.term == .dash, "dash detect \(o)")
    let cards = P.parse(text, o)
    expect(cards.map(\.term) == ["well-known", "mother-in-law", "run"], "dash terms \(cards.map(\.term))")
    expect(cards.map(\.definition) == ["известный", "свекровь", "бежать"], "dash defs")
}
// Три столбца с пиньинем и темы
do {
    let text = "# Приветствия\n你好 - nǐ hǎo - здравствуй\n谢谢 - xièxie - спасибо\n# Еда\n1. 米饭 - mǐfàn - рис"
    let o = P.detect(text)
    expect(o.term == .dash && o.transcription, "triple detect \(o)")
    let cards = P.parse(text, o)
    expect(cards.count == 3, "triple count \(cards.count)")
    expect(cards[0].transcription == "nǐ hǎo" && cards[0].definition == "здравствуй", "triple values \(cards[0])")
    expect(cards[0].topic == "Приветствия" && cards[2].topic == "Еда", "topics")
    expect(cards[2].term == "米饭", "numbering stripped: \(cards[2].term)")
}
// Точка с запятой в одну строку
do {
    let text = "dog: собака; cat: кошка; bird: птица"
    let o = P.detect(text)
    expect(o.card == .semicolon && o.term == .colon, "semicolon detect \(o)")
    expect(P.parse(text, o).count == 3, "semicolon count")
}
// Ошибочная строка и обмен местами
do {
    var o = P.Options(term: .dash, card: .newline)
    let cards = P.parse("hello - привет\nбез разделителя", o)
    expect(cards.count == 2 && cards[0].isValid && !cards[1].isValid, "invalid line")
    o.swap = true
    expect(P.parse("hello - привет", o)[0].term == "привет", "swap")
}
// Свой разделитель
do {
    let o = P.Options(term: .custom, card: .custom, customTerm: "|", customCard: "##")
    let cards = P.parse("a|1##b|2", o)
    expect(cards.count == 2 && cards[1].definition == "2", "custom")
}
expect(P.normalized("  Ёлка   Зелёная ") == "елка зеленая", "normalized")

print(failures == 0 ? "All parser checks passed" : "\(failures) failures")
exit(failures == 0 ? 0 : 1)
