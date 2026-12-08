# BRICK Shelf

A self-hosted shelf for every LEGO® and MEGA building-instruction manual your household owns.
Type a set number, a MEGA product code, a name, or scan the box barcode; the shelf pulls every
booklet PDF and the box art and keeps them on your own server. Kids browse and read; grown-ups
add and organise behind a PIN. Includes a native iPad/iPhone app.

> Not affiliated with or endorsed by the LEGO Group or Mattel. Manuals are fetched from the
> publishers' own public instruction pages for sets you own.

## Requirements

- Python 3.11+ with `fastapi`, `uvicorn`, `jinja2`, `httpx`, `python-multipart`
  (on Debian/Ubuntu: `apt install python3-fastapi python3-uvicorn python3-jinja2 python3-httpx python3-multipart`)
- `poppler-utils` (`pdftoppm`), used to render a cover for MEGA manuals that have no picture
- A folder for the data (a few GB for a large collection)

## Quick start

```sh
sudo mkdir -p /opt/legoshelf /srv/lego
sudo cp -r legoshelf tests deploy /opt/legoshelf/

# admin PIN hash + signing secret (keep this file private, mode 600)
cd /opt/legoshelf && python3 -c "from legoshelf.admin import hash_pin; print(hash_pin('1234'))"   # use your own PIN
sudo mkdir -p /etc/legoshelf && sudo install -m 600 /dev/null /etc/legoshelf/env
sudo tee /etc/legoshelf/env >/dev/null <<EOF
LEGOSHELF_SECRET=$(python3 -c 'import secrets; print(secrets.token_hex(32))')
LEGOSHELF_ADMIN_PIN_HASH=<output of the hash_pin command above>
LEGOSHELF_OWNERS=Alex,Sam,Grandpa   # optional: starting builders; manage them later in the app
EOF

sudo cp deploy/legoshelf.service /etc/systemd/system/   # edit paths/user/proxy IP first
sudo systemctl enable --now legoshelf
```

Then open `http://<server>:8080`. Run it behind a reverse proxy for HTTPS, and set
`--forwarded-allow-ips` in the unit file to that proxy's address.

| Setting | Meaning |
|---|---|
| `LEGOSHELF_DATA` | where manuals live (default `/srv/lego`) |
| `LEGOSHELF_SECRET` | signs admin tokens; changing it signs every device out |
| `LEGOSHELF_ADMIN_PIN_HASH` | PBKDF2 hash of the admin PIN (`legoshelf.admin.hash_pin`) |
| `LEGOSHELF_OWNERS` | starting builder names for a fresh install (default `Builder 1,Builder 2`). After that, builders are managed in the app and saved in `owners.json` in the data folder |

**Builders** (the people whose sets and bookmarks the shelf tracks) are managed by a grown-up: on the website, unlock with the PIN and tap **Builders**; in the app, it's in the grown-ups menu. Renaming someone re-tags all their sets; removing someone leaves their sets on the shelf, untagged.

