"""Checks every listing in store/listing: lengths, repeats, forbidden words, missing parts. python3 store/check.py [file ...]"""
import glob, json, os, re, sys, unicodedata as ud
here = os.path.dirname(os.path.abspath(__file__)); files = sys.argv[1:] or sorted(glob.glob(here + "/listing/*.json")); L = {}
for f in files: L.update(json.load(open(f, encoding="utf-8")))
US = ["en-US", "es-MX", "pt-BR", "fr-FR", "ar-SA", "zh-Hans", "zh-Hant", "ko", "ru", "vi"]
STORES = {"US": US, "Canada": ["en-CA", "fr-CA"], "Australia/NZ": ["en-AU", "en-GB"], "Spain": ["es-ES", "ca"]}
PAIRS = [("en-US", "en-GB"), ("en-US", "en-CA"), ("en-GB", "en-AU"), ("en-US", "en-AU"), ("en-CA", "en-GB"), ("es-ES", "es-MX"), ("pt-BR", "pt-PT"), ("fr-FR", "fr-CA"), ("zh-Hans", "zh-Hant"), ("id", "ms"), ("hr", "sl"), ("cs", "sk"), ("hi", "mr")]
BRANDS = "adobe acrobat docusign camscanner foxit wps genius tapscanner pdfgear ilovepdf smallpdf pdf24 pdfelement goodnotes notability canva readdle documents.by".split()
SMALL = set("a an and by for in of on or the to with your de del el en la las los para por con tu y da do dos das com e o os as seu le les des du et pour vos votre un une una um uma i und der die das im in".split())
PAGES = {p["id"] for p in json.load(open(here + "/pages/pages.json", encoding="utf-8"))}
bad = 0
def words(s): return [w for w in re.split(r"[\s,:;.&|/()\-–—!?、，：・]+", re.sub(r"\b[dl]['’]", "", s.casefold())) if w]
def plain(w): return "".join(c for c in ud.normalize("NFD", w) if not ("\u0300" <= c <= "\u036f"))
def stem(w, loc):
    w = plain(w); return w[:-1] if loc[:2] in ("en", "es", "pt", "fr") and len(w) > 4 and w.endswith("s") and not w.endswith("ss") else w
def say(kind, msg):
    global bad; bad += kind == "FIX"; print(f"{kind:5} {msg}")
bags = {}
for loc, m in L.items():
    k = m.get("keywords", ""); print(f"\n{loc}: name {len(m['name'])}/30, subtitle {len(m['subtitle'])}/30, keywords {len(k)}/100 ({len(k.encode())} bytes), promo {len(m['promo'])}/170, description {len(m['description'])}/4000")
    for f, lim in (("name", 30), ("subtitle", 30), ("keywords", 100), ("promo", 170), ("description", 4000)):
        t = m.get(f, "")
        if not t: say("FIX", f"{f} is empty")
        if len(t) > lim: say("FIX", f"{f} is {len(t)}, limit {lim}")
        if f != "description" and re.search(r"[$€£¥₹]|#\s?1|\b(best|free)\b", t, re.I): say("CHECK", f"price or claim wording in {f}")
        for b in BRANDS:
            if b in t.casefold(): say("FIX", f"another company's name in {f}: {b}")
        if ud.normalize("NFC", t) != t: say("FIX", f"{f} isn't in the usual accent form (NFC)")
    if not m["name"].startswith("PDF 100"): say("FIX", "the name must start with PDF 100")
    if len(k) < 90: say("CHECK", f"{100 - len(k)} characters unused in keywords")
    if re.search(r",\s|\s,|,,|^,|,$", k): say("FIX", "stray space or comma in keywords")
    seen = {}
    for f in ("name", "subtitle", "keywords"):
        for w in words(m[f]):
            s = stem(w, loc)
            if s in SMALL: continue
            if s in seen and f == "keywords": say("CHECK", f"'{w}' in {f} may repeat {seen[s]}")
            seen.setdefault(s, f)
    for t in k.split(","):
        if t.casefold() in ("app", "free", "the", "and", "best", "pdf", "100"): say("FIX", f"'{t}' wastes space")
    s = m.get("shots", {})
    if sorted(s, key=int) != [str(i) for i in range(1, 11)]: say("FIX", f"shots are {sorted(s)}")
    for n, pair in s.items():
        if len(pair) != 2 or not pair[0]: say("FIX", f"shot {n} needs a headline and a small line")
        elif len(pair[0]) > 40: say("CHECK", f"headline {n} has {len(pair[0])} characters")
        elif len(pair[1]) > 64: say("CHECK", f"small line {n} has {len(pair[1])} characters")
    if len(m.get("groups", [])) != 8: say("FIX", "there must be 8 group names")
    for f in ("search", "header", "why"):
        if not m.get(f): say("FIX", f"{f} is empty")
    if "100" not in m["subtitle"] + m["shots"]["1"][0]: say("FIX", "100 is missing from the first picture")
    if not loc.startswith("en") and "iPhone" not in m["description"]: say("CHECK", "iPhone isn't mentioned")
    extra = m.get("pages")
    if extra is None: say("CHECK", "no custom pages yet")
    else:
        if set(extra) != PAGES: say("FIX", f"custom pages missing {sorted(PAGES - set(extra))}, unknown {sorted(set(extra) - PAGES)}")
        for i, w in extra.items():
            if len(w) != 3 or not all(w): say("FIX", f"page {i} needs a headline, a small line and a promo text"); continue
            for t, lim, hard, what in ((w[0], 34, 42, "headline"), (w[1], 48, 60, "small line"), (w[2], 170, 170, "promo")):
                if len(t) > lim: say("FIX" if len(t) > hard else "CHECK", f"page {i}: the {what} has {len(t)} characters")
                if ud.normalize("NFC", t) != t: say("FIX", f"page {i} isn't in the usual accent form (NFC)")
        have, used = k.split(","), {}
        for i, ws in m.get("page_keywords", {}).items():
            if i not in PAGES: say("FIX", f"unknown page {i}")
            for w in ws:
                if w not in have: say("FIX", f"page {i}: '{w}' is not in the keyword field")
                if used.setdefault(w, i) != i: say("FIX", f"'{w}' is on both {used[w]} and {i}")
        if len(used) < 6: say("CHECK", f"only {len(used)} keywords have a page of their own")
    bags[loc] = set(seen)
print()
for store, locs in STORES.items():
    have = [l for l in locs if l in bags]
    for i, a in enumerate(have):
        for b in have[i + 1:]:
            both = bags[a] & bags[b] - {"pdf", "100"}
            if both: say("NOTE", f"{store}: {a} and {b} share {sorted(both)}")
for a, b in PAIRS:
    if a in bags and b in bags:
        ka, kb = [{stem(w, x) for w in words(L[x]["keywords"])} for x in (a, b)]; share = len(ka & kb) / max(1, min(len(ka), len(kb)))
        say("CHECK" if share > .55 else "NOTE", f"{a} and {b}: {share:.0%} of the keyword words are the same")
print(f"\n{len(L)} languages, {bad} to fix")
