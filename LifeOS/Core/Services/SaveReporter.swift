import Foundation
import Observation
import OSLog
import SwiftData

/// Неудачные записи данных. Корневой экран показывает сообщение: человек должен узнать, что изменение не сохранилось.
@MainActor
@Observable
final class SaveReporter {
    static let shared = SaveReporter()
    private static let log = Logger(subsystem: "app.lifeos.personal", category: "storage")

    var message: String?

    func report(_ error: Error, _ what: String) {
        Self.log.error("\(what, privacy: .public): \(error.localizedDescription, privacy: .public)")
        message = "\(what): \(error.localizedDescription). Проверьте, есть ли на телефоне свободное место."
    }
}

@MainActor
extension ModelContext {
    /// Сохраняет изменения; неудача попадает в журнал и на экран.
    @discardableResult
    func saveOrReport() -> Bool {
        do {
            try save()
            return true
        } catch {
            SaveReporter.shared.report(error, "Изменения не сохранились")
            return false
        }
    }
}
