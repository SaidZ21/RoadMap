import Foundation
import SwiftData

/// Стартовая библиотека: книги в общественном достоянии (русская Викитека), встроенные в приложение.
/// При первом запуске они один раз добавляются на полку; удалённые книги повторно не появляются.
@MainActor
enum StarterBooks {
    private static let flag = "starterBooksInstalled.v1"

    /// Имя файла в ресурсах → название и автор для полки.
    static let catalog: [(file: String, title: String, author: String)] = [
        ("01-gosudar", "Государь", "Никколо Макиавелли"),
        ("02-apologia", "Апология Сократа", "Платон"),
        ("03-pir", "Пир", "Платон"),
        ("04-zaratustra", "Так говорил Заратустра", "Фридрих Ницше"),
        ("05-ispoved", "Исповедь", "Лев Толстой"),
        ("06-odisseya", "Одиссея", "Гомер"),
        ("07-iliada", "Илиада", "Гомер"),
        ("08-faust", "Фауст", "Иоганн Вольфганг Гёте"),
        ("09-prestuplenie", "Преступление и наказание", "Фёдор Достоевский"),
        ("10-karamazovy", "Братья Карамазовы", "Фёдор Достоевский"),
        ("11-idiot", "Идиот", "Фёдор Достоевский"),
        ("12-zapiski-iz-podpolya", "Записки из подполья", "Фёдор Достоевский"),
        ("13-voina-i-mir", "Война и мир", "Лев Толстой"),
        ("14-anna-karenina", "Анна Каренина", "Лев Толстой"),
        ("15-smert-ivana-ilicha", "Смерть Ивана Ильича", "Лев Толстой"),
        ("16-mertvye-dushi", "Мёртвые души", "Николай Гоголь"),
        ("17-shinel", "Шинель", "Николай Гоголь"),
        ("18-onegin", "Евгений Онегин", "Александр Пушкин"),
        ("19-kapitanskaya-dochka", "Капитанская дочка", "Александр Пушкин"),
        ("20-geroi-nashego-vremeni", "Герой нашего времени", "Михаил Лермонтов"),
        ("21-otcy-i-deti", "Отцы и дети", "Иван Тургенев"),
        ("22-palata-6", "Палата № 6", "Антон Чехов"),
        ("23-oblomov", "Обломов", "Иван Гончаров"),
        ("24-gore-ot-uma", "Горе от ума", "Александр Грибоедов"),
        ("25-mandragora", "Мандрагора", "Никколо Макиавелли"),
        ("26-medeya", "Медея", "Сенека")
    ]

    static func installIfNeeded(_ context: ModelContext) async {
        guard !UserDefaults.standard.bool(forKey: flag) else { return }
        // Флаг ставится сразу: если установку прервать, книги не задвоятся при следующем запуске.
        UserDefaults.standard.set(true, forKey: flag)
        let existing = Set(DataService.all(Book.self, context).map(\.title))
        // Книги добавляются с конца списка, чтобы первая оказалась самой новой на полке.
        for item in catalog.reversed() where !existing.contains(item.title) {
            guard let url = Bundle.main.url(forResource: item.file, withExtension: "epub"),
                  let imported = try? await BookImporter.importBook(from: url) else { continue }
            let book = Book(uid: imported.uid, title: item.title, author: item.author, format: imported.format)
            book.fileName = imported.fileName
            book.coverName = imported.coverName
            book.pageCount = imported.pageCount
            context.insert(book)
            try? context.save()
        }
    }
}
