# RoadMap

Personal Life OS — личное iOS-приложение: цели и этапы (Roadmap), единый календарь, привычки, библиотека EPUB/PDF
с выделениями, заметки, избранное и аналитика. Всё хранится локально, без аккаунтов и серверов.

- Состояние работы: [PROJECT_CONTEXT.md](PROJECT_CONTEXT.md)
- План и архитектура: [docs/PLAN.md](docs/PLAN.md)
- **Как посмотреть и установить без Mac: [docs/INSTALL.md](docs/INSTALL.md)**
- Скриншоты экранов: архив `screenshots` в последнем запуске GitHub Actions → iOS build

## Запуск

Нужен Mac с Xcode 16 или новее и iPhone на iOS 18+.

1. Открыть `LifeOS.xcodeproj`.
2. В настройках target LifeOS выбрать свою команду (Signing & Capabilities) и задать уникальный Bundle ID.
3. Выбрать iPhone или симулятор и нажать Run.

Без Mac проект собирается в GitHub Actions (вкладка Actions → iOS build) — см. «Состояние проверки» в `PROJECT_CONTEXT.md`.

## Evolution: Wild World

Игра внутри приложения — доисторический survival roguelite на SpriteKit. Экспедиции открываются чтением:
дочитанная глава даёт один билет, один билет — один забег. Вход: «Ещё → Evolution».
Звуки игры пересоздаются командой `python3 tools/make_sounds.py` (нужен `numpy`).
