"""BRICK Shelf (was LEGO Shelf): every LEGO and MEGA instruction manual the family owns.

Type a set number or scan the box barcode; the shelf fetches every booklet PDF
and the box art from LEGO and keeps them on the NAS. The web page is for adding
and browsing; /api/sets is what the iPad app reads.

Built to replace a document-OCR stack (Paperless-ngx) that was doing a file
shelf's job.
"""

from __future__ import annotations

import asyncio
import contextlib
import logging
import subprocess
import os
import re
import time
from pathlib import Path

from fastapi import Depends, FastAPI, Form, HTTPException, Request, Response, UploadFile
from fastapi.responses import HTMLResponse
from fastapi.staticfiles import StaticFiles
from fastapi.templating import Jinja2Templates
from pydantic import BaseModel

from . import admin as A
from . import mega as M
from . import sources as S
from .shelf import Builders, Shelf, booklet_filename

log = logging.getLogger("legoshelf")
HERE = Path(__file__).parent
DATA = Path(os.environ.get("LEGOSHELF_DATA", "/srv/lego"))

shelf = Shelf(DATA)
builders = Builders(DATA)
catalog = M.Catalog(DATA / "mega-catalog.json")
app = FastAPI(title="BRICK Shelf")
app.mount("/static", StaticFiles(directory=HERE / "static"), name="static")
app.mount("/files", StaticFiles(directory=shelf.sets), name="files")
templates = Jinja2Templates(directory=HERE / "templates")
_running: dict[str, asyncio.Task] = {}


def public(s: dict) -> dict:
    """A set as the page and the iPad app see it: file names become URLs."""
    n = s["number"]
    out = {k: v for k, v in s.items() if k not in ("booklets",)}
    out["brand"] = s.get("brand", "LEGO")
    out["image"] = f"/files/{n}/{s['image']}" if s.get("image") else None
    out["booklets"] = [
        {
            "label": b["label"],
            "pdf": f"/files/{n}/{b['file']}" if b.get("file") else None,
            "cover": f"/files/{n}/{b['cover']}" if b.get("cover") else None,
            "size": b.get("size"),
            "info": b.get("info", False),
        }
        for b in s.get("booklets", [])
    ]
    return out


def label(b: dict) -> str:
    if b.get("info"):
        return "Extra info"
    if b.get("of") and b["of"] > 1:
        return f"Book {b['book']} of {b['of']}"
    return "Instructions"


async def _download(c, url: str, dest: Path) -> int:
    tmp = dest.with_name("." + dest.name + ".part")
    async with c.stream("GET", url) as r:
        r.raise_for_status()
        with open(tmp, "wb") as f:
            async for chunk in r.aiter_bytes(1 << 16):
                f.write(chunk)
    os.replace(tmp, dest)
    return dest.stat().st_size


async def _fetch_lego(c, s: dict, folder: Path) -> None:
    num = s["number"]
    info = await S.lego_set(c, num)
    if info is None:
        raise S.LookupFailed(
            f"LEGO has no instructions online for set {num}. Older sets aren't on their site; "
            "you can upload a PDF instead.")
    s.update({k: info[k] for k in ("name", "year", "age", "pieces", "theme")})
    s["booklets"], used = [], set()
    for i, b in enumerate(info["booklets"], 1):
        fn = booklet_filename(num, b, i)
        if fn in used:
            fn = f"{num}-{i}.pdf"
        used.add(fn)
        s["booklets"].append({**b, "file": None, "label": label(b), "planned": fn})
    shelf.put(s)
    if info.get("image_url"):
        await _download(c, info["image_url"], folder / "box.png")
        s["image"] = "box.png"
    for b in s["booklets"]:
        dest = folder / b.pop("planned")
        if not (dest.exists() and b.get("size") and dest.stat().st_size == b["size"]):
            await _download(c, b["url"], dest)
        b["file"] = dest.name
        if b.get("cover_url"):
            cov = dest.with_suffix(".png")
            await _download(c, b["cover_url"], cov)
            b["cover"] = cov.name
        shelf.put(s)


def _cover_from_pdf(pdf: Path, dest: Path) -> bool:
    """Page 1 as the card picture, for MEGA sets that come with no box art."""
    stem = dest.with_suffix("")
    r = subprocess.run(["pdftoppm", "-png", "-f", "1", "-l", "1", "-scale-to", "800", "-singlefile", str(pdf), str(stem)],
                       capture_output=True, timeout=60)
    return r.returncode == 0 and dest.exists()


