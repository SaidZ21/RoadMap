---
paths:
  - "LifeOS/Features/Words/**"
  - "LifeOS/Core/Services/{BKRSService,BKRSPage,HTMLDocument,EnglishDictionary,StudyLanguage,AnnotatedText,WordFolders,CardImportParser,Chinese}.swift"
---

# Слова

- У bkrs.info нет API: `BKRSPage` разбирает HTML-страницу через `HTMLDocument` и сломается при смене вёрстки.
  Образцы в `BKRSPageTests` написаны вручную по разметке; живой сайт видно на снимках CI `03i`–`03l`.
- Вместо статьи сайт может прислать проверку браузера. Её проходит `BKRSBrowser` (невидимый WKWebView); подделка cookie
  через URLSession перестала работать, не возвращай её.
- Язык карточки — язык её папки, иначе по письменности (`WordCard.language`). Латиница без папки считается английской.
- Пиньинь в текстах ставит система и ошибается в многозначных иероглифах; пиньинь из своей карточки важнее.
- Список для тренировки фиксируй в `@State` при старте. Если передавать заново перемешанный массив,
  среди вариантов пропадает верный ответ — такая ошибка уже была.
- Любой ответ идёт через `WordCard.answer` и `ReviewLog.add()`, затем сохраняется контекст слов.
- `CardImportParser` собирается без UIKit, тесты — `tools/ParserTests`.
