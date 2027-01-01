"""Makes the samples that aren't printed from HTML: scans, a form, Office files, photos. Everything in them is made up.
python3 formats.py <folder with the output of documents.mjs> <output folder>"""
import io, os, random, shutil, subprocess, sys, zipfile
import pikepdf
from PIL import Image, ImageDraw, ImageFilter, ImageChops
import numpy as np
import pillow_heif
src, out = sys.argv[1:3]; os.makedirs(out, exist_ok=True); P = lambda n: os.path.join(out, n)
random.seed(4); np.random.seed(4); pillow_heif.register_heif_opener()
for n in ["Lease agreement", "Lease agreement, new version", "Invoice 2048", "The Quiet City", "Kitchen quote", "Contact list", "Lemon cake"]: shutil.copy(f"{src}/{n}.pdf", P(n + ".pdf"))

def raster(name, dpi=170):
    subprocess.run(["pdftoppm", "-r", str(dpi), "-png", f"{src}/{name}.pdf", "/tmp/r_" + name.replace(" ", "")], check=True)
    d = [f for f in sorted(os.listdir("/tmp")) if f.startswith("r_" + name.replace(" ", ""))]
    return [Image.open("/tmp/" + f).convert("RGB") for f in d]
def paper(im, tilt=0.0, shade=.28, grain=5):
    """A page as a scanner or a phone sees it: tilted, yellowish, darker towards one side."""
    im = im.rotate(tilt, Image.BICUBIC, fillcolor=(250, 248, 244)); a = np.asarray(im).astype(float); h, w = a.shape[:2]
    y, x = np.mgrid[0:h, 0:w]; light = 1 - shade * np.clip((x / w) * .7 + (y / h) * .5 - .25, 0, 1)
    a = a * light[..., None] * np.array([1, .975, .92]) + np.random.normal(0, grain, a.shape)
    return Image.fromarray(np.clip(a, 0, 255).astype("uint8")).filter(ImageFilter.GaussianBlur(.6))
def scan(images, name, rotate=None, dpi=170):
    images[0].save(P(name), save_all=True, append_images=images[1:], resolution=dpi, quality=82)
letter, lease, city = raster("Letter from Ada")[0], raster("Lease agreement"), raster("The Quiet City", 120)
scan([paper(letter, 2.4)], "Old letter scan.pdf")
scan([paper(lease[0]), paper(lease[1], .6).rotate(90, expand=True), paper(lease[2]).rotate(180)], "Sideways scan.pdf")
blank = Image.new("RGB", lease[0].size, "white")
scan([paper(lease[0], .4), paper(blank, 0, .1), paper(letter, -.5), paper(blank, 0, .1), paper(raster("Invoice 2048")[0], .3)], "Mixed stack scan.pdf")
def spread(a, b):
    s = Image.new("RGB", (a.width * 2, a.height), "white"); s.paste(a, (0, 0)); s.paste(b, (a.width, 0)); s = paper(s, .3, .12)
    d = ImageDraw.Draw(s, "RGBA"); [d.line([(a.width + k, 0), (a.width + k, a.height)], fill=(60, 45, 30, max(0, 70 - abs(k) * 5))) for k in range(-14, 15)]; return s
scan([spread(city[1], city[2]), spread(city[3], city[4])], "Book spreads scan.pdf", dpi=120)
scan([paper(p, .3) for p in lease[::2]], "Fronts.pdf"); scan([paper(lease[1], -.3)], "Backs.pdf")

with pikepdf.open(f"{src}/Kitchen quote.pdf") as d: d.save(P("Locked payslip.pdf"), encryption=pikepdf.Encryption(user="harbor27", owner="harbor27", R=6))
data = open(f"{src}/Invoice 2048.pdf", "rb").read(); cut = data[:int(len(data) * .93)].replace(b"startxref", b"startxxxx"); open(P("Damaged invoice.pdf"), "wb").write(cut)
with pikepdf.open(f"{src}/The Quiet City.pdf") as d:  # blank pages between the chapters
    for at in (7, 3): d.add_blank_page(page_size=(612, 792)); d.pages.insert(at, d.pages[-1]); del d.pages[-1]
    d.docinfo["/Author"] = "Ines Calder"; d.docinfo["/Producer"] = "Draft 7, office laptop"; d.save(P("Draft with blank pages.pdf"))

