---
name: check
description: Проверить изменения Life OS перед коммитом или PR без Mac. Использовать после правок Swift, скрипта читалки или каталога книг.
---

1. Запусти `bash .claude/skills/check/scripts/check.sh`. Нужны python3, node и интернет для первой установки tree-sitter.
2. Правил `epubScript` — проверь поведение: вынь скрипт во временный файл, внедри его в тестовую главу и прогони
   в Chromium через Playwright именно изменённый сценарий (листание, выделение, подсветка, место чтения).
3. Правил модели или хранение — пройди `.claude/rules/data.md` по пунктам.
4. Правил экран — запусти его сценарий: `gh api -X POST repos/saidz21/roadmap/actions/workflows/build.yml/dispatches
   -f ref=<ветка> -f "inputs[ui]=ScenarioTests/testИмя"`. `LifeOSTests` в том же поле добавляет модульные тесты.
   Повторяй только упавшие: минуты macOS ограничены.
5. В отчёте раздели три списка: проверено здесь, проверит сборка, нужно попробовать на iPhone.
