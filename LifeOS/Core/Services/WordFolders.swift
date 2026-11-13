import Foundation
import Observation

/// Папка с наборами слов. Набор — это колода (`WordCard.deck`), поэтому база слов не меняется:
/// папки хранятся отдельным файлом `WordFolders.json` рядом с `Words.store`.
struct WordFolder: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var colorKey: String = "red"
    var symbol: String = "folder"
    var decks: [String] = []
}

@MainActor
@Observable
final class WordFolderStore {
    static let shared = WordFolderStore()

    private(set) var folders: [WordFolder] = []
    private let url = FileStore.root.appendingPathComponent("WordFolders.json")

    private init() {
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([WordFolder].self, from: data) {
            folders = decoded
        }
    }

    func folder(id: UUID) -> WordFolder? { folders.first { $0.id == id } }
    func folder(of deck: String) -> WordFolder? { folders.first { $0.decks.contains(deck) } }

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

    /// Кладёт набор в папку (или убирает из всех, если `folderID == nil`). Набор живёт только в одной папке.
    func move(deck: String, to folderID: UUID?) {
        for index in folders.indices { folders[index].decks.removeAll { $0 == deck } }
        if let folderID, let index = folders.firstIndex(where: { $0.id == folderID }) {
            folders[index].decks.append(deck)
        }
        save()
    }

    func rename(deck old: String, to new: String) {
        for index in folders.indices {
            folders[index].decks = folders[index].decks.map { $0 == old ? new : $0 }
        }
        save()
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(folders) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
