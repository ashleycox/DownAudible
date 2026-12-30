"""Check both desktop clients and the Windows installer without importing wx or SwiftUI."""

import ast
import json
from pathlib import Path
import re
import sys
import textwrap

ROOT = Path(__file__).resolve().parent.parent
DESKTOP = ROOT / "Windows/downaudible_windows"
LOCALES = DESKTOP / "locales"
LANGUAGES = ("fr", "es", "de", "it", "pt-BR", "pt-PT", "ja", "nl", "pl", "sv", "da", "nb")
ENGLISH = ("en-US", "en-GB")
MENUS = ("&File", "&View", "&Audiobooks", "&Downloads", "&Tools", "&Help")
INSTALLER_LANGUAGES = (
    "English", "French", "Spanish", "German", "Italian", "PortugueseBR", "Portuguese",
    "Japanese", "Dutch", "Polish", "Swedish", "Danish", "Norwegian",
)
# Stable enum values, queue states and other labels translated only for display.
DYNAMIC = {
    "Library", "Downloads", "Convert Files", "Sort Library", "Filter Library", "Visibility",
    "Title", "Author", "Series", "Narrator", "Genre", "Language", "Release Year", "Download Status",
    "Tag", "Access", "Listening Progress", "Indefinite Access", "Audible Plus", "Other Titles", "Unknown",
    "Not Started", "In Progress", "Finished", "Hidden Titles", "Ignored Titles", "All Titles",
    "Ready to download", "Downloads ignored", "Already saved or matched", "Unavailable from Audible",
    "Outside the loaded library", "Downloaded", "Matched", "Incomplete", "Files missing", "Not downloaded",
    "Unavailable", "All Audiobooks", "To Download", "Ignored", "Added", "No longer listed", "Updated",
    "All books", "Purchased", "Needs work", "No Longer Listed", "Missing original", "Missing PDF",
    "Missing conversions", "Saved locally", "Missing on Audiobookshelf", "Different edition",
    "Saved", "Missing", "Unchecked", "On server", "Original Audible audio in the default player",
    "Converted audio in the default player", "M4B only", "Original + M4B", "MP3 by chapter", "M4B + MP3 by chapter",
    "Copy", "Move", "Link in Place", "Web Browser", "Enter Credentials", "Android Browser (Advanced)",
    "CLI profile", "Auth file", "OpenAudible", "Bookmark", "Note", "Best", "High", "Normal", "Off",
    "General", "Accounts", "Conversion", "Files", "Jobs", "Notifications", "Audiobookshelf", "Automation",
    "Storage", "Preset", "Trash", "Recycle Bin", "File Manager", "File Explorer", "desktop keyring",
    "Windows account", "forward slash", "backslash", "Download", "Edit", "Waiting", "Running", "Stopped",
    "Interrupted", "Failed", "Completed", "Cancelled", "Warning", "Uploading", "Sent", "Already in library",
    "Download Completed", "Conversion Completed", "Download Failed", "Conversion Failed", "Book Finished", "Queue Finished",
    "No valid ISBN or ASIN", "Duplicate edition", "Unmatched", "download", "conversion",
    "Restarting audio from the beginning", "Audio downloaded", "Preparing conversion", "Conversion completed",
    "Saved files", "Downloading an AAXC copy for conversion", "Downloading companion files",
    "Saving chapter or annotation data", "Cover saved", "Converting audio", "Downloading audio",
    "Waiting for scheduled hours", "Waiting for free disk space", "Waiting for the library drive",
    "Companion PDF saved", "Notes saved", "Chapters saved",
    "Preparing", "Saving files", "Queued", "In progress", "Partial", "Staged audio", "Original tags", "Duplicate",
}
SWIFT_LITERAL = re.compile(r'\btr\(\s*("""[\s\S]*?"""|"(?:[^"\\\n]|\\.)*")')
TOKEN = re.compile(r"\{[^{}]*\}|\*\*|\n")
INSTALLER_TOKEN = re.compile(r"\$\{\w+\}|\$\w+|\$\\[rn]|&")
LITERALS = (
    "DownAudible", "Audiobookshelf", "OpenAudible", "Widevine", "FFmpeg", "GitHub",
    "AAXC", "M4B", "MP3", "config.toml", ".voucher", "Linux/downaudible --setup",
)