async def _fetch_mega(c, s: dict, folder: Path) -> None:
    code = s["number"]
    if catalog.stale():
        try:
            await catalog.refresh(c)
        except Exception:  # noqa: BLE001 - an old catalog, or the support-site fallback, still works
            log.exception("MEGA catalog refresh failed")
    entry = catalog.get(code)
    if entry:
        s.update({"name": s.get("name") or entry["name"], "theme": entry["theme"]})
        urls = [(b["pdf"], b["name"]) for b in entry["builds"]]
        image = entry.get("image")
    else:
        parts = await M.support_sheets(c, code)
        if not parts:
            raise S.LookupFailed(f"Mattel has no instructions online for {code}. Check the code on the box "
                                 "(three letters, two numbers), or upload a PDF instead.")
        urls = [(u, f"Book {i} of {len(parts)}" if len(parts) > 1 else "Instructions") for i, u in enumerate(parts, 1)]
        image = None
        s["name"] = s.get("name") or f"MEGA {code}"
    s["booklets"] = []
    for i, (u, lab) in enumerate(urls, 1):
        dest = folder / (f"{code}.pdf" if len(urls) == 1 else f"{code}-{i}of{len(urls)}.pdf")
        size = await _download(c, u, dest)
        s["booklets"].append({"url": u, "file": dest.name, "label": lab, "size": size, "info": False})
        shelf.put(s)
    if image:
        await _download(c, image, folder / "box.jpg")
        s["image"] = "box.jpg"
    elif _cover_from_pdf(folder / s["booklets"][0]["file"], folder / "box.png"):
        s["image"] = "box.png"


async def fetch_set(num: str) -> None:
    s = shelf.get(num)
    folder = shelf.folder(num)
    try:
        async with S.client() as c:
            await (_fetch_mega if s.get("brand") == "MEGA" else _fetch_lego)(c, s, folder)
        s["status"], s["error"] = "ready", None
        log.info("set %s ready: %d booklets", num, len(s["booklets"]))
    except Exception as e:  # noqa: BLE001 - every failure must land on the card, not in a log nobody reads
        log.exception("set %s failed", num)
        s["status"], s["error"] = "failed", str(e) if isinstance(e, S.LookupFailed) else f"Download failed: {e}"
    shelf.put(s)
    _running.pop(num, None)


def start_fetch(num: str) -> None:
    if num not in _running:
        _running[num] = asyncio.get_running_loop().create_task(fetch_set(num))


@app.on_event("startup")
async def resume_unfinished() -> None:
    for s in shelf.all():
        if s.get("status") == "downloading":
            start_fetch(s["number"])


class AddSet(BaseModel):
    query: str
    owners: list[str] = []
    name: str = ""


class Rename(BaseModel):
    name: str


class Owners(BaseModel):
    owners: list[str]


def _owners(xs: list[str]) -> list[str]:
    return [o for o in builders.all() if o in xs]


class Builder(BaseModel):
    name: str


@app.get("/api/owners")
async def list_builders():
    return {"owners": builders.all()}


@app.post("/api/owners", dependencies=[Depends(A.require_admin)])
async def add_builder(body: Builder):
    try:
        return {"owners": builders.add(body.name)}
    except ValueError as e:
        raise HTTPException(400, str(e))


@app.put("/api/owners/{name}", dependencies=[Depends(A.require_admin)])
async def rename_builder(name: str, body: Builder):
    """Renames the builder and re-tags every set they were on."""
    try:
        owners = builders.rename(name, body.name)
    except KeyError:
        raise HTTPException(404, f"{name} isn't a builder")
    except ValueError as e:
        raise HTTPException(400, str(e))
    return {"owners": owners, "sets_updated": shelf.retag(name, Builders.clean(body.name))}


@app.delete("/api/owners/{name}", dependencies=[Depends(A.require_admin)])
async def remove_builder(name: str):
    """Removes the builder and untags them from every set (the sets stay)."""
    try:
        owners = builders.remove(name)
    except KeyError:
        raise HTTPException(404, f"{name} isn't a builder")
    return {"owners": owners, "sets_updated": shelf.retag(name, None)}


@app.get("/", response_class=HTMLResponse)
async def index(request: Request):
    sets = [public(s) for s in shelf.all()]
    return templates.TemplateResponse(request, "index.html",
                                      {"sets": sets, "owners": builders.all(), "admin": A.is_admin(request)})


class Pin(BaseModel):
    pin: str


@app.post("/api/admin/unlock")
async def unlock(body: Pin, response: Response):
    """Returns the token for the iPad app, and sets it as a cookie for the web page."""
    token = A.check_pin(body.pin)
    response.set_cookie(A.COOKIE, token, max_age=A.TOKEN_DAYS * 86400, httponly=True, secure=True, samesite="lax")
    return {"admin": True, "token": token}


@app.post("/api/admin/lock")
async def lock(response: Response):
    response.delete_cookie(A.COOKIE)
    return {"admin": False}


@app.get("/api/me")
async def me(request: Request):
    return {"admin": A.is_admin(request)}


@app.get("/api/sets")
async def list_sets():
    return {"owners": builders.all(), "sets": [public(s) for s in shelf.all()]}


@app.get("/api/sets/{num}")
async def one_set(num: str):
    s = shelf.get(num)
    if not s:
        raise HTTPException(404, f"Set {num} isn't on the shelf")
    return public(s)


