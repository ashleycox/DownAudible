#!/bin/bash
# Run in an isolated desktop session with a disposable keyring.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export DOWNAUDIBLE_FFMPEG="${XDG_CACHE_HOME:-$HOME/.cache}/downaudible/Media/ffmpeg"
export DOWNAUDIBLE_FFPROBE="${XDG_CACHE_HOME:-$HOME/.cache}/downaudible/Media/ffprobe"
export XDG_DATA_HOME="$work/data" XDG_CONFIG_HOME="$work/config" XDG_RUNTIME_DIR="$work"
printf synthetic | gnome-keyring-daemon --unlock --components=secrets
DOWNAUDIBLE_TEST_KEYRING=1 PYTHONPATH=Windows /usr/bin/python3 -m unittest discover -s Windows/tests -v
Linux/downaudible --smoke-test "$work/smoke.json"
cat "$work/smoke.json"
/usr/bin/python3 - "$work/smoke.json" <<'PY'
import json
from pathlib import Path
import sys

report = json.loads(Path(sys.argv[1]).read_text())
assert "error" not in report, report
assert report["platform"] == "__WXGTK__"
assert report["download_conversion_and_chapters"] and report["queue_persisted"]
assert report["mp3_chapters_for_upload"] == 3
PY
