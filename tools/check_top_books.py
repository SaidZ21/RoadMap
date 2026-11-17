#!/usr/bin/env python3
"""Проверка бесплатных книг подборки «Топ книг мира» (LifeOS/Resources/TopBooks.json).

Для каждой книги с полем `ws` скачивает EPUB так же, как приложение (сервис ws-export русской Викитеки),
и проверяет, что пришёл настоящий EPUB с полным текстом, а не страница ошибки или одно оглавление.

    python3 tools/check_top_books.py            # все бесплатные книги
    python3 tools/check_top_books.py Гамлет     # только книги, в названии которых есть строка
"""
import io
import json
import re
import sys
import time
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path

UA = "LifeOS/1.0 (https://github.com/SaidZ21/RoadMap; catalog check)"
CATALOG = Path(__file__).resolve().parent.parent / "LifeOS/Resources/TopBooks.json"
MIN_WORDS = 1000  # меньше — скорее оглавление или список редакций, а не книга (поэма «Двенадцать» — около 1,3 тыс.)


def export(page: str) -> bytes:
    url = "https://ws-export.wmcloud.org/?" + urllib.parse.urlencode({"lang": "ru", "format": "epub", "page": page})
    for attempt in range(4):
        try:
            request = urllib.request.Request(url, headers={"User-Agent": UA})
            return urllib.request.urlopen(request, timeout=300).read()
        except urllib.error.HTTPError as error:
            if error.code == 429 and attempt < 3:
                time.sleep(int(error.headers.get("Retry-After") or 20))
                continue
            raise
    raise RuntimeError("429")


def words(epub: bytes) -> int:
    total = 0
    with zipfile.ZipFile(io.BytesIO(epub)) as archive:
        for name in archive.namelist():
            if name.endswith((".xhtml", ".html")):
                text = re.sub(r"<[^>]+>", " ", archive.read(name).decode("utf-8", "ignore"))
                total += len(text.split())
    return total


def main() -> int:
    only = sys.argv[1] if len(sys.argv) > 1 else ""
    books = [b for b in json.loads(CATALOG.read_text()) if b.get("ws") and only in b["t"]]
    failed = 0
    for book in books:
        try:
            data = export(book["ws"])
            if not data.startswith(b"PK"):
                raise RuntimeError("не EPUB")
            count = words(data)
            status = "OK " if count >= MIN_WORDS else "МАЛО"
            if count < MIN_WORDS:
                failed += 1
            print(f"{status} {count:>7} слов  {book['t']}  ←  {book['ws']}", flush=True)
        except Exception as error:  # noqa: BLE001 — отчёт по каждой книге
            failed += 1
            print(f"ОШИБКА {book['t']}  ←  {book['ws']}: {error}", flush=True)
    print(f"Проверено: {len(books)}, с проблемами: {failed}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
