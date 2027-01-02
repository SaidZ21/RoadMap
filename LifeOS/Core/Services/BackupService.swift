import Foundation
import SwiftData

/// Настройки, счётчики и метки, которые лежат в UserDefaults, но для читателя — такие же данные, как книги и слова.
enum BackupSettings {
    private static let keys: Set<String> = [
        "appearance", "notificationsEnabled", "readingGoalMinutes", "epubFontScale", "epubTheme", "readerPaged", "readerHintSeen",
        "swipeAutoSpeak", "swipePinyinOnFront", "swipeShuffle", "swipeTranslationFirst",
        "paceSpeed", "paceColor", "paceBaseWPM", "paceRememberPlace", "dictionaryHistory", "quickWordDeck", "studyLanguage", "textPinyin",
        "textSize",
    ]
    private static let prefixes = ["gameReviews-", "matchBest.", "paceMark.", "pdfTextMode-"]

    static func isIncluded(_ key: String) -> Bool { keys.contains(key) || prefixes.contains { key.hasPrefix($0) } }

    static func export(_ defaults: UserDefaults = .standard) throws -> Data {
        let values = defaults.dictionaryRepresentation().filter { isIncluded($0.key) }
        return try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
    }

    /// Ставит только те значения, которых на этом устройстве ещё нет.
    static func restore(_ data: Data, _ defaults: UserDefaults = .standard) throws {
        guard !data.isEmpty,
              let values = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return }
        for (key, value) in values where isIncluded(key) && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where isIncluded(key) { defaults.removeObject(forKey: key) }
    }
}

enum BackupError: LocalizedError {
    case notBackup, newerVersion, oldVersion, zipFailed, noWords

    var errorDescription: String? {
        switch self {
        case .notBackup: "Это не резервная копия Life OS."
        case .newerVersion: "Копия сделана более новой версией приложения. Сначала обновите приложение."
        case .oldVersion: "Это копия старого формата: в ней нет слов и файлов книг, восстановить её нельзя."
        case .zipFailed: "Не удалось собрать файл копии. Проверьте свободное место на телефоне."
        case .noWords: "Хранилище слов не открылось, поэтому копия была бы без слов. Перезапустите приложение и повторите."
        }
    }
}

/// Резервная копия — один ZIP: `data.json` со всеми записями, папки `Books` и `Attachments` с файлами.
@MainActor
enum BackupService {
    nonisolated private static let dataName = "data.json"

    static func export(_ context: ModelContext) async throws -> URL {
        guard let words = AppStores.words?.mainContext else { throw BackupError.noWords }
        let contents = try BackupContents(context, words: words, folders: WordFolderStore.shared.folders, settings: BackupSettings.export())
        let stamp = Date().formatted(.iso8601.year().month().day())
        return try await Task.detached(priority: .userInitiated) {
            try pack(contents, name: "LifeOS-backup-\(stamp)", books: FileStore.books, attachments: FileStore.attachments)
        }.value
    }

    /// Возвращает число добавленных записей.
    static func restore(from url: URL, into context: ModelContext) async throws -> Int {
        guard let words = AppStores.words?.mainContext else { throw BackupError.noWords }
        let contents = try await Task.detached(priority: .userInitiated) {
            try unpack(url, books: FileStore.books, attachments: FileStore.attachments)
        }.value
        let added = try contents.insertMissing(into: context, words: words)
        WordFolderStore.shared.merge(contents.folders)
        try BackupSettings.restore(contents.settings)
        return added
    }

    // MARK: Файл копии

    nonisolated static func pack(_ contents: BackupContents, name: String, books: URL, attachments: URL) throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("backup-" + UUID().uuidString, isDirectory: true)
        let folder = work.appendingPathComponent(name, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        try JSONEncoder().encode(contents).write(to: folder.appendingPathComponent(dataName))
        // На APFS копия занимает место только при изменении, поэтому книги не удваиваются на диске.
        try fm.copyItem(at: books, to: folder.appendingPathComponent("Books"))
        try fm.copyItem(at: attachments, to: folder.appendingPathComponent("Attachments"))

        // Система сама собирает ZIP из папки, когда её читают «для отправки».
        let target = fm.temporaryDirectory.appendingPathComponent(name + ".zip")
        try? fm.removeItem(at: target)
        var coordinationError: NSError?
        var copyError: Error?
        NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &coordinationError) { zip in
            do { try fm.copyItem(at: zip, to: target) } catch { copyError = error }
        }
        if let error = coordinationError ?? copyError { throw error }

        // Копия, которую нельзя прочитать обратно, хуже её отсутствия.
        guard try read(ZipArchive(url: target)).contents == contents else { throw BackupError.zipFailed }
        return target
    }

    nonisolated private static func read(_ archive: ZipArchive) throws -> (contents: BackupContents, prefix: String) {
        guard let entry = archive.entries.first(where: { $0.path == dataName || $0.path.split(separator: "/").dropFirst().joined(separator: "/") == dataName }) else {
            throw BackupError.notBackup
        }
        let data = try archive.extract(entry)
        struct Header: Decodable { let version: Int }
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else { throw BackupError.notBackup }
        if header.version > BackupContents.currentVersion { throw BackupError.newerVersion }
        if header.version < BackupContents.currentVersion { throw BackupError.oldVersion }
        return (try JSONDecoder().decode(BackupContents.self, from: data), String(entry.path.dropLast(dataName.count)))
    }

    /// Читает копию и возвращает на место файлы книг и вложений, которых нет на устройстве.
    nonisolated static func unpack(_ url: URL, books: URL, attachments: URL) throws -> BackupContents {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // Раньше копией был один JSON без файлов.
        if url.pathExtension.lowercased() == "json" { throw BackupError.oldVersion }
        let archive = try ZipArchive(url: url)
        let (contents, prefix) = try read(archive)

        let fm = FileManager.default
        for (name, directory) in [("Books/", books), ("Attachments/", attachments)] {
            // Проверяется верхний уровень: папка книги целиком или файл вложения целиком.
            let present = Set((try? fm.contentsOfDirectory(atPath: directory.path)) ?? [])
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            // Сначала всё распаковывается рядом, потом переносится целыми книгами: прерванное восстановление
            // не должно оставить половину книги, которую следующая попытка сочтёт готовой.
            let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: directory, create: true)
            defer { try? fm.removeItem(at: staging) }
            for entry in archive.entries where !entry.isDirectory && entry.path.hasPrefix(prefix + name) {
                guard let path = ZipArchive.safePath(String(entry.path.dropFirst((prefix + name).count))),
                      let top = path.split(separator: "/").first, !present.contains(String(top)) else { continue }
                let target = staging.appendingPathComponent(path)
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try archive.extract(entry).write(to: target, options: .atomic)
            }
            for item in try fm.contentsOfDirectory(at: staging, includingPropertiesForKeys: nil) {
                try fm.moveItem(at: item, to: directory.appendingPathComponent(item.lastPathComponent))
            }
        }
        return contents
    }
}
