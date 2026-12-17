"""Render the shared desktop manual with platform-specific sections and captures."""

import re
import shutil
from html import escape
from pathlib import Path

import markdown


def linux_chapter(text, chapter, images):
    # Share chapters and substitute whole sections where the desktop workflow differs.
    if chapter.is_file():
        def sections(markdown_text):
            return re.split(r"(?m)^## ", markdown_text)

        changes = {section.partition("\n")[0]: section for section in sections(chapter.read_text(encoding="utf-8"))[1:]}
        intro, *body = sections(text)
        text = intro + "".join("## " + changes.get(section.partition("\n")[0], section).rstrip() + "\n\n"
                               for section in body)
    text = text.replace("DownAudible for Windows", "DownAudible for Linux")
    text = text.replace("File Explorer", "File Manager").replace("Recycle Bin", "Trash")
    if chapter.name in ("help-06-files.md", "help-12-settings.md"):
        text = text.replace("a backslash", "a forward slash").replace("\\", "/")
    # Only use native screenshots that have been reviewed on Linux.
    return re.sub(r"!\[[^\n]*?\]\(images/([^)]+)\)",
                  lambda match: match[0] if (images / match[1]).is_file() else "", text)


def build_help(source: Path, destination: Path, *, linux=False) -> Path:
    destination.mkdir(parents=True, exist_ok=True)
    platform = Path(__file__).resolve().parents[2] / "Linux/Manual" if linux else source
    images = platform / "images"
    if images.is_dir():
        shutil.copytree(images, destination / "images", dirs_exist_ok=True)
    shutil.copyfile(source / "help.css", destination / "help.css")
    for path in sorted(source.glob("*.md")):
        text = path.read_text(encoding="utf-8")
        if linux:
            text = linux_chapter(text, platform / path.name, images)
        text = re.sub(r"(\]\([A-Za-z0-9-]+)\.md(?=[)#])", r"\1.html", text)
        title = text.splitlines()[0].removeprefix("# ").strip()
        body = markdown.markdown(text, extensions=["tables", "toc", "fenced_code"])
        navigation = "" if path.stem == "README" else '<nav><a href="README.html">Manual contents</a></nav>'
        document = f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{escape(title)} · DownAudible Help</title><link rel="stylesheet" href="help.css"></head>
<body><a class="skip" href="#main">Skip to content</a>{navigation}<main id="main">{body}</main></body></html>
"""
        (destination / path.with_suffix(".html").name).write_text(document, encoding="utf-8")
    return destination / "README.html"
