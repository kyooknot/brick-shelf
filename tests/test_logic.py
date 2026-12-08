"""Run: python3 tests/test_logic.py  (no pytest needed; Debian packages only)."""
import json, sys, tempfile
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from legoshelf import sources as S
from legoshelf.shelf import Builders, Shelf, booklet_filename


def page(entry):
    data = {"props": {"pageProps": {"__APOLLO_STATE__": {"ROOT_QUERY": {"x": entry}}}}}
    return f'<html><script id="__NEXT_DATA__" type="application/json">{json.dumps(data)}</script></html>'


def bi(n, total, info=False):
    return {"__typename": "BuildingInstruction", "isAdditionalInfoBooklet": info,
            "sequence": {"element": str(n), "total": str(total)},
            "pdf": {"pdfUrl": f"https://x/{n}.pdf", "fileSize": "10", "coverImage": {"src": f"https://x/{n}.png"}}}


def test_barcodes_and_set_numbers_are_told_apart():
    assert S.is_barcode("673419412759") and S.is_barcode("5702017880075")
    assert not S.is_barcode("31175") and not S.is_barcode("6200018")
    assert S.normalise_set_number(" 31175-1 ") == "31175"
    try:
        S.normalise_set_number("castle")
    except S.LookupFailed:
        pass
    else:
        raise AssertionError("a word is not a set number")


def test_lego_page_parses_booklets_in_order_and_strips_the_trademark():
    html = page({"__typename": "CS_BuildingInstructionsForSet", "status": "ok", "data": {
        "name": "Unicorn Castle", "setNumber": "31175", "year": "2025", "ageRating": "8+", "setPieceCount": "390",
        "theme": {"themeName": "LEGO® Creator"}, "setImage": {"src": "https://x/box.png"},
        "buildingInstructions": [bi(1, 3), bi(2, 3), bi(3, 3), bi(0, 0, info=True)]}})
    s = S.parse_lego_page(html, "31175")
    assert s["theme"] == "Creator" and s["pieces"] == 390
    assert [b["book"] for b in s["booklets"]] == [1, 2, 3, None]
    assert [booklet_filename("31175", b, i) for i, b in enumerate(s["booklets"], 1)] == \
        ["31175-1of3.pdf", "31175-2of3.pdf", "31175-3of3.pdf", "31175-info4.pdf"]


def test_a_set_lego_doesnt_host_is_none_not_an_error():
    html = page({"__typename": "CS_BuildingInstructionsForSet", "status": "Not Found", "data": {"name": ""}})
    assert S.parse_lego_page(html, "6020") is None


def test_a_changed_page_layout_fails_loudly():
    try:
        S.parse_lego_page("<html>new site</html>", "1")
    except S.LookupFailed:
        return
    raise AssertionError("layout change must raise")


def test_brickset_search_takes_set_numbers_in_page_order_once():
    html = '<a href="/sets/31175-1/Unicorn-Castle"></a><a href="/sets/31175-1/x"></a><a href="/sets/5008-1/y"></a>'
    assert S.parse_brickset_search(html) == ["31175", "5008"]


def test_name_search_puts_the_full_name_match_first():
    card = ("<article class='set'><img src=\"https://images.brickset.com/sets/small/{n}-1.jpg\" title=\"{n}-1: {name}\">"
            "<a href='/sets/theme-{th}'>{th}</a> <a class='year' href='/y'>{y}</a></article>")
    page = "".join(card.format(n=n, name=nm, th="Creator", y=y) for n, nm, y in
                   [("11033", "Creative Fantasy Universe", "2023"), ("31175", "Unicorn &amp; Castle", "2025"),
                    ("31175", "Unicorn &amp; Castle", "2025")])
    rows = S.rank(S.parse_brickset_results(page), "unicorn castle")
    assert [r["number"] for r in rows] == ["31175", "11033"]
    assert rows[0]["name"] == "Unicorn & Castle" and rows[0]["year"] == "2025" and rows[0]["theme"] == "Creator"