**Keep it on your LAN** (or behind your proxy's access control). Browsing and reading need no PIN.

## How it works

- **LEGO manuals:** `https://www.lego.com/en-us/service/building-instructions/<num>` embeds a
  Next.js `__NEXT_DATA__` block. The `CS_BuildingInstructionsForSet` object in it has name,
  year, theme, pieces, age, box image and every booklet (sequence, cover, PDF URL, size).
  Status `"Not Found"` means LEGO has nothing online (pre-~2000 sets), so the card offers *Upload a PDF*.
- **Barcodes:** Brickset's site search (`/sets?query=<UPC or EAN>`) resolves either box barcode;
  UPCitemdb's free trial endpoint is the UPC-only fallback. No API key needed.
- **Name search:** Brickset matches words loosely, so results are fetched one page at a time and
  cached. Search too quickly and Brickset will rate-limit you for a few minutes.
- **MEGA (Mattel):** codes are 3 letters + 2 digits (on the box and manual). Mattel's
  instruction blog is crawled weekly into `mega-catalog.json`; older MEGA Construx manuals come from
  `service.mattel.com/instruction_sheets/<CODE>.pdf`. MEGA barcodes resolve to a name but not a code.
- **Storage is the filesystem — no database.** `sets/<num>/set.json` + `box.png` +
  `<num>-<b>of<n>.pdf` (+ `.png` cover). Writes are temp-file + rename. Remove moves the set to
  `trash/`, never deletes.

## Admin vs view-only

Everyone can browse, filter, search the shelf and read manuals. Adding, searching Brickset,
re-tagging, uploading and removing need the **admin PIN**. `POST /api/admin/unlock {pin}` returns a
1-year HMAC token (also set as the `ls_admin` cookie); the app sends it as `Authorization: Bearer`.
5 wrong PINs in 15 minutes lock the PIN for 15 minutes.

## API — 🔒 = admin token required

| | |
|---|---|
| `GET /api/sets` | `{owners, sets:[…]}`; each set has `image`, `booklets[].pdf/.cover/.label/.info` as site-relative URLs |
| `GET /api/sets/<num>` | one set |
| `GET /api/search?q=` 🔒 | find sets by name via Brickset (ranked locally; cached 1 h); 503 when Brickset rate-limits |
| `GET /api/me` · `POST /api/admin/unlock` · `POST /api/admin/lock` | admin state / PIN → token / sign out |
| `POST /api/sets` `{query, owners}` 🔒 | set number or 12/13-digit barcode; downloads in the background |
| `POST /api/sets/<num>/retry` 🔒 | retry a failed fetch |
| `PUT /api/sets/<num>/owners` `{owners}` 🔒 | owners must be current builders |
| `GET /api/owners` | the builders |
| `POST /api/owners` `{name}` 🔒 | add a builder (unique, ≤ 24 characters, no commas or slashes) |
| `PUT /api/owners/<name>` `{name}` 🔒 | rename a builder and re-tag their sets |
| `DELETE /api/owners/<name>` 🔒 | remove a builder; their sets are untagged, not removed |
| `POST /api/sets/<num>/upload` 🔒 | multipart `file` (+ `name`, `owners`) for sets the publisher doesn't host |
| `DELETE /api/sets/<num>` 🔒 | moves to trash |
| `/files/<num>/<file>` | the PDFs and images; HTTP Range works (206), which PDF readers need |

## iPad / iPhone app (`ios/`)

Native SwiftUI app that reads the API above.

- **Who's building?** Owner chips filter the shelf and pick whose page bookmarks the reader uses,
  so two builders can be midway through the same manual. Bookmarks are per device.
- **Reader:** PDFKit, one page per screen, swipe or big arrows, page slider.
- **Offline:** box art, covers and each opened manual are cached; a grown-ups option saves every manual.
- **Grown-ups:** the same admin PIN (token kept in the keychain). Add by number, MEGA code, barcode
  or name, including a camera barcode/set-number scanner; tag owners, rename, retry, remove.
  **Builders** in the grown-ups menu adds, renames or removes builders; a rename carries that
  builder's bookmarks on the device across.

To build it: open `ios/BrickShelf.xcodeproj`, set **your own** bundle identifier and signing team,
and change `API.base` in `ios/BrickShelf/Model/API.swift` to your server's URL. App icon:
`swift ios/scripts/make_icon.swift <out.png>`.

## Tests

`python3 tests/test_logic.py` (needs the Python packages above).

## Licence

MIT; see `LICENSE`. The bundled fonts (Fredoka, Nunito Sans) are under the SIL Open Font Licence (`ios/BrickShelf/Fonts/OFL-*.txt`).
LEGO® and MEGA are trademarks of their owners; theme logos are included for identification only.

## Backups

Everything fetched from lego.com / Mattel can be re-downloaded (each `set.json` keeps its source
URLs). Only uploaded PDFs (`*-upload*.pdf`) are irreplaceable, so back up the data folder if you
upload your own scans.
