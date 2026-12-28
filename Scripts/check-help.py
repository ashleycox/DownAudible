#!/usr/bin/env python3
"""Check coverage and local links in all three DownAudible manuals."""

import hashlib
import sys
from html.parser import HTMLParser
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import urlsplit

import markdown

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "Windows"))
from downaudible_windows.helpbook import build_help


class Page(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.path = path
        self.ids = set()
        self.links = []
        self.images = []
        text = path.read_text(encoding="utf-8")
        if path.suffix == ".md":
            text = markdown.markdown(text, extensions=["toc", "tables", "fenced_code"])
        self.feed(text)
        self.close()

    def handle_starttag(self, tag, attributes):
        attrs = dict(attributes)
        if "id" in attrs:
            self.ids.add(attrs["id"])
        if tag == "a" and "href" in attrs:
            self.links.append(attrs["href"])
        if tag == "img":
            if not attrs.get("alt", "").strip():
                raise ValueError(f"{self.path.name} has an image without alternative text")
            self.images.append(attrs["src"])


def check_manual(platform, folder, suffix, seen):
    pages = {path.name: Page(path) for path in folder.glob(f"*.{suffix}")}
    chapters = {}
    images = set()
    for name, page in pages.items():
        if name.startswith("help-"):
            if len(set(page.images)) != len(page.images):
                raise ValueError(f"{platform} {name} repeats a screenshot")
            chapters[page.path.stem] = len(page.images)
        images.update(page.images)
        for link in page.links:
            url = urlsplit(link)
            if url.scheme:
                continue
            target = pages.get(url.path or name)
            if not target or (url.fragment and url.fragment not in target.ids):
                raise ValueError(f"{platform} {name} has a broken link to {link}")
    for source in sorted(images):
        path = folder / source
        if path.parent != folder / "images" or not path.is_file():
            raise ValueError(f"{platform} needs a local screenshot at {source}")
        data = path.read_bytes()
        if not data.startswith(b"\x89PNG\r\n\x1a\n"):
            raise ValueError(f"{path} is not a PNG")
        digest = hashlib.sha256(data).digest()
        if digest in seen:
            raise ValueError(f"{platform} {source} duplicates {seen[digest]}")
        seen[digest] = f"{platform} {source}"
    print(f"{platform}: {len(chapters)} chapters, {sum(chapters.values())} illustrations, {len(images)} screenshots")
    return chapters, len(images)


def main():
    seen = {}
    expected, distinct = check_manual("macOS", ROOT / "DownAudible/Help/Manual", "md", seen)
    if not expected or not distinct:
        raise ValueError("The macOS manual is empty")
    with TemporaryDirectory() as directory:
        for platform in ("Windows", "Linux"):
            folder = Path(directory) / platform
            build_help(ROOT / "Windows/Manual", folder, linux=platform == "Linux")
            chapters, count = check_manual(platform, folder, "html", seen)
            for name in sorted(chapters.keys() | expected.keys()):
                if chapters.get(name) != expected.get(name):
                    raise ValueError(f"{platform} {name} has {chapters.get(name)} illustrations, "
                                     f"macOS has {expected.get(name)}")
            if count != distinct:
                raise ValueError(f"{platform} has {count} distinct screenshots, macOS has {distinct}")


if __name__ == "__main__":
    main()
