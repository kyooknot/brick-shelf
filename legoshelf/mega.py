"""MEGA (Mattel) sets: Pokémon before the LEGO deal, Halo, Hot Wheels and friends.

Two sources, because neither covers everything:

- Mattel's "MEGA building instructions" blog lists recent sets (2021 on) as cards:
  aria-label "Name - code", a PDF link and a picture. ~115 entries over 8
  category tags, so the whole thing is crawled into a catalog file and refreshed
  weekly. That catalog is what makes name search and box art possible.
  One code can carry several cards: a multipack (JCR81 = Eevee + Charmander).
- Older sets (MEGA Construx, 2017-2020, e.g. GKY96) are only on Mattel's support
  site, by product code: instruction_sheets/<CODE>.pdf, or <CODE>-1.pdf, -2 ...
  for multi-booklet sets. No name and no picture come with those; the admin
  names the set and the card shows the manual's cover page.

A MEGA product code is three letters and two digits, printed on the box and on
the manual. Codes are stored upper-case and are the set's folder name.
"""

from __future__ import annotations

import html
import json
import re
import time
from pathlib import Path

import httpx

# Mattel publishes building instructions on two blogs with the SAME card layout:
# the long-running MEGA line, and the newer "Mattel Brick Shop" collector line
# (LEGO-style brick car kits that come with a Hot Wheels die-cast and carry no
# Mega branding). Both key sets by a 3-letter-2-digit product code, so both are
# crawled into one catalog and every set remembers which brand it is.
BLOGS = (
    ("MEGA", "https://shop.mattel.com/blogs/mega-building-instructions/tagged/en-us-category-{tag}"),
    ("BRICK_SHOP", "https://shop.mattel.com/blogs/mattel-brick-shop-building-instructions/tagged/en-us-category-{tag}"),
)
TAGS = ("pokemon", "halo", "hot-wheels", "masters-of-the-universe", "barbie", "monster-high", "tesla", "xbox360")
SHEET = "https://service.mattel.com/instruction_sheets/{name}.pdf"
CATALOG_TTL = 7 * 86400
MAX_PARTS = 12


def is_code(q: str) -> bool:
    return bool(re.fullmatch(r"[A-Za-z]{3}\d{2}", q.strip()))


def _theme(tag: str) -> str:
    return {"pokemon": "Pokémon", "hot-wheels": "Hot Wheels", "masters-of-the-universe": "Masters of the Universe",
            "monster-high": "Monster High", "xbox360": "Xbox 360"}.get(tag, tag.replace("-", " ").title())


def parse_listing(page: str, tag: str, brand: str = "MEGA") -> list[dict]:
    out = []
    for card in page.split('class="blog__article-image"')[1:]:
        lab = re.search(r'aria-label="([^"]*)"', card)
        pdf = re.search(r'href="([^"]+\.pdf)"', card)
        img = re.search(r'<img[^>]*?\ssrc="([^"]+)"', card)
        if not (lab and pdf):
            continue
        m = re.fullmatch(r"(.*?)\s*-\s*([A-Za-z]{3}\d{2})\s*", " ".join(html.unescape(lab.group(1)).split()))
        if not m:
            continue
        out.append({
            "code": m.group(2).upper(),
            "name": m.group(1).strip(),
            "pdf": pdf.group(1),
            # The listing asks for a 360px thumbnail; the same CDN serves a sharper one.
            "image": re.sub(r"/w_\d+,", "/w_800,", img.group(1)) if img else None,
            "theme": _theme(tag),
            "brand": brand,
        })
    return out


async def crawl(c: httpx.AsyncClient) -> list[dict]:
    rows = []
    for brand, blog in BLOGS:
        for tag in TAGS:
            for page in range(1, 20):
                r = await c.get(blog.format(tag=tag), params={"page": page})
                if r.status_code != 200:
                    break
                got = parse_listing(r.text, tag, brand)
                if not got:
                    break
                rows += got
                if f"?page={page + 1}" not in r.text:
                    break
    return rows


def group(rows: list[dict]) -> dict[str, dict]:
    """Code -> one set. Several cards under one code are the builds of a multipack."""
    sets: dict[str, dict] = {}
    for r in rows:
        s = sets.setdefault(r["code"], {"code": r["code"], "brand": r.get("brand", "MEGA"),
                                        "theme": r["theme"], "image": r["image"], "builds": []})
        if r["pdf"] not in [b["pdf"] for b in s["builds"]]:
            s["builds"].append({"name": r["name"], "pdf": r["pdf"], "image": r["image"]})
    for s in sets.values():
        names = [b["name"] for b in s["builds"]]
        s["name"] = names[0] if len(names) == 1 else " & ".join(names)
    return sets


class Catalog:
    def __init__(self, path: Path):
        self.path = Path(path)

    def load(self) -> dict:
        try:
            return json.loads(self.path.read_text())
        except (OSError, ValueError):
            return {"fetched": 0, "sets": {}}

    def stale(self) -> bool:
        return time.time() - self.load().get("fetched", 0) > CATALOG_TTL

    async def refresh(self, c: httpx.AsyncClient) -> dict:
        rows = await crawl(c)
        if not rows:  # a layout change or an outage must not wipe a good catalog
            raise RuntimeError("Mattel's instructions listing returned no sets")
        data = {"fetched": int(time.time()), "sets": group(rows)}
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps(data, ensure_ascii=False, indent=1))
        tmp.replace(self.path)
        return data

    def get(self, code: str) -> dict | None:
        return self.load()["sets"].get(code.upper())

    def search(self, q: str) -> list[dict]:
        words = [w for w in re.split(r"\W+", q.lower()) if w]
        hits = []
        for s in self.load()["sets"].values():
            brand = s.get("brand", "MEGA")
            btext = "brick shop brickshop" if brand == "BRICK_SHOP" else "mega"
            hay = f"{s['name']} {s['theme']} {btext} {s['code']}".lower()
            if words and all(w in hay for w in words):
                hits.append({"number": s["code"], "name": s["name"], "theme": s["theme"], "year": None,
                             "image": s["image"], "brand": brand})
        return sorted(hits, key=lambda h: h["name"])


async def support_sheets(c: httpx.AsyncClient, code: str) -> list[str]:
    """PDF URLs on Mattel's support site for a code: one file, or numbered parts."""
    one = SHEET.format(name=code)
    r = await c.head(one)
    if r.status_code == 200 and "pdf" in r.headers.get("content-type", ""):
        return [one]
    parts = []
    for n in range(1, MAX_PARTS + 1):
        u = SHEET.format(name=f"{code}-{n}")
        r = await c.head(u)
        if r.status_code != 200 or "pdf" not in r.headers.get("content-type", ""):
            break
        parts.append(u)
    return parts
