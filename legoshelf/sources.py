"""Where manuals and set numbers come from.

Two lookups, both scraped from public pages a person would use in a browser:

- LEGO's own building-instructions page carries a Next.js data block with the
  set's name, year, theme, box image and every booklet in order. That is the
  whole manual source. Sets older than ~2000 are not on it (status "Not Found").
- Brickset's site search also finds sets by name (`search_sets`), and resolves either box barcode (US UPC or EAN) to a set
  number. UPCitemdb's free trial endpoint is the fallback for UPCs only.

No API keys. If either page changes shape, the parse raises LookupFailed with
what it saw rather than returning a half-filled set.
"""

from __future__ import annotations

import html
import json
import re
import time

import httpx

UA = "Mozilla/5.0 (compatible; BrickShelf/1.0; home manual library)"
LEGO_PAGE = "https://www.lego.com/en-us/service/building-instructions/{num}"


class LookupFailed(Exception):
    pass


def client() -> httpx.AsyncClient:
    return httpx.AsyncClient(headers={"User-Agent": UA}, follow_redirects=True, timeout=60)


def is_barcode(q: str) -> bool:
    """UPC-A is 12 digits, EAN-13 is 13. Set numbers top out at 7 (e.g. 6200018 polybags)."""
    return q.isdigit() and len(q) in (12, 13)


def normalise_set_number(q: str) -> str:
    """'31175-1' / ' 31175 ' -> '31175'. LEGO's page wants the bare number."""
    q = q.strip()
    m = re.fullmatch(r"(\d{3,7})(?:-\d+)?", q)
    if not m:
        raise LookupFailed(f"'{q}' doesn't look like a set number or a box barcode")
    return m.group(1)


def _walk(o):
    if isinstance(o, dict):
        if o.get("__typename") == "CS_BuildingInstructionsForSet":
            yield o
        for v in o.values():
            yield from _walk(v)
    elif isinstance(o, list):
        for v in o:
            yield from _walk(v)


def _clean_theme(t: str) -> str:
    return re.sub(r"^LEGO\s*(®|™)?\s*", "", t or "").strip()


def parse_lego_page(html: str, num: str) -> dict | None:
    """The set's details and booklets, or None when LEGO has no instructions for it."""
    m = re.search(r'<script id="__NEXT_DATA__"[^>]*>(.*?)</script>', html, re.S)
    if not m:
        raise LookupFailed("LEGO's instructions page has no data block any more; the page layout changed")
    found = [x for x in _walk(json.loads(m.group(1)))]
    if not found:
        raise LookupFailed("LEGO's instructions page has no set data; the page layout changed")
    entry = found[0]
    data = entry.get("data") or {}
    if entry.get("status") != "ok" or not data.get("buildingInstructions"):
        return None
    booklets = []
    for b in data["buildingInstructions"]:
        pdf = b.get("pdf") or {}
        url = pdf.get("pdfUrl")
        if not url:
            continue
        seq = b.get("sequence") or {}
        booklets.append({
            "url": url,
            "cover_url": (pdf.get("coverImage") or {}).get("src"),
            "size": int(pdf.get("fileSize") or 0),
            "book": int(seq.get("element") or 0) or None,
            "of": int(seq.get("total") or 0) or None,
            "info": bool(b.get("isAdditionalInfoBooklet")),
        })
    return {
        "number": str(data.get("setNumber") or num),
        "name": (data.get("name") or "").strip(),
        "year": data.get("year"),
        "age": data.get("ageRating"),
        "pieces": int(data["setPieceCount"]) if str(data.get("setPieceCount") or "").isdigit() else None,
        "theme": _clean_theme((data.get("theme") or {}).get("themeName")),
        "image_url": (data.get("setImage") or {}).get("src"),
        "booklets": booklets,
    }


async def lego_set(c: httpx.AsyncClient, num: str) -> dict | None:
    r = await c.get(LEGO_PAGE.format(num=num))
    r.raise_for_status()
    return parse_lego_page(r.text, num)


