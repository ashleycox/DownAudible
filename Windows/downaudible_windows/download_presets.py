"""Shared download defaults and named, self-contained conversion profiles."""

from copy import deepcopy

from .localization import tr
from .media import ConversionOptions
from .state import DEFAULT_CONVERSION, DEFAULT_DOWNLOAD, OPEN_AFTER_SAVING, conversion_outputs, output_id

BUILT_IN_PRESETS = {
    "M4B only": (False, "m4b", "single"),
    "Original + M4B": (True, "m4b", "single"),
    "MP3 by chapter": (False, "mp3", "separate"),
    "M4B + MP3 by chapter": (False, "m4b", "single"),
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
    if name == "M4B + MP3 by chapter":
        conversion["additional"] = [dict(DEFAULT_CONVERSION, format="mp3", chapter_mode="separate",
                                         output_id="mp3-chapters")]
    return options, conversion


def validate_conversions(profile, *, require_upload=False):
    recipes = []
    ids = set()
    for output in conversion_outputs(profile):
        options = ConversionOptions.read(output)
        options.validate()
        recipe = options.output_recipe()
        if recipe in recipes:
            raise ValueError(tr("Change or remove the duplicate conversion."))
        recipes.append(recipe)
        key = output_id(output)
        if not isinstance(key, str) or not key or key in ids:
            raise ValueError(tr("Each conversion must have a unique identifier."))
        ids.add(key)
    if require_upload and profile.get("upload_id", output_id(profile)) not in ids:
        raise ValueError(tr("Choose a conversion to upload to Audiobookshelf."))


def _output(values):
    if not isinstance(values, dict) or any(
            type(values.get(key, default)) is not type(default) for key, default in DEFAULT_CONVERSION.items()):
        raise ValueError(tr("Check the conversion settings."))
    output = {key: values.get(key, default) for key, default in DEFAULT_CONVERSION.items()}
    if values.get("name"):
        if not isinstance(values["name"], str):
            raise ValueError(tr("Check the conversion name."))
        output["name"] = values["name"]
    if "output_id" in values:
        output["output_id"] = values["output_id"]
    return output


def preset_values(download, profile, *, validate=True):
    """Copy only reusable settings. Never carry batch paths, restart flags or live references."""
    options = {key: download[key] if type(download.get(key)) is type(default) else default
               for key, default in DEFAULT_DOWNLOAD.items()}
    if options["open_after_saving"] not in dict(OPEN_AFTER_SAVING):
        options["open_after_saving"] = "off"
    conversion = _output(profile)
    additional = profile.get("additional", [])
    if not isinstance(additional, list):
        raise ValueError(tr("Check the additional conversions."))
    if additional:
        conversion["additional"] = [_output(item) for item in additional]
    if "upload_id" in profile and profile["upload_id"] != output_id(profile):
        if not isinstance(profile["upload_id"], str):
            raise ValueError(tr("Choose a conversion to upload to Audiobookshelf."))
        conversion["upload_id"] = profile["upload_id"]
    if validate:
        if not any(options[key] for key in ("downloadAudio", "downloadPDF", "downloadCover",
                                            "downloadChapters", "downloadAnnotations")):
            raise ValueError(tr("Choose audio or at least one companion file."))
        validate_conversions(conversion, require_upload=True)
    return {"download": options, "conversion": conversion}


def stored_presets(settings):
    raw = settings.get("download_presets")
    valid = {}
    if not isinstance(raw, dict):
        return valid
    for name, preset in raw.items():
        if not isinstance(name, str):
            continue
        # Retain a user preset created before the two-format built-in was added.
        if name.casefold() == "M4B + MP3 by chapter".casefold():
            suffix = 1
            while not available_name(f"{name} ({suffix})", {**raw, **valid}):
                suffix += 1
            name = f"{name} ({suffix})"
        if not available_name(name, valid) or not isinstance(preset, dict):
            continue
        download, conversion = preset.get("download"), preset.get("conversion")
        if not isinstance(download, dict) or not isinstance(conversion, dict):
            continue
        try:
            # Retain editable legacy presets even if their upload choice needs replacing.
            saved = preset_values(download, conversion, validate=False)
            for output in conversion_outputs(saved["conversion"]):
                ConversionOptions.read(output).validate()
        except ValueError:
            continue
        valid[name] = saved
    return valid


def resolve_preset(name, presets, download):
    if name in BUILT_IN_PRESETS:
        return built_in_settings(name, download)
    return presets[name]["download"].copy(), deepcopy(presets[name]["conversion"])


def matching_preset(name, presets, download, conversion):
    if isinstance(name, str) and (name in presets or name in BUILT_IN_PRESETS):
        expected = resolve_preset(name, presets, download)
        if preset_values(*expected, validate=False) == preset_values(download, conversion, validate=False):
            return name
    return None
