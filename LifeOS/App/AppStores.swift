import Foundation
import SwiftData

/// Доступ к хранилищу слов из мест, где основное окружение — база книг (например, из читалки).
@MainActor
enum AppStores {
    static var words: ModelContainer?

    /// Игра удалена из приложения: её база на уже установленных копиях больше никем не читается.
    static func removeGameStore() {
        for name in ["Evolution.store", "Evolution.store-wal", "Evolution.store-shm"] {
            FileStore.remove(FileStore.root.appendingPathComponent(name))
        }
    }
}
