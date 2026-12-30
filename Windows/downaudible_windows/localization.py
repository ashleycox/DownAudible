"""The shared UI catalogue. Choose a language once, before importing desktop views."""

import json
import os
import re
import sys
from pathlib import Path

LANGUAGES = {
    "en-US": "English (US)", "en-GB": "English (UK)", "fr": "Français",
    "es": "Español", "de": "Deutsch", "it": "Italiano",
    "pt-BR": "Português (Brasil)", "pt-PT": "Português (Portugal)",
    "ja": "日本語", "nl": "Nederlands", "pl": "Polski", "sv": "Svenska",
    "da": "Dansk", "nb": "Norsk bokmål",
}
LOCALES = Path(__file__).with_name("locales")
current = "en-US"
_messages = {}


def match(preferences):
    for preference in preferences:
        parts = preference.split(".")[0].split("@")[0].lower().replace("_", "-").split("-")
        if parts[0] == "en":
            return "en-GB" if "gb" in parts else "en-US"
        if parts[0] == "pt":
            return "pt-BR" if len(parts) == 1 or "br" in parts else "pt-PT"
        if parts[0] == "no":
            return "nb"
        if parts[0] in LANGUAGES:
            return parts[0]
    return "en-US"


def system_languages():
    if sys.platform == "win32":
        from ctypes import byref, c_ulong, create_unicode_buffer, windll

        count, size = c_ulong(), c_ulong()
        preferred = windll.kernel32.GetUserPreferredUILanguages
        # MUI_LANGUAGE_NAME returns an ordered, double-null-terminated list.
        if preferred(8, byref(count), None, byref(size)) and size.value:
            names = create_unicode_buffer(size.value)
            if preferred(8, byref(count), names, byref(size)):
                return names[:].rstrip("\0").split("\0")
    locale = next((os.environ[key] for key in ("LC_ALL", "LC_MESSAGES", "LANG") if os.environ.get(key)), "")
    return [*os.environ.get("LANGUAGE", "").split(":"), locale]


def preference(home):
    try:
        code = json.loads((home / "Language.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return "system"
    return code if isinstance(code, str) and code in LANGUAGES else "system"


def configure(code):
    global current, _messages
    current = code if code in LANGUAGES else match(system_languages())
    try:
        messages = json.loads((LOCALES / f"{current}.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        messages = {}
    _messages = messages if isinstance(messages, dict) else {}


def tr(key, *arguments):
    """Translate UI text only. Literal filename tokens and argument text stay intact."""
    text = _messages.get(key, key)
    if not arguments:
        return text
    return re.sub(r"\{([0-9]+)\}", lambda m: str(arguments[int(m[1])]), text)
