"""Turns store/listing, store/pages and the finished pictures into folders ready for App Store Connect, plus one spreadsheet.
usage: python3 pack.py <folder with pictures from art/render.mjs> <output folder> [--full-pages en-US,en-GB]
  metadata/<locale>/*.txt and screenshots/<locale>/   the layout fastlane deliver reads
  custom-pages/<nn id>/<locale>/                      promo text, search words and the opening picture of each custom page
--full-pages also copies the nine pictures that follow it, for the named locales. The order for all others is in the spreadsheet."""
import glob, json, os, shutil, sys
from openpyxl import Workbook
from openpyxl.styles import Alignment, Font, PatternFill
from openpyxl.utils import get_column_letter

full = sys.argv[sys.argv.index("--full-pages") + 1].split(",") if "--full-pages" in sys.argv else []
pictures, out = sys.argv[1], sys.argv[2]
here = os.path.dirname(os.path.abspath(__file__))
L = {}
for f in sorted(glob.glob(here + "/listing/*.json")): L.update(json.load(open(f, encoding="utf-8")))
pages = json.load(open(here + "/pages/pages.json", encoding="utf-8"))
if isinstance(pages, dict): pages = pages["pages"]

def text(path, s):
    os.makedirs(os.path.dirname(path), exist_ok=True); open(path, "w", encoding="utf-8").write(s)
def copy(name, path):
    src = f"{pictures}/{name}"
    if os.path.exists(src): os.makedirs(os.path.dirname(path), exist_ok=True); shutil.copy(src, path)
    else: missing.append(name)
def file_of(locale, key): return f"{locale}/pages/{key[5:]}.jpg" if key.startswith("page:") else f"{locale}/{int(key):02}.jpg"

missing = []
for l, m in L.items():
    for field, name in [("name", "name"), ("subtitle", "subtitle"), ("keywords", "keywords"), ("promo", "promotional_text"), ("description", "description")]: text(f"{out}/metadata/{l}/{name}.txt", m[field])
    for n in range(1, 11): copy(file_of(l, str(n)), f"{out}/screenshots/{l}/{n:02}.jpg")
    copy(f"{l}/search.jpg", f"{out}/search-and-header/{l}-search.jpg"); copy(f"{l}/header.png", f"{out}/search-and-header/{l}-header.png")
    for i, p in enumerate(pages):
        if p["id"] not in m.get("pages", {}): continue
        folder, words = f"{out}/custom-pages/{i + 1:02} {p['id']}/{l}", m["page_keywords"].get(p["id"], [])
        text(f"{folder}/promotional_text.txt", m["pages"][p["id"]][2])
        if words: text(f"{folder}/search_words.txt", ",".join(words))
        for n, key in enumerate(p["pictures"] if l in full else p["pictures"][:1]): copy(file_of(l, key), f"{folder}/{n + 1:02}.jpg")

book, bold, fill, wrap = Workbook(), Font(bold=True, color="FFFFFF"), PatternFill("solid", fgColor="C2183C"), Alignment(wrap_text=True, vertical="top")
def sheet(title, head, rows, widths):
    s = book.create_sheet(title); s.append(head)
    for r in rows: s.append(r)
    for c in s[1]: c.font, c.fill = bold, fill
    for i, w in enumerate(widths): s.column_dimensions[get_column_letter(i + 1)].width = w
    for row in s.iter_rows():
        for c in row: c.alignment = wrap
    s.freeze_panes = "B2"
sheet("Listing", ["Language", "Name", "Letters", "Subtitle", "Letters", "Search words", "Letters", "Bytes", "Line above the description", "Description"],
      [[l, m["name"], len(m["name"]), m["subtitle"], len(m["subtitle"]), m["keywords"], len(m["keywords"]), len(m["keywords"].encode()), m["promo"], m["description"]] for l, m in L.items()], [10, 30, 8, 32, 8, 50, 8, 8, 50, 90])
sheet("Why these words", ["Language", "Why, and how sure", "Search picture", "Header picture"], [[l, m.get("why", "") if isinstance(m.get("why", ""), str) else json.dumps(m["why"], ensure_ascii=False), m["search"], m["header"]] for l, m in L.items()], [10, 110, 34, 34])
sheet("Pictures", ["Language"] + [f"Picture {n}" for n in range(1, 11)], [[l] + ["\n".join(x for x in m["shots"][str(n)] if x) for n in range(1, 11)] for l, m in L.items()], [10] + [30] * 10)
sheet("Custom pages", ["Page", "For whom", "Opens in the app", "Picture order"] + list(L), [[p["id"], p["who"], p["link"], ", ".join(p["pictures"])] + ["\n".join([*m["pages"][p["id"]][:2], "", m["pages"][p["id"]][2], "", "Search words: " + (", ".join(m["page_keywords"].get(p["id"], [])) or "none, use the link")]) if p["id"] in m.get("pages", {}) else "" for m in L.values()] for p in pages], [12, 30, 26, 44] + [44] * len(L))
book.remove(book.worksheets[0]); os.makedirs(out, exist_ok=True); book.save(f"{out}/PDF 100 store texts.xlsx")
print(f"{len(L)} languages, {len(pages)} custom pages, {len(missing)} pictures missing"); print(*missing[:10], sep="\n")