from reportlab.pdfgen import canvas
from reportlab.lib.colors import HexColor
c = canvas.Canvas(P("Membership form.pdf"), pagesize=(612, 792)); ink, soft = HexColor("#1d1c1f"), HexColor("#dedbd6")
c.setFillColor(ink); c.setFont("Times-Bold", 30); c.drawString(72, 690, "Join the garden club"); c.setFont("Helvetica", 10); c.drawString(72, 668, "Fill in the boxes and bring the page to our next meeting.")
f = c.acroForm
for i, (n, l) in enumerate([("Name", "Full name"), ("Street", "Street and number"), ("City", "City and ZIP code"), ("Email", "Email")]):
    y = 612 - i * 58; c.setFillColor(ink); c.setFont("Helvetica-Bold", 10); c.drawString(72, y + 28, l)
    f.textfield(name=n, tooltip=l, x=72, y=y - 4, width=468, height=26, borderWidth=.6, borderColor=soft, fillColor=HexColor("#fbfaf8"), textColor=ink, fontName="Helvetica", fontSize=12, forceBorder=True)
c.setFont("Helvetica-Bold", 10); c.drawString(72, 384, "I'd like to help with")
for i, n in enumerate(["Seeds", "Compost", "Summer party"]): f.checkbox(name=n, tooltip=n, x=72, y=354 - i * 26, size=16, borderColor=soft, fillColor=HexColor("#fbfaf8"), borderWidth=.6); c.setFont("Helvetica", 11); c.drawString(98, 358 - i * 26, n)
c.save()
c = canvas.Canvas(P("Paper form.pdf"), pagesize=(612, 792)); c.setFont("Times-Bold", 28); c.drawString(72, 690, "Tool lending slip"); c.setFont("Helvetica", 11)
for i, l in enumerate(["Name", "Tool", "Borrowed on", "Back by"]): c.drawString(72, 630 - i * 44, l); c.line(160, 626 - i * 44, 540, 626 - i * 44)
for i, l in enumerate(["Clean", "Sharpened"]): c.rect(72, 430 - i * 28, 13, 13); c.drawString(94, 432 - i * 28, l)
c.save()

# Office files. LibreOffice also turns them into the older kinds.
import docx, openpyxl, pptx, datetime
from docx.shared import Pt
from pptx.util import Inches, Pt as PPt
d = docx.Document(); d.add_heading("Trip to the coast", 0); d.add_paragraph("Four days, two trains and one very small boat."); d.add_heading("Before we go", 1)
for t in ["Book the ferry before Friday", "Ask Theo about the tent", "Pack the good thermos"]: d.add_paragraph(t, style="List Bullet")
d.add_heading("Costs", 1); t = d.add_table(rows=1, cols=3); t.style = "Light Grid Accent 1"
for i, h in enumerate(["What", "People", "Price"]): t.rows[0].cells[i].text = h
for r in [("Train", "3", "$126"), ("Ferry", "3", "$54"), ("Two nights", "3", "$310")]:
    cells = t.add_row().cells; [setattr(cells[i], "text", v) for i, v in enumerate(r)]
p = d.add_paragraph("\nThe ferry leaves at "); p.add_run("7:40").bold = True; p.add_run(" and does not wait. Café Größe, Ærø, naïve façade: "); p.add_run("accents should survive.").italic = True; d.save(P("Trip plan.docx"))
w = openpyxl.Workbook(); s = w.active; s.title = "Budget"; s.append(["Month", "Rent", "Food", "Travel", "Total"])
for i, m in enumerate(["January", "February", "March", "April", "May", "June"]): s.append([m, 1850, 420 + i * 13, 90 + i * 40, f"=SUM(B{i+2}:D{i+2})"])
for c1 in s[1]: c1.font = openpyxl.styles.Font(bold=True)
for r in s.iter_rows(min_row=2, min_col=2, max_col=5):
    for c1 in r: c1.number_format = '"$"#,##0'
s["G1"] = "Updated"; s["G2"] = datetime.date(2027, 3, 14); s["G2"].number_format = "d mmm yyyy"; s.column_dimensions["G"].width = 14; w.create_sheet("Notes")["A1"] = "Rent goes up in March."; w.save(P("Budget.xlsx"))
q = pptx.Presentation(); q.slide_width, q.slide_height = Inches(13.33), Inches(7.5)
for title, lines in [("The Quiet City", ["A year of listening to one valley"]), ("What we did", ["Walked four kilometers every week", "Measured 212 mornings", "Asked 60 neighbors"]), ("What changed", ["Vans start two hours later", "People sleep forty minutes longer"])]:
    sl = q.slides.add_slide(q.slide_layouts[1]); sl.shapes.title.text = title; tf = sl.placeholders[1].text_frame; tf.text = lines[0]
    for l in lines[1:]: tf.add_paragraph().text = l