def keys():
    result = DYNAMIC.copy()
    for path in (ROOT / "DownAudible").rglob("*.swift"):
        for literal in SWIFT_LITERAL.findall(path.read_text(encoding="utf-8")):
            if literal.startswith('"""'):
                value = textwrap.dedent(literal[3:-3]).strip("\n")
            else:
                value = json.loads(literal)
            result.add(value)
    for path in DESKTOP.glob("*.py"):
        tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
        for node in ast.walk(tree):
            if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and node.func.id == "tr":
                key = node.args[0]
                if isinstance(key, ast.JoinedStr):
                    raise ValueError(f"{path.name}:{node.lineno} Translate the template before formatting")
                if isinstance(key, ast.Constant):
                    fields = sorted(int(i) for i in re.findall(r"\{([0-9]+)\}", key.value))
                    if fields != list(range(len(node.args) - 1)):
                        raise ValueError(f"{path.name}:{node.lineno} Incorrect argument count")
                    result.add(key.value)
    return result


def unique(pairs):
    values = dict(pairs)
    if len(values) != len(pairs):
        raise ValueError("Duplicate translation key")
    return values


def check():
    expected = keys()
    errors = []
    codes = (*ENGLISH, *LANGUAGES)
    if {path.stem for path in LOCALES.glob("*.json")} != set(codes):
        errors.append("The locale files do not match the supported languages")
    for code in codes:
        if not (ROOT / "DownAudible" / f"{code}.lproj" / "InfoPlist.strings").is_file():
            errors.append(f"{code} missing macOS permission strings")
        messages = json.loads((LOCALES / f"{code}.json").read_text(encoding="utf-8"), object_pairs_hook=unique)
        if code not in ENGLISH:
            for key in sorted(expected - messages.keys()):
                errors.append(f"{code} missing {key!r}")
        for key in sorted(messages.keys() - expected):
            errors.append(f"{code} unused {key!r}")
        for key, value in messages.items():
            if not isinstance(value, str) or not value.strip() or sorted(TOKEN.findall(key)) != sorted(TOKEN.findall(value)):
                errors.append(f"{code} invalid text or placeholders in {key!r}")
                continue
            for literal in LITERALS:
                if literal in key and literal not in value:
                    errors.append(f"{code} missing {literal} in {key!r}")
            if key.count("&") != value.count("&") or "\t" in value:
                errors.append(f"{code} invalid menu shortcut in {key!r}")

        mnemonics = [messages.get(key, key).partition("&")[2][:1].casefold() for key in MENUS]
        if "" in mnemonics or len(set(mnemonics)) != len(mnemonics):
            errors.append(f"{code} missing or duplicate top-level menu shortcut")

    installer = ROOT / "Windows/packaging"
    wizard = (installer / "installer.nsi").read_text(encoding="utf-8")
    strings = (installer / "languages.nsh").read_text(encoding="utf-8")
    names = set(re.findall(r"\$\((DA_\w+)\)", wizard))
    languages = re.findall(r'!insertmacro MUI_LANGUAGE "(\w+)"', wizard)
    if sorted(languages) != sorted(INSTALLER_LANGUAGES):
        errors.append("Installer language selector is out of sync")

    def installer_messages(language):
        return re.findall(r'^LangString (DA_\w+) \$\{LANG_' + language.upper() + r'\} "(.+)"$', strings, re.M)

    english = dict(installer_messages("English"))
    for language in languages:
        available = installer_messages(language)
        if set(dict(available)) != names or len(available) != len(names):
            errors.append(f"{language} installer strings do not match")
        for name, message in available:
            if sorted(INSTALLER_TOKEN.findall(message)) != sorted(INSTALLER_TOKEN.findall(english.get(name, ""))):
                errors.append(f"{language} invalid installer variables, line breaks or shortcut in {name}")
    if errors:
        sys.exit("\n".join(errors))
    print(f"Checked {len(expected)} messages, {len(codes)} localisations and {len(names)} installer messages.")


if __name__ == "__main__":
    check()
