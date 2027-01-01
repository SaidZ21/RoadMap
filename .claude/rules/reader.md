---
paths:
  - "LifeOS/Features/Library/**"
  - "LifeOS/Core/Services/{BookConverter,BookImporter,EPUBParser,PDFReflow,ZipArchive,FreeLibrary,Bookshelf}.swift"
---

# Читалка

- `EPUBReader.swift` — это скрипт на JavaScript (`epubScript`, больше тысячи строк внутри строки Swift), контроллер
  и экран. Компилятор Swift скрипт не видит: после правки запускай `check.sh`, затем проверяй поведение в Chromium.
- Chromium не WebKit. Жесты, выделение и перезапуск процесса страницы окончательно видны только на iPhone;
  говори пользователю, что именно попробовать на телефоне.
- Смещения выделений, меток и места чтения считаются по всем текстовым узлам главы. Не удаляй, не объединяй
  и не вставляй текст в документ: сохранённые цитаты съедут. Скрывай через класс `lifeos-hidden`.
- `PaceTiming.duration` в Swift и `paceDuration` в скрипте — одна формула в двух местах, меняй вместе.
- Тела экранов разбиты на `withChrome` / `withSheets` / `withLifecycle` намеренно: длинную цепочку
  модификаторов Xcode не успевает проверить.
- `BookConverter`, `EPUBParser` и `ZipArchive` должны собираться без UIKit: их тесты идут через `swiftc`.
- История решений: разделы «Страницы и новые форматы», «Ведущая подсветка», «Место остановки» в `PROJECT_CONTEXT.md`.
- Любой новый файл книги попадает в библиотеку только через `Bookshelf.add`.
- `BookBrowser` перехватывает загрузки с сайтов через необязательные методы делегатов WebKit. Ошибка в подписи
  не даёт ошибки сборки, метод просто не вызывается: тест `testWebKitSeesDelegateMethods` это ловит.