q.save(P("Talk.pptx"))
def soffice(name, ext): subprocess.run(["soffice", "--headless", "--convert-to", ext, "--outdir", out, P(name)], check=True, capture_output=True)
for n, e in [("Trip plan.docx", "doc"), ("Trip plan.docx", "odt"), ("Trip plan.docx", "rtf"), ("Budget.xlsx", "xls"), ("Budget.xlsx", "ods"), ("Talk.pptx", "ppt"), ("Talk.pptx", "odp"), ("Trip plan.docx", "epub")]: soffice(n, e)

open(P("Notes.md"), "w").write("# Garden notes\n\nThe **beans** are up. See [the club](https://example.org).\n\n- [x] Sow lettuce\n- [ ] Mend the gate\n\n| Bed | Crop |\n|---|---|\n| 1 | Beans |\n| 2 | Kale |\n\n> Water in the evening.\n\n```\nrain = 12 mm\n```\n")
open(P("Notes.txt"), "w").write("Garden notes\n\nThe beans are up.\n" + "".join(f"Day {i}: {random.randint(0, 14)} mm of rain, wind from the west.\n" for i in range(1, 80)))
open(P("Stock.csv"), "w").write("Seed,Packets,Price\nBeans,14,2.40\nKale,9,1.95\n\"Lettuce, red\",22,1.80\n")
open(P("Web page.html"), "w").write("<!doctype html><html><head><meta charset=utf-8><title>Spring sale</title><style>body{font:18px Georgia;margin:40px;color:#1d1c1f}h1{font-size:42px}.b{background:#f3efe4;padding:20px;border-radius:12px}</style></head><body><h1>Seeds are in</h1><p class=b>Forty kinds of beans, from Friday.</p><p>Open from nine to five.</p></body></html>")
photo = Image.open(f"{src}/photo.png").convert("RGB")
b64 = __import__("base64").encodebytes((lambda b: (photo.resize((400, 300)).save(b, "JPEG"), b.getvalue())[1])(io.BytesIO())).decode()
open(P("Message.eml"), "w").write(f'From: Rosa Whitlock <rosa.whitlock@example.com>\nTo: Theo Marsh <theo@marsh.example>\nSubject: =?utf-8?q?Caf=C3=A9_on_Friday=3F?=\nDate: Fri, 12 Mar 2027 09:14:00 -0800\nMIME-Version: 1.0\nContent-Type: multipart/mixed; boundary="X"\n\n--X\nContent-Type: text/html; charset=utf-8\n\n<p>Hi Theo,</p><p>Shall we meet at <b>nine</b>? The photo shows the house.</p><p>Rosa</p>\n--X\nContent-Type: image/jpeg; name="house.jpg"\nContent-Transfer-Encoding: base64\nContent-Disposition: attachment; filename="house.jpg"\n\n{b64}--X--\n')
exif = Image.Exif(); exif[274] = 6  # Taken sideways, as phones do.
photo.rotate(90, expand=True).save(P("House.jpg"), quality=86, exif=exif); small = photo.resize((800, 600))
small.save(P("House.png")); photo.save(P("House.heic"), quality=70); small.save(P("House.webp"), quality=80); small.save(P("House.tiff"), compression="tiff_lzw", save_all=True, append_images=[small.transpose(Image.FLIP_LEFT_RIGHT)]); small.resize((400, 300)).save(P("House.bmp"))
[small.resize((320, 240)).rotate(i * 3) for i in range(4)][0].save(P("House.gif"), save_all=True, append_images=[small.resize((320, 240)).rotate(i * 3) for i in range(1, 4)], duration=200)
open(P("Logo.svg"), "w").write('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 240 240"><circle cx="120" cy="120" r="104" fill="#3e4a46"/><path d="M72 156V84l48-28 48 28v72" fill="none" stroke="#f3efe4" stroke-width="12"/></svg>')
logo = Image.new("RGBA", (480, 480), (0, 0, 0, 0)); g = ImageDraw.Draw(logo); g.ellipse((16, 16, 464, 464), fill=(62, 74, 70, 255)); g.line([(144, 312), (144, 168), (240, 112), (336, 168), (336, 312)], fill=(243, 239, 228, 255), width=24, joint="curve"); logo.save(P("Logo.png"))
with zipfile.ZipFile(P("Comic.cbz"), "w") as z:
    for i, h in enumerate([(201, 211, 197), (233, 220, 201), (185, 138, 104)], 1):
        im = Image.new("RGB", (700, 1000), h); g = ImageDraw.Draw(im); [g.rounded_rectangle((40, 40 + k * 310, 660, 320 + k * 310), 12, outline=(40, 38, 42), width=6, fill=(255, 255, 255)) for k in range(3)]; g.ellipse((280, 120, 420, 260), fill=h, outline=(40, 38, 42), width=6)
        b = io.BytesIO(); im.save(b, "JPEG"); z.writestr(f"page{i}.jpg", b.getvalue())
