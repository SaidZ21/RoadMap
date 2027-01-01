/// Русские числительные: 1 слово, 2 слова, 5 слов, 11 слов, 21 слово.
enum Plural {
    static func ru(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let tens = count % 100, units = count % 10
        if tens / 10 != 1, units == 1 { return "\(count) \(one)" }
        if tens / 10 != 1, (2...4).contains(units) { return "\(count) \(few)" }
        return "\(count) \(many)"
    }
}
