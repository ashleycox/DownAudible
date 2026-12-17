"""Named batch settings for the Download As dialog."""

from .media import ConversionOptions
from .state import DEFAULT_CONVERSION, DEFAULT_DOWNLOAD

BUILT_IN_PRESETS = {
    "M4B only": (False, "m4b", "single"),
    "Original + M4B": (True, "m4b", "single"),
    "MP3 by chapter": (False, "mp3", "separate"),
}


def available_name(proposed, saved, *, excluding=None):
    name = proposed.strip()
    used = {item.casefold() for item in BUILT_IN_PRESETS}
    used.update(item.casefold() for item in saved if item != excluding)
    return name if 0 < len(name) <= 80 and name.casefold() not in used else None


def built_in_settings(name, current):
    keep_original, audio_format, chapters = BUILT_IN_PRESETS[name]
    options = {**current, "downloadAudio": True, "convert": True, "keepOriginal": keep_original}
    conversion = {**DEFAULT_CONVERSION, "format": audio_format, "chapter_mode": chapters}
    return options, conversion


def stored_presets(settings):
    raw = settings.get("download_presets")
    valid = {}
    if not isinstance(raw, dict):
        return valid
    for name, preset in raw.items():
        if not available_name(name, valid) or not isinstance(preset, dict):
            continue
        download, conversion = preset.get("download"), preset.get("conversion")
        if not isinstance(download, dict) or not isinstance(conversion, dict):
            continue
        if any(type(conversion.get(key, default)) is not type(default) for key, default in DEFAULT_CONVERSION.items()):
            continue
        conversion = {key: value for key, value in conversion.items()
                      if key in DEFAULT_CONVERSION or key in ("additional", "output_id", "upload_id")}
        conversion = {**DEFAULT_CONVERSION, **conversion}
        if not isinstance(conversion.get("additional", []), list):
            continue
        try:
            for item in [conversion, *conversion.get("additional", [])]:
                if not isinstance(item, dict):
                    raise ValueError
                ConversionOptions.read(item).validate()
        except ValueError:
            continue
        valid[name] = {
            "download": {
                key: download[key] if type(download.get(key)) is type(default) else default
                for key, default in DEFAULT_DOWNLOAD.items()
            },
            "conversion": conversion,
        }
    return valid
