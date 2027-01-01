"""Makes the preview page. usage: python3 build.py <folder with pictures from art/render.mjs> <output folder>"""
import glob, json, os, sys
from concurrent.futures import ProcessPoolExecutor
from PIL import Image
src, out = sys.argv[1], sys.argv[2]; here = os.path.dirname(os.path.abspath(__file__)); os.makedirs(out + "/img", exist_ok=True)
NAMES = dict(zip("en-US en-GB en-CA en-AU ar-SA bn-BD ca zh-Hans zh-Hant hr cs da nl-NL fi fr-FR fr-CA de-DE el gu-IN he hi hu id it ja kn-IN ko ms ml-IN mr-IN no or-IN pl pt-BR pt-PT pa-IN ro ru sk sl-SI es-MX es-ES sv ta-IN te-IN th tr uk ur-PK vi".split(),
  "English (US);English (UK);English (Canada);English (Australia);Arabic;Bangla;Catalan;Chinese (Simplified);Chinese (Traditional);Croatian;Czech;Danish;Dutch;Finnish;French;French (Canada);German;Greek;Gujarati;Hebrew;Hindi;Hungarian;Indonesian;Italian;Japanese;Kannada;Korean;Malay;Malayalam;Marathi;Norwegian;Odia;Polish;Portuguese (Brazil);Portuguese (Portugal);Punjabi;Romanian;Russian;Slovak;Slovenian;Spanish (Mexico);Spanish (Spain);Swedish;Tamil;Telugu;Thai;Turkish;Ukrainian;Urdu;Vietnamese".split(";")))
L = {}
for f in glob.glob(here + "/../listing/*.json"): L.update(json.load(open(f, encoding="utf-8")))
pages = json.load(open(here + "/../pages/pages.json", encoding="utf-8")); pages = pages["pages"] if isinstance(pages, dict) else pages
def sheet(files, w, h, cols, path):
    s = Image.new("RGB", (w * cols, h * -(-len(files) // cols)), "#ddd")
    for i, f in enumerate(files):
        if os.path.exists(f): s.paste(Image.open(f).convert("RGB").resize((w, h), Image.LANCZOS), (i % cols * w, i // cols * h))
    s.save(path, quality=80, optimize=True, progressive=True)
def one(l):
    sheet([f"{src}/{l}/{n:02}.jpg" for n in range(1, 11)], 360, 782, 10, f"{out}/img/{l}-main.jpg")
    sheet([f"{src}/{l}/pages/{p['id']}.jpg" for p in pages], 300, 652, 10, f"{out}/img/{l}-pages.jpg")
    for n, e, size in [("search", "jpg", (960, 640)), ("header", "png", (1280, 549))]: sheet([f"{src}/{l}/{n}.{e}"], *size, 1, f"{out}/img/{l}-{n}.jpg")
if __name__ == "__main__":
    have = [l for l in NAMES if l in L and os.path.exists(f"{src}/{l}/01.jpg")]
    with ProcessPoolExecutor() as p: list(p.map(one, have))
    note = lambda l: "" if l.startswith("en") else "Written for this country, but no native speaker has read it yet. The app itself speaks English."
    rows = [dict(code=l, label=NAMES[l], rtl=l in ("ar-SA", "he", "ur-PK"), note=note(l), why=L[l]["why"] if isinstance(L[l].get("why"), str) else "", pages=L[l].get("pages", {}), page_keywords=L[l].get("page_keywords", {}), **{k: L[l][k] for k in ("name", "subtitle", "keywords", "promo", "description", "shots")}) for l in have]
    json.dump(dict(languages=rows, pages=[{k: p[k] for k in ("id", "who", "link", "pictures")} for p in pages]), open(out + "/listing.json", "w", encoding="utf-8"), ensure_ascii=False, separators=(",", ":"))
    icon = open(here + "/../../brand/pdf100-logo.svg", encoding="utf-8").read(); icon = icon[icon.index("<svg"):].replace("<svg", "<svg aria-hidden=true", 1)
    open(out + "/index.html", "w", encoding="utf-8").write(open(here + "/index.html", encoding="utf-8").read().replace("<!--icon-->", icon))
    print(len(have), "languages", sum(os.path.getsize(f) for f in glob.glob(out + "/**", recursive=True) if os.path.isfile(f)) // 1000, "KB")
