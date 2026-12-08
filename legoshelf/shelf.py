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

# Who builds. Managed from the grown-ups settings (stored in owners.json); LEGOSHELF_OWNERS
# (comma-separated, e.g. "Alex,Sam,Grandpa") only seeds the list on a fresh install.
DEFAULT_OWNERS = tuple(o.strip() for o in os.environ.get("LEGOSHELF_OWNERS", "Builder 1,Builder 2").split(",") if o.strip())
MAX_BUILDERS = 12
MAX_NAME = 24


class Builders:
    """The builder names shown as filter chips and used to tag sets. Kept in owners.json
    next to the sets, written temp-file + rename like set.json."""

    def __init__(self, root: Path):
        self.path = Path(root) / "owners.json"

    def all(self) -> list[str]:
        try:
            names = json.loads(self.path.read_text())
            if isinstance(names, list):
                return [n for n in names if isinstance(n, str) and n]
        except (OSError, ValueError):
            pass
        return list(DEFAULT_OWNERS)

    def _save(self, names: list[str]) -> list[str]:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_name(".owners.json.tmp")
        tmp.write_text(json.dumps(names, ensure_ascii=False))
        os.replace(tmp, self.path)
        return names

    @staticmethod
    def clean(name: str) -> str:
        n = " ".join((name or "").split())
        if not n:
            raise ValueError("A builder needs a name")
        if len(n) > MAX_NAME:
            raise ValueError(f"Keep names to {MAX_NAME} characters")
        if any(c in n for c in ",/\\"):
            raise ValueError("Names can't contain commas or slashes")
        if n.casefold() == "everyone":
            raise ValueError("Everyone is already a chip; pick another name")
        return n

    def _taken(self, n: str, names: list[str], ignore: str | None = None) -> bool:
        return any(x.casefold() == n.casefold() and x != ignore for x in names)

    def add(self, name: str) -> list[str]:
        n, names = self.clean(name), self.all()
        if self._taken(n, names):
            raise ValueError(f"{n} is already a builder")
        if len(names) >= MAX_BUILDERS:
            raise ValueError(f"That's the maximum of {MAX_BUILDERS} builders")
        return self._save(names + [n])

    def rename(self, old: str, new: str) -> list[str]:
        n, names = self.clean(new), self.all()
        if old not in names:
            raise KeyError(old)
        if self._taken(n, names, ignore=old):
            raise ValueError(f"{n} is already a builder")
        return self._save([n if x == old else x for x in names])

    def remove(self, name: str) -> list[str]:
        names = self.all()
        if name not in names:
            raise KeyError(name)
        return self._save([x for x in names if x != name])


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

    def retag(self, old: str, new: str | None) -> int:
        """Rename (new) or untag (None) a builder on every set. Returns how many sets changed."""
        changed = 0
        for s in self.all():
            owners = s.get("owners") or []
            if old in owners:
                s["owners"] = [new if o == old else o for o in owners if new is not None or o != old]
                self.put(s)
                changed += 1
        return changed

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