@app.get("/api/search", dependencies=[Depends(A.require_admin)])
async def search(q: str):
    """Find sets by name (or number) to pick from; `on_shelf` marks ones already here."""
    q = q.strip()
    if len(q) < 2:
        raise HTTPException(422, "Type at least two letters")
    try:
        async with S.client() as c:
            if catalog.stale():
                with contextlib.suppress(Exception):
                    await catalog.refresh(c)
            mega = catalog.search(q)
            try:
                rows = await S.search_sets(c, q)
            except S.Busy as e:
                if not mega:
                    raise HTTPException(503, str(e))
                rows = []
    except HTTPException:
        raise
    except Exception as e:  # noqa: BLE001
        raise HTTPException(502, f"Search isn't working right now: {e}")
    rows = mega + [{**r, "brand": "LEGO"} for r in rows]
    have = {s["number"] for s in shelf.all()}
    return {"results": [{**r, "on_shelf": r["number"] in have} for r in rows]}


@app.post("/api/sets", dependencies=[Depends(A.require_admin)])
async def add_set(body: AddSet):
    q = re.sub(r"\s+", "", body.query)
    brand = "MEGA" if M.is_code(q) else "LEGO"
    try:
        if brand == "MEGA":
            num = q.upper()
        else:
            async with S.client() as c:
                num = await S.barcode_to_set(c, q) if S.is_barcode(q) else S.normalise_set_number(q)
    except S.LookupFailed as e:
        raise HTTPException(422, str(e))
    s = shelf.get(num)
    if s and s.get("status") in ("ready", "downloading"):
        if body.owners:
            s["owners"] = _owners(sorted(set(s.get("owners", [])) | set(body.owners)))
            shelf.put(s)
        return {"already": True, "set": public(s)}
    s = s or {"number": num, "name": body.name.strip(), "added": int(time.time()), "owners": _owners(body.owners),
              "brand": brand, "source": "mattel.com" if brand == "MEGA" else "lego.com", "booklets": []}
    s.update({"status": "downloading", "error": None})
    shelf.put(s)
    start_fetch(num)
    return {"already": False, "set": public(s)}


@app.post("/api/sets/{num}/retry", dependencies=[Depends(A.require_admin)])
async def retry(num: str):
    s = shelf.get(num)
    if not s:
        raise HTTPException(404, f"Set {num} isn't on the shelf")
    s.update({"status": "downloading", "error": None})
    shelf.put(s)
    start_fetch(num)
    return public(s)


@app.put("/api/sets/{num}/owners", dependencies=[Depends(A.require_admin)])
async def set_owners(num: str, body: Owners):
    s = shelf.get(num)
    if not s:
        raise HTTPException(404, f"Set {num} isn't on the shelf")
    s["owners"] = _owners(body.owners)
    return public(shelf.put(s))


@app.put("/api/sets/{num}/name", dependencies=[Depends(A.require_admin)])
async def rename(num: str, body: Rename):
    s = shelf.get(num)
    if not s:
        raise HTTPException(404, f"Set {num} isn't on the shelf")
    if not body.name.strip():
        raise HTTPException(422, "A set needs a name")
    s["name"] = body.name.strip()[:120]
    return public(shelf.put(s))


@app.delete("/api/sets/{num}", dependencies=[Depends(A.require_admin)])
async def remove(num: str):
    if not shelf.delete(num):
        raise HTTPException(404, f"Set {num} isn't on the shelf")
    return {"removed": num}


@app.post("/api/sets/{num}/upload", dependencies=[Depends(A.require_admin)])
async def upload(num: str, file: UploadFile, name: str = Form(""), owners: str = Form("")):
    """The fallback for sets LEGO doesn't host: attach your own PDF."""
    try:
        num = num.upper() if M.is_code(num) else S.normalise_set_number(num)
    except S.LookupFailed as e:
        raise HTTPException(422, str(e))
    head = await file.read(5)
    if head != b"%PDF-":
        raise HTTPException(422, "That file isn't a PDF")
    s = shelf.get(num) or {"number": num, "name": name.strip() or f"Set {num}", "added": int(time.time()),
                           "owners": _owners(owners.split(",")), "source": "upload", "booklets": [],
                           "brand": "MEGA" if M.is_code(num) else "LEGO"}
    if name.strip():
        s["name"] = name.strip()
    folder = shelf.folder(num)
    folder.mkdir(exist_ok=True)
    n = len([b for b in s["booklets"] if not b.get("info")]) + 1
    dest = folder / f"{num}-upload{n}.pdf"
    with open(dest, "wb") as f:
        f.write(head)
        while chunk := await file.read(1 << 16):
            f.write(chunk)
    s["booklets"].append({"file": dest.name, "label": f"Uploaded {n}" if n > 1 else "Instructions",
                          "size": dest.stat().st_size, "info": False})
    s.update({"status": "ready", "error": None})
    return public(shelf.put(s))