def test_admin_pin_buys_a_token_and_wrong_pins_lock_out():
    import os
    from fastapi import HTTPException
    from legoshelf import admin as A
    os.environ["LEGOSHELF_SECRET"] = "x" * 64
    os.environ["LEGOSHELF_ADMIN_PIN_HASH"] = A.hash_pin("482913", rounds=1000)
    A._fails.clear()
    tok = A.check_pin("482913", now=1000.0)
    assert A.token_ok(tok, now=1000.0) and not A.token_ok(tok, now=1000.0 + 366 * 86400)
    assert not A.token_ok(tok.replace("v1.", "v1.9"), now=1000.0) and not A.token_ok("v1.99999999999.abc")
    for i in range(5):
        try:
            A.check_pin("000000", now=2000.0 + i)
        except HTTPException as e:
            assert e.status_code == 401
    try:
        A.check_pin("482913", now=2010.0)  # even the right PIN waits out the lockout
    except HTTPException as e:
        assert e.status_code == 429
    else:
        raise AssertionError("lockout must hold")
    assert A.token_ok(A.check_pin("482913", now=2911.0), now=2911.0)


def test_mega_listing_groups_a_multipack_under_one_code():
    from legoshelf import mega as M
    card = ('<div class="blog__article"><a class="blog__article-image" aria-label="{lab}" href="https://x/{f}.pdf">'
            '<img class="lazyload " src="https://images.mattel.net/image/upload/w_360,f_auto/{f}.jpg"></a></div>')
    page = "".join(card.format(lab=l, f=f) for l, f in
                   [("Eevee - jcr81", "a"), ("Charmander - jcr81", "b"), ("Hoppip -\thhl17", "c"), ("Not a set", "d")])
    rows = M.parse_listing(page, "pokemon")
    assert [r["code"] for r in rows] == ["JCR81", "JCR81", "HHL17"]
    assert rows[2]["name"] == "Hoppip" and rows[0]["theme"] == "Pokémon" and "/w_800," in rows[0]["image"]
    sets = M.group(rows)
    assert sets["JCR81"]["name"] == "Eevee & Charmander" and len(sets["JCR81"]["builds"]) == 2
    assert M.is_code("gky96") and not M.is_code("31175") and not M.is_code("GKY966")


def test_removing_a_set_moves_it_to_the_trash():
    with tempfile.TemporaryDirectory() as d:
        sh = Shelf(Path(d))
        sh.put({"number": "77093", "name": "Ocarina", "added": 1, "booklets": []})
        assert sh.get("77093")["name"] == "Ocarina"
        assert sh.delete("77093") and sh.get("77093") is None
        assert len(list((Path(d) / "trash").iterdir())) == 1


def test_builders_add_rename_remove_and_retag_sets():
    with tempfile.TemporaryDirectory() as d:
        b, sh = Builders(Path(d)), Shelf(Path(d))
        assert b.all() == ["Builder 1", "Builder 2"]          # nothing saved yet: the defaults
        assert b.add("  Alex   Smith ") == ["Builder 1", "Builder 2", "Alex Smith"]
        for bad in ("", "   ", "alex smith", "A,B", "A/B", "everyone", "x" * 25):
            try:
                b.add(bad)
            except ValueError:
                pass
            else:
                raise AssertionError(f"{bad!r} should be refused")
        sh.put({"number": "1", "added": 1, "owners": ["Builder 1", "Alex Smith"]})
        sh.put({"number": "2", "added": 2, "owners": ["Builder 2"]})
        assert b.rename("Alex Smith", "Alex") == ["Builder 1", "Builder 2", "Alex"]
        assert sh.retag("Alex Smith", "Alex") == 1 and sh.get("1")["owners"] == ["Builder 1", "Alex"]
        assert b.rename("Alex", "ALEX")[-1] == "ALEX"         # a case-only rename is allowed
        assert b.remove("Builder 1") == ["Builder 2", "ALEX"]
        assert sh.retag("Builder 1", None) == 1 and sh.get("1")["owners"] == ["Alex"]
        assert sh.get("2")["owners"] == ["Builder 2"]          # untouched
        assert Builders(Path(d)).all() == ["Builder 2", "ALEX"]  # persisted
        for fn, args in ((b.rename, ("Nobody", "X")), (b.remove, ("Nobody",))):
            try:
                fn(*args)
            except KeyError:
                pass
            else:
                raise AssertionError("unknown builder should raise KeyError")


if __name__ == "__main__":
    fails = 0
    for name, fn in sorted(globals().items()):
        if name.startswith("test_"):
            try:
                fn(); print("ok  ", name)
            except Exception as e:  # noqa: BLE001
                fails += 1; print("FAIL", name, repr(e))
    sys.exit(1 if fails else 0)