def parse_brickset_search(html: str) -> list[str]:
    seen = []
    for s in re.findall(r'href="/sets/(\d+)-\d+/', html):
        if s not in seen:
            seen.append(s)
    return seen


async def barcode_to_set(c: httpx.AsyncClient, code: str) -> str:
    r = await c.get("https://brickset.com/sets", params={"query": code})
    if r.status_code == 200:
        hits = parse_brickset_search(r.text)
        if hits:
            return hits[0]
    if len(code) == 12:
        r = await c.get("https://api.upcitemdb.com/prod/trial/lookup", params={"upc": code})
        if r.status_code == 200:
            for item in r.json().get("items", []):
                m = re.search(r"\b(\d{4,7})\b", item.get("title", ""))
                if m:
                    return m.group(1)
    raise LookupFailed(f"No set found for barcode {code}. Try the set number printed on the box instead.")


def parse_brickset_results(page: str) -> list[dict]:
    """One row per set card on a Brickset search page, in page order, variant -1 only."""
    out, seen = [], set()
    for card in page.split("<article class='set'>")[1:]:
        m = re.search(r'title="(\d+)-(\d+): ([^"]*)"', card)
        if not m or m.group(2) != "1" or m.group(1) in seen:
            continue
        seen.add(m.group(1))
        img = re.search(r'src="(https://images\.brickset\.com/sets/small/[^"]+)"', card)
        theme = re.search(r"href='/sets/theme-[^']*'>([^<]+)</a>", card)
        year = re.search(r"class='year'[^>]*>(\d{4})</a>", card)
        out.append({
            "number": m.group(1),
            "name": html.unescape(m.group(3)).strip(),
            "theme": html.unescape(theme.group(1)).strip() if theme else None,
            "year": year.group(1) if year else None,
            "image": img.group(1) if img else None,
        })
    return out


def rank(results: list[dict], q: str) -> list[dict]:
    """Exact name first, then names holding every word of the query, newest first within each."""
    words = [w for w in re.split(r"\W+", q.lower()) if w]
    want = " ".join(words)
    def key(r):
        name = " ".join(w for w in re.split(r"\W+", r["name"].lower()) if w)
        return (name != want, not all(w in name.split() or w in name for w in words), -int(r["year"] or 0))
    return sorted(results, key=key)


SEARCH_PAGES = 4  # Brickset shows 25 per page and matches words loosely ("boy" hits minifig names)
SEARCH_TTL = 3600
_search_cache: dict[str, tuple[float, list[dict]]] = {}


class Busy(LookupFailed):
    pass


async def search_sets(c: httpx.AsyncClient, q: str) -> list[dict]:
    """Pages are fetched one at a time and cached for an hour: Brickset answers 429 to bursts
    (hit 2026-11-23 after a dozen test searches). A 429 mid-way keeps what already arrived."""
    key = " ".join(q.lower().split())
    hit = _search_cache.get(key)
    if hit and time.time() - hit[0] < SEARCH_TTL:
        return hit[1]
    r = await c.get("https://brickset.com/sets", params={"query": q})
    if r.status_code == 429:
        raise Busy("Brickset is busy right now. Try again in a few minutes, or use the set number.")
    r.raise_for_status()
    rows = parse_brickset_results(r.text)
    m = re.search(r"of ([\d,]+) matches", r.text)
    total = int(m.group(1).replace(",", "")) if m else len(rows)
    for page in range(2, min(SEARCH_PAGES, -(-total // 25)) + 1):
        x = await c.get(f"https://brickset.com/sets/page-{page}", params={"query": q})
        if x.status_code != 200:
            break
        rows += parse_brickset_results(x.text)
    seen, unique = set(), []
    for row in rows:
        if row["number"] not in seen:
            seen.add(row["number"]); unique.append(row)
    out = rank(unique, q)[:24]
    _search_cache[key] = (time.time(), out)
    return out
