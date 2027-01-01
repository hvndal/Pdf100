"""Chooses the app screens for the store pictures from the photos the workflow "Store screens" took.
usage: python3 pick.py <folder with the unpacked store-screens-* folders>     writes ./screens/*.webp, without loss"""
import glob, json, os, sys
from PIL import Image
here = os.path.dirname(os.path.abspath(__file__)); shots = {}
for m in glob.glob(sys.argv[1] + "/*/manifest.json"):
    for t in json.load(open(m)):
        for a in t.get("attachments", []):
            if a["exportedFileName"].endswith(".png"): shots[a["suggestedHumanReadableName"].rsplit("_0_", 1)[0]] = os.path.join(os.path.dirname(m), a["exportedFileName"])
# Picture name: photo name. Where a tool was photographed in several states this is the one that shows most.
pick = {n: n for n in "home tools files sign edit merge pages split form password text jpg ebook heic highlight watermark crop booklet".split()}
pick |= {"clean": "clean c", "redact": "redact c", "compress": "compress b", "photos": "photos c", "word": "word c", "docx": "docx c", "cv": "cv c", "unlock": "unlock b", "excel": "excel c", "slides": "slides c", "compare": "compare b", "repair": "repair c", "markdown": "markdown c", "email": "email c"}
os.makedirs(here + "/screens", exist_ok=True); gone = []
for name, photo in pick.items():
    if photo not in shots: gone.append(f"{name} ({photo})"); continue
    im = Image.open(shots[photo]).convert("RGB"); assert im.size == (1320, 2868), (photo, im.size); im.save(f"{here}/screens/{name}.webp", lossless=True, method=6)
print(len(pick) - len(gone), "screens", *(["missing:", *gone] if gone else []), sum(os.path.getsize(f) for f in glob.glob(here + "/screens/*")) // 1000, "KB")
