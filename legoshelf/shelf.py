"""The shelf is the filesystem. No database.

    /srv/lego/sets/<number>/set.json     details, owners, booklet list, status
    /srv/lego/sets/<number>/box.png      box art
    /srv/lego/sets/<number>/<number>-<book>of<total>.pdf  (+ .png cover)

One folder per set means a backup is a copy, a restore is a copy, and the files
still make sense to a person browsing the share with no app at all.
set.json is written to a temp file and renamed, so a reader never sees half of one.
"""

from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path

# Who builds: set LEGOSHELF_OWNERS to a comma-separated list, e.g. "Alex,Sam,Grandpa".
OWNERS = tuple(o.strip() for o in os.environ.get("LEGOSHELF_OWNERS", "Builder 1,Builder 2").split(",") if o.strip())


class Shelf:
    def __init__(self, root: Path):
        self.root = Path(root)
        self.sets = self.root / "sets"
        self.sets.mkdir(parents=True, exist_ok=True)

    def folder(self, num: str) -> Path:
        if not re.fullmatch(r"[0-9A-Za-z-]{1,20}", num):
            raise ValueError(num)
        return self.sets / num

    def get(self, num: str) -> dict | None:
        p = self.folder(num) / "set.json"
        if not p.exists():
            return None
        return json.loads(p.read_text())

    def put(self, s: dict) -> dict:
        d = self.folder(s["number"])
        d.mkdir(exist_ok=True)
        s["updated"] = int(time.time())
        tmp = d / ".set.json.tmp"
        tmp.write_text(json.dumps(s, indent=1, ensure_ascii=False))
        os.replace(tmp, d / "set.json")
        return s

    def all(self) -> list[dict]:
        out = []
        for p in self.sets.glob("*/set.json"):
            try:
                out.append(json.loads(p.read_text()))
            except (OSError, ValueError):
                continue
        return sorted(out, key=lambda s: s.get("added", 0), reverse=True)

    def delete(self, num: str) -> bool:
        d = self.folder(num)
        if not d.exists():
            return False
        # Moved aside, not removed: a child's tap shouldn't destroy the only copy.
        trash = self.root / "trash"
        trash.mkdir(exist_ok=True)
        os.replace(d, trash / f"{num}-{int(time.time())}")
        return True


def booklet_filename(num: str, b: dict, idx: int) -> str:
    if b.get("info"):
        return f"{num}-info{idx}.pdf"
    if b.get("book") and b.get("of") and b["of"] > 1:
        return f"{num}-{b['book']}of{b['of']}.pdf"
    return f"{num}.pdf" if idx == 1 else f"{num}-{idx}.pdf"
