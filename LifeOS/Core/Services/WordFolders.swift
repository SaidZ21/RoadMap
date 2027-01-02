import Foundation
import Observation

/// Папка по теме или курсу. В ней лежат модули — наборы слов (`WordCard.deck`) — и тексты.
/// База слов о папках не знает: они хранятся отдельным файлом `WordFolders.json` рядом с `Words.store`.
struct WordFolder: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var colorKey: String = "red"
    var symbol: String = "folder"
    var decks: [String] = []
    /// Появились позже: в файлах прежних версий этих полей нет, поэтому они необязательные.
    var language: StudyLanguage?
    var texts: [UUID]?

    var textIDs: [UUID] { texts ?? [] }
}

@MainActor
@Observable
final class WordFolderStore {
    static let shared = WordFolderStore(url: FileStore.root.appendingPathComponent("WordFolders.json"))

    private(set) var folders: [WordFolder] = []
    private let url: URL
    /// Файл есть, но не прочитался и не отложен в сторону: перезаписывать его нельзя, иначе папки пропадут окончательно.
    private var isUnreadable = false

    init(url: URL) {
        self.url = url
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let data = try Data(contentsOf: url)
            do {
                folders = try JSONDecoder().decode([WordFolder].self, from: data)
            } catch {
                // Испорченный файл остаётся на телефоне под другим именем, а папки можно создать заново
                // или вернуть из резервной копии.
                try FileManager.default.moveItem(at: url, to: Self.brokenCopy(of: url))
                SaveReporter.shared.report(error, "Файл папок слов испорчен и отложен, слова на месте")
            }
        } catch {
            isUnreadable = true
            SaveReporter.shared.report(error, "Не удалось прочитать папки слов")
        }
    }

    static func brokenCopy(of url: URL) -> URL {
        let stamp = Int(Date().timeIntervalSince1970)
        return url.deletingPathExtension().appendingPathExtension("broken-\(stamp).json")
    }

    func folder(id: UUID) -> WordFolder? { folders.first { $0.id == id } }
    func folder(of deck: String) -> WordFolder? { folders.first { $0.decks.contains(deck) } }
    func folder(ofText id: UUID) -> WordFolder? { folders.first { $0.textIDs.contains(id) } }

    func upsert(_ folder: WordFolder) {
        if let index = folders.firstIndex(where: { $0.id == folder.id }) {
            folders[index] = folder
        } else {
            folders.append(folder)
        }
        save()
    }

    func delete(_ id: UUID) {
        folders.removeAll { $0.id == id }
        save()
    }

    func deleteAll() {
        folders = []
        save()
    }

    /// Кладёт набор в папку (или убирает из всех, если `folderID == nil`). Набор живёт только в одной папке.
    func move(deck: String, to folderID: UUID?) {
        for index in folders.indices { folders[index].decks.removeAll { $0 == deck } }
        if let folderID, let index = folders.firstIndex(where: { $0.id == folderID }) {
            folders[index].decks.append(deck)
        }
        save()
    }

    func move(text: UUID, to folderID: UUID?) {
        for index in folders.indices { folders[index].texts?.removeAll { $0 == text } }
        if let folderID, let index = folders.firstIndex(where: { $0.id == folderID }) {
            folders[index].texts = folders[index].textIDs + [text]
        }
        save()
    }

    /// Переименовывает набор. Если набор `new` уже есть в папке, он там и остаётся, а старое имя исчезает.
    func rename(deck old: String, to new: String) {
        let target = folder(of: new)?.id ?? folder(of: old)?.id
        for index in folders.indices { folders[index].decks.removeAll { $0 == old } }
        move(deck: new, to: target)
    }

    /// Папки из резервной копии: недостающие добавляются, в существующие дописываются недостающие наборы и тексты.
    func merge(_ other: [WordFolder]) {
        for folder in other {
            let freeDecks = folder.decks.filter { self.folder(of: $0) == nil }
            let freeTexts = folder.textIDs.filter { self.folder(ofText: $0) == nil }
            if let index = folders.firstIndex(where: { $0.id == folder.id }) {
                folders[index].decks += freeDecks
                folders[index].texts = folders[index].textIDs + freeTexts
            } else {
                var copy = folder
                copy.decks = freeDecks
                copy.texts = freeTexts
                folders.append(copy)
            }
        }
        save()
    }

    /// Язык набора: заданный папкой, иначе — по письменности слова.
    func language(deck: String, sample: String) -> StudyLanguage {
        folder(of: deck)?.language ?? StudyLanguage.detect(sample)
    }

    /// Язык папки; если он не задан — язык её слов, а у пустой папки — китайский, как было до появления других языков.
    func language(of folder: WordFolder, cards: [WordCard]) -> StudyLanguage {
        folder.language ?? cards.first { folder.decks.contains($0.deck) }.map { StudyLanguage.detect($0.hanzi) } ?? .chinese
    }

    func folders(_ language: StudyLanguage, cards: [WordCard]) -> [WordFolder] {
        folders.filter { self.language(of: $0, cards: cards) == language }
    }

    /// Папка, без которой новое слово или текст попали бы в чужой раздел: немецкое слово вне папки считалось бы английским.
    /// Для китайского и английского не нужна. nil — ещё и когда папок языка пока нет.
    func sectionFolder(_ language: StudyLanguage, cards: [WordCard]) -> UUID? {
        language.isDetectable ? nil : folders(language, cards: cards).first?.id
    }

    /// То же, но недостающую папку создаёт. Вызывать только при сохранении: отменённое добавление не должно оставлять пустых папок.
    func requiredFolder(_ language: StudyLanguage, cards: [WordCard]) -> UUID? {
        guard !language.isDetectable else { return nil }
        if let folder = sectionFolder(language, cards: cards) { return folder }
        let folder = WordFolder(name: language.title, symbol: "globe", language: language)
        upsert(folder)
        return folder.id
    }

    private func save() {
        guard !isUnreadable else { return }
        do {
            try JSONEncoder().encode(folders).write(to: url, options: .atomic)
        } catch {
            SaveReporter.shared.report(error, "Папки не сохранились")
        }
    }
}

@MainActor
extension WordCard {
    var language: StudyLanguage { WordFolderStore.shared.language(deck: deck, sample: hanzi) }
}

@MainActor
extension StudyText {
    var language: StudyLanguage { WordFolderStore.shared.folder(ofText: uid)?.language ?? .detect(body) }
}
