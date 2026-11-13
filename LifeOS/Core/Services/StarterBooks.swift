import Foundation
import SwiftData

/// Раньше в приложение была встроена стартовая библиотека (26 книг Викитеки), которая при первом запуске
/// добавлялась на полку. По решению пользователя она убрана. На устройствах, где её уже установили,
/// один раз удаляются только нетронутые книги из неё: без прогресса, учтённого времени чтения,
/// сдвига позиции, закладок и выделений.
/// Начатые книги остаются — их можно удалить вручную.
@MainActor
enum StarterBooks {
    private static let installedFlag = "starterBooksInstalled.v1"
    private static let removedFlag = "starterBooksRemoved.v1"

    /// Название и автор, под которыми книги стартовой библиотеки добавлялись на полку.
    private static let catalog: Set<String> = [
        "Государь|Никколо Макиавелли", "Апология Сократа|Платон", "Пир|Платон",
        "Так говорил Заратустра|Фридрих Ницше", "Исповедь|Лев Толстой", "Одиссея|Гомер", "Илиада|Гомер",
        "Фауст|Иоганн Вольфганг Гёте", "Преступление и наказание|Фёдор Достоевский",
        "Братья Карамазовы|Фёдор Достоевский", "Идиот|Фёдор Достоевский", "Записки из подполья|Фёдор Достоевский",
        "Война и мир|Лев Толстой", "Анна Каренина|Лев Толстой", "Смерть Ивана Ильича|Лев Толстой",
        "Мёртвые души|Николай Гоголь", "Шинель|Николай Гоголь", "Евгений Онегин|Александр Пушкин",
        "Капитанская дочка|Александр Пушкин", "Герой нашего времени|Михаил Лермонтов",
        "Отцы и дети|Иван Тургенев", "Палата № 6|Антон Чехов", "Обломов|Иван Гончаров",
        "Горе от ума|Александр Грибоедов", "Мандрагора|Никколо Макиавелли", "Медея|Сенека"
    ]

    static func removeUntouchedIfNeeded(_ context: ModelContext) {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: installedFlag), !defaults.bool(forKey: removedFlag) else { return }
        defaults.set(true, forKey: removedFlag)
        for book in DataService.all(Book.self, context) where isUntouchedStarter(book) {
            DataService.delete(book, context)
        }
        try? context.save()
    }

    private static func isUntouchedStarter(_ book: Book) -> Bool {
        catalog.contains("\(book.title)|\(book.author)")
            && book.format == .epub
            && book.lastOpenedAt == nil
            && book.progress == 0
            && book.spineIndex == 0 && book.spineScroll == 0
            && (book.sessions ?? []).isEmpty
            && book.highlightList.isEmpty
            && book.bookmarkList.isEmpty
    }
}