subprocess.run(f'openssl req -x509 -newkey rsa:2048 -keyout /tmp/k.pem -out /tmp/c.pem -days 3650 -nodes -subj "/CN=Rosa Whitlock/O=Garden club" 2>/dev/null && openssl pkcs12 -export -inkey /tmp/k.pem -in /tmp/c.pem -out "{P("Rosa.p12")}" -passout pass:garden -name Rosa', shell=True, check=True)
# A CV, more iPhone photos, and a contract with notes on it. Run photos.mjs first.
def para(d, t, size=11, bold=False, color=None, after=4):
    x = d.add_paragraph(); r = x.add_run(t); r.font.size = Pt(size); r.bold = bold; x.paragraph_format.space_after = Pt(after)
    if color: r.font.color.rgb = docx.shared.RGBColor.from_string(color)
d = docx.Document(); s = d.sections[0]; s.left_margin = s.right_margin = docx.shared.Cm(2.2); s.top_margin = docx.shared.Cm(2); d.styles["Normal"].font.name = "Georgia"
para(d, "Ines Calder", 32, True, "1D1C1F", 0); para(d, "Landscape architect", 15, False, "8A4B39", 6); para(d, "Portland, Oregon  |  ines.calder@example.org  |  (503) 555-0118", 10, False, "6F6C72", 16); para(d, "Work", 16, True, "1D1C1F")
for a, b, c1 in [("Senior landscape architect, Fern & Field Studio", "2022 to today", "Led eleven public gardens from first sketch to opening day. The Mill Lane park won the 2025 city prize."), ("Landscape architect, Harbor Row Partners", "2018 to 2022", "Planned schoolyards, courtyards and a riverside path of four kilometers."), ("Junior designer, Juniper Property", "2016 to 2018", "Drew planting plans and looked after two hundred street trees.")]:
    para(d, a, 12, True, None, 0); para(d, b, 10, False, "6F6C72", 2); para(d, c1, 11, False, None, 10)
para(d, "Education", 16, True, "1D1C1F"); para(d, "Master of Landscape Architecture, Cascade University", 12, True, None, 0); para(d, "2014 to 2016", 10, False, "6F6C72", 10); para(d, "Languages", 16, True, "1D1C1F"); para(d, "English, Spanish, and enough Danish to order coffee"); d.save(P("Ines Calder CV.docx"))
if os.path.exists(P("Lake.jpg")):
    for n in ["Lake", "Bridge", "Market"]: Image.open(P(n + ".jpg")).save(P(n + ".heic"), quality=72)
with pikepdf.open(f"{src}/Lease agreement.pdf") as d:
    def note(page, **k):
        p = d.pages[page].obj
        if "/Annots" not in p: p.Annots = pikepdf.Array()
        p.Annots.append(d.make_indirect(pikepdf.Dictionary(Type=pikepdf.Name.Annot, **k)))
    note(0, Subtype=pikepdf.Name.Highlight, Rect=[72, 420, 300, 436], QuadPoints=[72, 436, 300, 436, 72, 420, 300, 420], C=[1, .85, .3], F=4, Contents="Is this the old rent?")
    note(0, Subtype=pikepdf.Name.Text, Rect=[540, 420, 560, 440], C=[1, .85, .3], F=4, Name=pikepdf.Name.Comment, Contents="Ask about the garden")
    d.save(P("Lease with notes.pdf"))
print(sum(os.path.getsize(P(f)) for f in os.listdir(out)) // 1024, "KB in", len(os.listdir(out)), "files")
