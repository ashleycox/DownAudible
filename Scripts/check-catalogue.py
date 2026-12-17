"""Time and verify representative catalogue operations against synthetic data."""
from copy import deepcopy
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
from time import perf_counter

ROOT = Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / "Windows"), str(ROOT / "Scripts/Audible")]

import archive_service
from downaudible_windows import catalogue_database as db
from downaudible_windows.live_library import identity
from downaudible_windows.state import read_json


def check(root, count):
    path = root / f"Books-{count}.sqlite"
    doc = read_json(ROOT / "Windows/tests/portable-catalogue.json")
    profile = doc["profiles"][0]
    seed = profile["books"][0]
    profile.update(books=[dict(seed, asin=f"B{i:09d}", title=f"Journey {i}") for i in range(count)],
                   groups=[], retired=[])
    started = perf_counter()
    db.save(path, doc)
    saved = perf_counter()
    loaded = db.load(path)
    opened = perf_counter()
    assert loaded == doc
    report = archive_service.audit(dict(profile=profile, root=str(root), outputs=[dict(id="primary", recipe={})],
                                        keepOriginal=True, includePDF=False))
    audited = perf_counter()
    assert len(report["rows"]) == count and all(row["missing"] == ["primary"] for row in report["rows"])
    updated = deepcopy(doc)
    updated["profiles"][0]["books"][-1]["title"] = "Home"
    updated["revision"] = identity()
    before = perf_counter()
    db.save(path, updated, doc["revision"], doc)
    changed = perf_counter()
    assert db.load(path) == updated
    print(f"{count:>5} titles    Create {saved-started:.3f}s    Open {opened-saved:.3f}s    "
          f"Review {audited-opened:.3f}s    Update {changed-before:.3f}s")


if __name__ == "__main__":
    with TemporaryDirectory() as folder:
        for size in (1000, 5000, 10000):
            check(Path(folder), size)
