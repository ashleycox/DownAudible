"""Filter, sort and format catalogue rows without a running window."""
from datetime import date, datetime, time, timezone
import re
import unicodedata

from .localization import tr
from .library_catalog import access_label, progress_label


def cell_value(book, field, status_for):
    if field == "releaseYear":
        match = re.match(r"^([0-9]{4})(?:-|$)", book.get("releaseDate") or "")
        if match and int(match[1]) > 0:
            return str(int(match[1]))
        return ""
    if field == "status":
        return status_for(book)
    if field == "access":
        return access_label(book)
    if field == "listeningProgress":
        return progress_label(book)
    return book.get(field)


def label(value):
    if value is None:
        return ""
    if isinstance(value, list):
        return ", ".join(map(str, value))
    if isinstance(value, bool):
        return str(value).lower()
    return str(value)


def display_time(seconds):
    if seconds is None:
        return ""
    hours, minutes = divmod(int(seconds) // 60, 60)
    return tr("{0} hr {1} min", hours, minutes) if hours else tr("{0} min", minutes)


def display_cell(book, field, status_for):
    value = cell_value(book, field, status_for)
    return display_time(value) if field == "durationSeconds" else label(value)


def normalized(text):
    return "".join(character for character in unicodedata.normalize("NFKD", text.casefold())
                   if not unicodedata.combining(character))


def natural_key(text):
    return tuple(int(part) if index % 2 else part
                 for index, part in enumerate(re.split(r"([0-9]+)", normalized(text))))


def book_fields(book, field, status_for):
    value = cell_value(book, field, status_for)
    values = value if isinstance(value, list) else [label(value)]
    if field == "title" and book.get("subtitle"):
        return [*values, book["subtitle"]]
    return values


def filter_value(field, text):
    value = text.strip()
    if field == "releaseYear" and value:
        if not re.fullmatch(r"\+?[0-9]+", value):
            raise ValueError(tr("Enter a release year from 1 through 9999."))
        year = value.lstrip("+").lstrip("0")
        if not 1 <= len(year) <= 4:
            raise ValueError(tr("Enter a release year from 1 through 9999."))
        return year
    return value


def filter_candidates(values):
    candidates = {}
    for value in values:
        trimmed = value.strip()
        key = normalized(trimmed)
        if key:
            first, count = candidates.get(key, (trimmed, 0))
            candidates[key] = (first, count + 1)
    return candidates


def matching_suggestions(candidates, text):
    text = text.strip()
    query = normalized(text)
    if not query:
        return []
    words = query.split()
    matches = []
    for key, (value, count) in candidates.items():
        if value == text:
            continue
        index = key.find(query)
        if key == query:
            rank = 0
        elif index == 0:
            rank = 1
        elif index > 0:
            rank = 3 if key[index - 1].isalnum() else 2
        elif len(words) > 1 and all(word in key for word in words):
            rank = 4
        else:
            continue
        matches.append((rank, -count, natural_key(value), value))
    return [value for _, _, _, value in sorted(matches)[:6]]


def purchase_date(value):
    if not value:
        return None
    try:
        if len(value) == 10:
            return datetime.combine(date.fromisoformat(value), time(), timezone.utc)
        timestamp = datetime.fromisoformat(value)
        return timestamp if timestamp.tzinfo is not None else None
    except ValueError:
        return None


def browse_books(books, query, filters, sort_field, reverse, status_for):
    query = normalized(query.strip())
    try:
        active_filters = [(key, normalized(filter_value(key, value))) for key, value in filters.items() if value.strip()]
    except ValueError:
        return []
    searchable_fields = ("title", "subtitle", "authors", "narrators", "series", "asin", "tags")
    with_value, without_value = [], []
    for book in books:
        if query and not any(query in normalized(label(book.get(key))) for key in searchable_fields):
            continue
        for field, needle in active_filters:
            values = book_fields(book, field, status_for)
            if not any(needle == normalized(item) if field in {"status", "releaseYear", "access", "listeningProgress", "tags"}
                       else needle in normalized(item) for item in values):
                break
        else:
            value = cell_value(book, sort_field, status_for)
            if sort_field == "purchaseDate":
                value = purchase_date(value)
            if value is None or value == "" or value == []:
                without_value.append(book)
                continue
            if sort_field not in {"durationSeconds", "purchaseDate"}:
                value = natural_key(value[0] if isinstance(value, list) else label(value))
            with_value.append((value, book))
    def title_key(book):
        return (natural_key(label(book.get("title"))), label(book.get("asin")))
    with_value.sort(key=lambda item: title_key(item[1]))
    with_value.sort(key=lambda item: item[0], reverse=reverse)
    return [book for _, book in with_value] + sorted(without_value, key=title_key)
