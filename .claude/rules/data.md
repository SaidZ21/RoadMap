---
paths:
  - "LifeOS/Core/Models/**"
  - "LifeOS/Core/Services/{DataService,BackupService,FileStore,WordFolders,ReadingLog,BackupContents,BackupContents+Store}.swift"
  - "LifeOS/App/**"
  - "LifeOS/Features/Library/ReaderShared.swift"
  - "LifeOS/Features/Words/WordDestination.swift"
---

# Данные

| Что | Где |
|---|---|
| Книги, цитаты, закладки, заметки, цели, сессии чтения | основная база, `SchemaV1` |
| Слова и тексты | `Words.store`, `WordsSchemaV1` |
| Папки: наборы, тексты, язык | `WordFolders.json` |
| Файлы книг, обложки, `reading.json` | `Books/<id>` |
| Вложения | `Attachments` |
| Настройки, метки подсветки, счётчик карточек, рекорды | UserDefaults (`BackupSettings`) |
| Открытые статьи БКРС | `Caches/BKRS` — в копию не входят |

Всё, кроме кэша, входит в резервную копию (ZIP, версия 3). Восстановление добавляет недостающее и не трогает
то, что уже есть. Тест `testEveryStoredFieldIsInBackup` падает, если поле модели забыли в копии.

- Появилось новое хранилище или поле — в том же PR обнови копию (`BackupContents`, `BackupSettings`), «Удалить все данные»
  (`DataService.deleteEverything`), удаление связанной книги и эту таблицу.
- Новое поле модели: новая версия схемы, `MigrationStage` и тест, который открывает базу прежней версии.
- Набор слов — это строка `WordCard.deck`, а не объект. Переименование затрагивает карточки, `WordFolders.json`
  и рекорды `matchBest.<набор>`; имя может уже существовать.
- Минуты чтения и серия дней считаются по `ReadingSession`, а сессии удаляются вместе с книгой.
- `RootView` сохраняет каждые 3 секунды только основную базу. В `Words.store`
  сохраняй явно после изменения, через `saveOrReport()`.
- Удаляй через `DataService.delete`: он убирает связи, вложения и файлы.
