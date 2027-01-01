---
paths:
  - "LifeOS/Features/Words/**"
  - "LifeOS/Core/Services/{BKRSService,CardImportParser,Chinese}.swift"
---

# Слова

- У bkrs.info нет API: `BKRSService` разбирает HTML регулярными выражениями и сломается при смене вёрстки.
  Меняешь разбор — сначала сохрани настоящую страницу как образец и напиши на неё тест.
- Список для тренировки фиксируй в `@State` при старте. Если передавать заново перемешанный массив,
  среди вариантов пропадает верный ответ — такая ошибка уже была.
- Любой ответ идёт через `WordCard.answer` и `Game.addReview()`, затем сохраняется контекст слов.
- `CardImportParser` собирается без UIKit, тесты — `tools/ParserTests`.
