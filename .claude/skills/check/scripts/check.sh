#!/usr/bin/env bash
# Быстрая проверка без Mac: синтаксис Swift, скрипт читалки (JS), список настроек в копии, каталог книг.
# Это не сборка: типы и API проверяет только Xcode в GitHub Actions.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"

venv="${TMPDIR:-/tmp}/lifeos-check-venv"
if ! "$venv/bin/python" -c "import tree_sitter, tree_sitter_swift" 2>/dev/null; then
  python3 -m venv "$venv"
  "$venv/bin/pip" install -q tree_sitter tree_sitter_swift
fi
status=0

echo "== Swift: синтаксис"
"$venv/bin/python" tools/check.py LifeOS || status=1
"$venv/bin/python" tools/check.py LifeOSTests || status=1
"$venv/bin/python" tools/check.py LifeOSUITests || status=1

echo "== Читалка: reader.js"
node --check LifeOS/Resources/reader.js && echo "ok" || status=1

echo "== Настройки: все @AppStorage есть в резервной копии"
python3 - <<'PY' || status=1
import pathlib, re, sys
code = "\n".join(p.read_text(encoding="utf-8") for p in pathlib.Path("LifeOS").rglob("*.swift"))
backup = pathlib.Path("LifeOS/Core/Services/BackupService.swift").read_text(encoding="utf-8")
missing = sorted(k for k in set(re.findall(r'@AppStorage\("([^"]+)"\)', code)) if f'"{k}"' not in backup)
if missing:
    sys.exit(f"нет в BackupSettings.keys: {missing}")
print("ok")
PY

echo "== TopBooks.json"
python3 - <<'PY' || status=1
import json, sys
books = json.load(open("LifeOS/Resources/TopBooks.json", encoding="utf-8"))
keys = [(b["t"], b["a"]) for b in books]
bad = [b.get("t") for b in books if not all(b.get(k) for k in ("c", "t", "a", "d")) or "y" not in b]
if bad or len(keys) != len(set(keys)):
    sys.exit(f"ошибки каталога: пустые поля {bad}, повторов {len(keys) - len(set(keys))}")
print("ok,", len(books), "книг")
PY
exit $status
