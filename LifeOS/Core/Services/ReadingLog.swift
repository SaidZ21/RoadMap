import Foundation
import SwiftData

/// Честный учёт чтения: какие абзацы каждой главы действительно пробыли на экране достаточно долго.
/// Хранится файлом рядом с книгой (reading.json), а не в базе.
struct ReadingLog: Codable {
    struct Chapter: Codable {
        var read: [Int] = []
        var readWords = 0
        var totalWords = 0
        var fraction: Double { totalWords > 0 ? min(Double(readWords) / Double(totalWords), 1) : 0 }
    }

    var chapters: [String: Chapter] = [:]

    static func url(_ directory: URL) -> URL { directory.appendingPathComponent("reading.json") }

    static func load(_ directory: URL) -> ReadingLog {
        guard let data = try? Data(contentsOf: url(directory)),
              let log = try? JSONDecoder().decode(ReadingLog.self, from: data) else { return ReadingLog() }
        return log
    }

    @MainActor
    func save(_ directory: URL) {
        do {
            try JSONEncoder().encode(self).write(to: Self.url(directory), options: .atomic)
        } catch {
            SaveReporter.shared.report(error, "Прочитанные страницы не записались")
        }
    }

    func chapter(_ index: Int) -> Chapter { chapters[String(index)] ?? Chapter() }

    /// Доля честно прочитанного по всей книге; главы взвешены по размеру.
    func progress(_ manifest: EPUBManifest) -> Double {
        let total = manifest.sizes.reduce(0, +)
        guard total > 0 else { return 0 }
        var read = 0.0
        for (index, size) in manifest.sizes.enumerated() { read += Double(size) * chapter(index).fraction }
        return read / Double(total)
    }
}

/// Активное время чтения открытой книги, ещё не записанное в базу: секунды, когда текст был на экране
/// и читатель не бездействовал. Секунды добавляет сам ридер.
@MainActor
enum ReadingTracker {
    private(set) static var pending = 0
    /// Всего активных секунд с открытия книги, включая уже записанные.
    private(set) static var total = 0

    static func start() {
        pending = 0
        total = 0
    }

    static func add(_ seconds: Int) {
        pending += seconds
        total += seconds
    }

    /// Короче — книгу просто открыли посмотреть.
    static let minimum = 20

    /// Записывает накопленное время в сессию чтения. Вызывается при закрытии книги и при уходе приложения в фон:
    /// выгруженное системой приложение о закрытии книги уже не узнает.
    static func flush(_ book: Book, _ context: ModelContext) {
        guard pending >= minimum else { return }
        context.insert(ReadingSession(day: Date().startOfDay, seconds: pending, book: book))
        pending = 0
    }
}
