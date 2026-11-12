import Foundation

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

    func save(_ directory: URL) {
        try? JSONEncoder().encode(self).write(to: Self.url(directory), options: .atomic)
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

/// Активное время чтения текущего открытия книги (секунды, когда текст был на экране и пользователь не бездействовал).
@MainActor
enum ReadingTracker {
    static var activeSeconds = 0
    static var isTracking = false

    static func reset() {
        activeSeconds = 0
        isTracking = false
    }
}
