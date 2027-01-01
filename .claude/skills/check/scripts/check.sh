#!/usr/bin/env bash
# Быстрая проверка без Mac: синтаксис Swift, скрипт читалки (JS), каталог книг.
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

echo "== Читалка: JavaScript внутри EPUBReader.swift"
js="$(mktemp -d)/reader.js"
python3 - "$js" <<'PY'
import pathlib, re, sys
src = pathlib.Path("LifeOS/Features/Library/EPUBReader.swift").read_text(encoding="utf-8")
m = re.search(r'let epubScript = #"""\n(.*?)\n"""#', src, re.S)
if not m:
    sys.exit("epubScript не найден: скрипт перенесли — обновите check.sh")
pathlib.Path(sys.argv[1]).write_text(m.group(1), encoding="utf-8")
PY
node --check "$js" && echo "ok" || status=1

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
