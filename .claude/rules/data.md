---
paths:
  - "LifeOS/Core/Models/**"
  - "LifeOS/Core/Services/{DataService,BackupService,FileStore,WordFolders,ReadingLog,StarterBooks}.swift"
  - "LifeOS/App/**"
  - "LifeOS/Features/Library/ReaderShared.swift"
  - "LifeOS/Features/Words/WordDestination.swift"
---

# Данные

| Что | Где | В резервной копии |
|---|---|---|
| Книги, цитаты, закладки, заметки, цели | основная база, `SchemaV1` | да, без файлов книг и места чтения |
| Слова и тексты | `Words.store` | **нет** |
| Папки слов | `WordFolders.json` | **нет** |
| Билеты, профиль и забеги Evolution | `Evolution.store` | да |
| Прочитанные абзацы | `reading.json` в папке книги | **нет** |
| Метки подсветки, счётчик карточек, настройки | UserDefaults | **нет** |

- Появилось новое хранилище или поле — в том же PR обнови экспорт (`BackupService`), «Удалить все данные»
  (`DataService.deleteEverything`), удаление связанной книги и эту таблицу.
- Новое поле модели: новая версия схемы, `MigrationStage` и тест, который открывает базу прежней версии.
- Набор слов — это строка `WordCard.deck`, а не объект. Переименование затрагивает карточки, `WordFolders.json`
  и рекорды `matchBest.<набор>`; имя может уже существовать.
- Очки «Маршрута» считаются по `ReadingSession`, а сессии удаляются вместе с книгой.
- `RootView` сохраняет каждые 3 секунды только основную базу. В `Words.store` и `Evolution.store`
  сохраняй явно после изменения.
- Удаляй через `DataService.delete`: он убирает связи, вложения и файлы.
