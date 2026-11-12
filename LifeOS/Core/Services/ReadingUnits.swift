import Foundation

enum ReadingUnitSource: String, Codable, Sendable {
    case epubTOC, epubSpine, pdfOutline, pdfCustom

    /// Главой называется только то, что названо главой в самой книге.
    var isChapter: Bool { self == .epubTOC || self == .pdfOutline }
    var completeTitle: String { isChapter ? "Завершить главу" : "Завершить раздел" }
    var isPDF: Bool { self == .pdfOutline || self == .pdfCustom }
}

/// Единица чтения: глава или раздел, за завершение которого выдаётся один билет.
struct ReadingUnit: Hashable, Identifiable, Sendable {
    var key: String
    var title: String
    var source: ReadingUnitSource
    /// EPUB: индексы spine; PDF: индексы страниц. Обе границы включительно.
    var start: Int
    var end: Int
    /// EPUB: размер в байтах; PDF: число страниц.
    var weight: Int
    var id: String { key }

    func contains(_ index: Int) -> Bool { index >= start && index <= end }
}

enum ReadingUnitState: Equatable, Sendable {
    case reading(progress: Double)
    case needTime(secondsLeft: Int)
    case ready
    case completed
}

/// Чистая логика единиц чтения: построение из структуры книги, прогресс и условия завершения.
/// Не зависит от SwiftData и интерфейса.
enum ReadingUnits {
    /// Доля единицы, после которой её можно завершить.
    static let completionThreshold = 0.9
    /// Разделы EPUB меньше этого размера (обложка, титул, посвящение) билет не дают.
    static let minEPUBBytes = 3000
    /// Разделы оглавления PDF короче этого числа страниц билет не дают.
    static let minOutlinePages = 3
    /// Минимальная длина пользовательского раздела PDF.
    static let minCustomPages = 5
    /// На сколько страниц вперёд можно перейти, не прерывая последовательное чтение PDF.
    static let pdfSkipTolerance = 2

    // MARK: EPUB

    /// Главы по оглавлению; если оглавление не задаёт границы — нейтральные «разделы» по spine.
    static func epub(_ manifest: EPUBManifest) -> [ReadingUnit] {
        let spine = manifest.spine
        guard !spine.isEmpty, manifest.sizes.count == spine.count else { return [] }

        var starts: [(index: Int, title: String)] = []
        var seen = Set<Int>()
        for entry in manifest.toc {
            guard let index = spine.firstIndex(of: entry.path), !seen.contains(index) else { continue }
            seen.insert(index)
            starts.append((index, entry.title.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        starts.sort { $0.index < $1.index }

        var units: [ReadingUnit] = []
        if starts.count >= 2 {
            for (number, start) in starts.enumerated() {
                let end = number + 1 < starts.count ? starts[number + 1].index - 1 : spine.count - 1
                let weight = manifest.sizes[start.index...end].reduce(0, +)
                units.append(ReadingUnit(key: "toc:" + spine[start.index],
                                         title: start.title.isEmpty ? "Раздел \(number + 1)" : start.title,
                                         source: .epubTOC, start: start.index, end: end, weight: weight))
            }
        } else {
            for (index, path) in spine.enumerated() {
                units.append(ReadingUnit(key: "spine:" + path, title: "Раздел \(index + 1)",
                                         source: .epubSpine, start: index, end: index, weight: manifest.sizes[index]))
            }
        }
        return units.filter { $0.weight >= minEPUBBytes }
    }

    /// Прогресс внутри единицы EPUB по текущей позиции; nil — позиция вне единицы.
    static func epubProgress(_ unit: ReadingUnit, sizes: [Int], spineIndex: Int, fraction: Double) -> Double? {
        guard unit.contains(spineIndex), sizes.indices.contains(unit.start), sizes.indices.contains(unit.end) else { return nil }
        let total = sizes[unit.start...unit.end].reduce(0, +)
        guard total > 0 else { return nil }
        let before = sizes[unit.start..<spineIndex].reduce(0, +)
        return (Double(before) + Double(sizes[spineIndex]) * min(max(fraction, 0), 1)) / Double(total)
    }

    // MARK: PDF

    /// Главы по оглавлению PDF. Берётся самый верхний уровень оглавления, на котором набирается
    /// хотя бы три пункта, чтобы не дробить книгу на подпункты.
    static func pdfOutline(_ entries: [(title: String, level: Int, page: Int)], pageCount: Int) -> [ReadingUnit] {
        let valid = entries.filter { $0.page >= 0 && $0.page < pageCount }
        guard pageCount > 0, !valid.isEmpty else { return [] }
        let maxLevel = valid.map(\.level).max() ?? 0
        var chosen = maxLevel
        for level in 0...maxLevel where Set(valid.filter { $0.level <= level }.map(\.page)).count >= 3 {
            chosen = level
            break
        }
        var starts: [(page: Int, title: String)] = []
        var seen = Set<Int>()
        for entry in valid where entry.level <= chosen && !seen.contains(entry.page) {
            seen.insert(entry.page)
            starts.append((entry.page, entry.title.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        starts.sort { $0.page < $1.page }
        guard starts.count >= 2 else { return [] }

        var units: [ReadingUnit] = []
        for (number, start) in starts.enumerated() {
            let end = number + 1 < starts.count ? starts[number + 1].page - 1 : pageCount - 1
            guard end - start.page + 1 >= minOutlinePages else { continue }
            units.append(ReadingUnit(key: "outline:\(start.page):\(start.title)",
                                     title: start.title.isEmpty ? "Раздел \(number + 1)" : start.title,
                                     source: .pdfOutline, start: start.page, end: end, weight: end - start.page + 1))
        }
        return units
    }

    /// Число последовательно прочитанных страниц единицы после перехода на страницу `page`.
    /// Прыжок далеко вперёд (ползунком или по оглавлению) прочитанное не увеличивает.
    static func pdfAdvance(readPages: Int, unit: ReadingUnit, page: Int) -> Int {
        guard unit.contains(page) else { return readPages }
        let offset = page - unit.start
        guard offset <= readPages + pdfSkipTolerance else { return readPages }
        return min(max(readPages, offset + 1), unit.weight)
    }

    /// Проверка диапазона пользовательского раздела PDF. Возвращает текст ошибки или nil.
    static func customRangeError(start: Int, end: Int, pageCount: Int, existing: [ReadingUnit]) -> String? {
        guard start >= 0, end < pageCount, start <= end else { return "Диапазон выходит за пределы книги." }
        let minimum = min(minCustomPages, pageCount)
        if end - start + 1 < minimum { return "Раздел должен быть не короче \(minimum) стр." }
        if existing.contains(where: { $0.start <= end && start <= $0.end }) {
            return "Диапазон пересекается с уже созданным разделом."
        }
        return nil
    }

    // MARK: Условия завершения

    /// Минимальное время в единице. Это не проверка внимательности, а защита от выдачи билета за пролистывание.
    static func requiredSeconds(_ unit: ReadingUnit) -> Int {
        let estimate = unit.source.isPDF ? unit.weight * 8 : unit.weight / 400
        return min(max(estimate, 20), 180)
    }

    static func state(progress: Double, seconds: Int, required: Int, completed: Bool) -> ReadingUnitState {
        if completed { return .completed }
        if progress < completionThreshold { return .reading(progress: progress) }
        if seconds < required { return .needTime(secondsLeft: required - seconds) }
        return .ready
    }
}
