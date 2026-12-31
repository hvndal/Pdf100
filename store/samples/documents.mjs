// Prints the sample documents used by the all-tools test and the App Store pictures. Everything in them is made up.
// node documents.mjs <fontsource folder> <output folder>
import { createRequire } from 'module'
import fs from 'fs'
const { chromium } = createRequire(import.meta.url)('playwright')
const [fonts, out] = process.argv.slice(2)
const face = (family, pkg, weight, style = 'normal') => {
  const f = `${fonts}/${pkg}/files/${pkg}-latin-${weight}-${style}.woff2`
  return `@font-face{font-family:"${family}";font-weight:${weight};font-style:${style};src:url(data:font/woff2;base64,${fs.readFileSync(f).toString('base64')})}`
}
const base = `${[400, 600].map(w => face('Serif', 'source-serif-4', w)).join('')}${face('Serif', 'source-serif-4', 400, 'italic')}${face('Display', 'fraunces', 600)}${face('Display', 'fraunces', 400)}${[400, 600].map(w => face('Sans', 'inter', w)).join('')}
@page{size:Letter;margin:0}*{box-sizing:border-box}body{margin:0;font:11pt/1.55 Serif;color:#1d1c1f}
section{width:8.5in;height:11in;padding:.95in 1in;position:relative;break-after:page;overflow:hidden}section:last-child{break-after:auto}
h1{font:600 30pt/1.12 Display;margin:0 0 10pt;letter-spacing:-.01em}h2{font:600 14pt/1.3 Display;margin:18pt 0 4pt}p{margin:0 0 9pt}
.s{font-family:Sans}.m{color:#6d6a70}table{border-collapse:collapse;width:100%;font:10pt/1.5 Sans}td,th{padding:7pt 0;border-bottom:.6pt solid #dedbd6;text-align:left;vertical-align:top}th{font-weight:600}td:last-child,th:last-child{text-align:right}
.foot{position:absolute;bottom:.55in;left:1in;right:1in;font:8.5pt Sans;color:#8b888e;display:flex;justify-content:space-between}`
const page = (body, foot = '') => `<section>${body}${foot ? `<div class="foot">${foot}</div>` : ''}</section>`
const docs = {}

const clause = (n, t, p) => `<h2>${n}. ${t}</h2><p>${p}</p>`
const lease = (rent, extra) => [
  page(`<h1>Residential Lease<br>Agreement</h1><p class="m">Between Juniper Property Co. and Maya Ellison</p><div style="height:14pt"></div>
<table><tr><td>Home</td><td>Apartment 4B, 118 Alder Street</td></tr><tr><td>Starts</td><td>1 March 2027</td></tr><tr><td>Length</td><td>12 months</td></tr><tr><td>Rent</td><td>${rent} a month</td></tr><tr><td>Deposit</td><td>$1,850</td></tr></table>
${clause(1, 'The home', 'The owner lets the home described above to the tenant, with the kitchen, the storage room in the basement and the shared garden. Both sides have walked through the home and agree on its condition as noted in the list on the last page.')}
${clause(2, 'Rent', `Rent of ${rent} is due on the first day of each month by bank transfer. If a payment arrives more than five days late, the owner may add a fee of $25.`)}`, '<span>Lease agreement</span><span>1</span>'),
  page(`${clause(3, 'Deposit', 'The deposit is kept in a separate account. It is returned within 21 days after the tenant moves out, less the cost of any damage beyond normal wear.')}
${clause(4, 'Repairs', 'The owner keeps the building, the heating and the plumbing in working order. The tenant reports problems as soon as they are noticed and looks after small things such as light bulbs and filters.')}
${clause(5, 'Quiet and neighbors', 'Quiet hours are from ten at night to seven in the morning. Music and tools should stay at a level that does not carry into other homes.')}
${clause(6, 'Pets', extra)}
${clause(7, 'Visits', 'The owner gives at least 24 hours of notice before entering the home, except when there is an emergency such as a burst pipe.')}
${clause(8, 'Moving out', 'Either side can end the agreement at the end of the term with 60 days of notice in writing. The tenant leaves the home clean and returns all keys.')}`, '<span>Lease agreement</span><span>2</span>'),
  page(`<h2 style="margin-top:0">9. Signatures</h2><p>By signing, both sides confirm that they have read all pages of this agreement.</p><div style="height:120pt"></div>
<div style="display:flex;gap:40pt" class="s"><div style="flex:1;border-top:1pt solid #1d1c1f;padding-top:6pt;font-size:9.5pt">Maya Ellison, tenant</div><div style="flex:1;border-top:1pt solid #1d1c1f;padding-top:6pt;font-size:9.5pt">For Juniper Property Co.</div></div>
<h2 style="margin-top:40pt">Condition of the home</h2><table><tr><th>Room</th><th>Notes</th></tr><tr><td>Hall</td><td>Two small marks beside the door</td></tr><tr><td>Kitchen</td><td>New counter, oven works</td></tr><tr><td>Living room</td><td>Window handle is loose</td></tr><tr><td>Bedroom</td><td>No remarks</td></tr><tr><td>Bathroom</td><td>One tile is chipped</td></tr></table>`, '<span>Lease agreement</span><span>3</span>')].join('')
docs['Lease agreement'] = lease('$1,850', 'One cat or one small dog is welcome. Any other animal needs a written yes from the owner.')
docs['Lease agreement, new version'] = lease('$1,920', 'Two cats are welcome. Dogs and any other animal need a written yes from the owner.')

docs['Invoice 2048'] = page(`<div style="display:flex;justify-content:space-between;align-items:flex-start"><div style="font:600 20pt Display">Northlight Studio</div><div class="s" style="text-align:right;font-size:9pt;line-height:1.6">27 Harbor Row<br>Portland, OR 97209<br>hello@northlight.example</div></div>
<h1 style="margin-top:64pt;font-size:44pt">Invoice</h1><table style="width:62%"><tr><td>Number</td><td>2048</td></tr><tr><td>Date</td><td>14 March 2027</td></tr><tr><td>For</td><td>Alder & Finch Bakery</td></tr><tr><td>Due</td><td>13 April 2027</td></tr></table><div style="height:30pt"></div>
<table><tr><th>Work</th><th style="text-align:right">Hours</th><th style="text-align:right">Rate</th><th>Amount</th></tr>${[['Shop sign, design and drawings', 14, 85, '1,190.00'], ['Menu boards, three sizes', 9, 85, '765.00'], ['Photos of the shop window', 5, 95, '475.00'], ['Printing and delivery', '', '', '318.50']].map(r => `<tr><td>${r[0]}</td><td style="text-align:right">${r[1]}</td><td style="text-align:right">${r[2]}</td><td>${r[3]}</td></tr>`).join('')}<tr><th style="border:0;padding-top:14pt">Total</th><td style="border:0"></td><td style="border:0"></td><th style="border:0;padding-top:14pt;font-size:14pt">$2,748.50</th></tr></table>
<p style="margin-top:46pt" class="m">Thank you. Please add the invoice number to your payment.</p>`, '<span>Northlight Studio</span><span>Account 4471 0092</span>')

const hills = (a, b, c, sun) => `<svg viewBox="0 0 650 300" style="width:100%;display:block;border-radius:3pt"><rect width="650" height="300" fill="${a}"/><circle cx="${sun}" cy="110" r="46" fill="#fff7e8"/><path d="M0 210C90 150 170 170 250 205S430 150 520 178s100 20 130 12V300H0Z" fill="${b}"/><path d="M0 250c80-34 150-30 240-6s190 10 260-20 110-20 150-8v84H0Z" fill="${c}"/></svg>`
const para = ['A city is loud by habit, not by need. When the river road was closed for a summer, people two streets away slept forty minutes longer, and the bakers noticed first.', 'We walked the same four kilometers every week for a year, with a sound meter in one hand and a notebook in the other. The numbers changed less than we expected. The people changed more.', 'Trees do little against traffic noise, whatever the brochures say. What they do is give the ear something else to hold on to: leaves, birds, a gate that needs oil.', 'The cheapest change was also the best one. Delivery vans moved their first round from five to seven. Nothing was built and nobody was fined.', 'Children draw quiet as blue. Adults, asked the same, mostly draw a door that is shut.']
const chapter = (n, t, img) => page(`<p class="s m" style="font-size:9pt">Chapter ${n}</p><h1>${t}</h1>${img ? `${img}<p class="m" style="font-size:9pt;margin-top:6pt">Figure ${n}. The valley at six in the morning.</p>` : ''}${para.slice(0, img ? 3 : 5).map(p => `<p>${p}</p>`).join('')}<p>${para[n % 5]}</p>`, `<span>The Quiet City</span><span>${n * 2}</span>`) + page(`<h2 style="margin-top:0">What we measured</h2>${para.map(p => `<p>${p}</p>`).join('')}<table><tr><th>Street</th><th>Before</th><th>After</th></tr><tr><td>River Road</td><td>68 dB</td><td>54 dB</td></tr><tr><td>Mill Lane</td><td>61 dB</td><td>57 dB</td></tr><tr><td>Market Square</td><td>72 dB</td><td>66 dB</td></tr></table><p style="margin-top:10pt">${para[(n + 2) % 5]}</p>`, `<span>The Quiet City</span><span>${n * 2 + 1}</span>`)
docs['The Quiet City'] = page(`<div style="height:120pt"></div><h1 style="font-size:58pt">The<br>Quiet<br>City</h1><p class="m" style="font-size:14pt">A year of listening to one valley</p><div style="height:70pt"></div>${hills('#dfe8ea', '#8fa9a5', '#3f5f5b', 480)}`)
  + chapter(1, 'Before the trucks', hills('#f1e3d3', '#c98d6b', '#7d4a3a', 180)) + chapter(2, 'Listening', '') + chapter(3, 'Two hours later', hills('#d9dfee', '#8b95bf', '#3d4679', 420)) + chapter(4, 'What stayed', '')

docs['Kitchen quote'] = page(`<h1>A new kitchen for<br>14 Mill Lane</h1><p class="m">Quote from Cobble & Pine Joinery, valid until 30 June 2027</p><div style="height:10pt"></div><div style="display:flex;gap:10pt">${['#c9d3c5', '#e9dcc9', '#b98a68', '#3e4a46'].map(c => `<div style="flex:1;height:86pt;background:${c};border-radius:3pt"></div>`).join('')}</div>
<table style="margin-top:22pt"><tr><th>Part</th><th style="text-align:right">Price</th></tr>${[['Oak fronts, oiled, 14 doors and 6 drawers', '4,860'], ['Counter in recycled stone, 3.4 m', '2,150'], ['Sink, tap and fitting', '690'], ['Taking out the old kitchen', '480'], ['Fitting, five days', '2,400']].map(r => `<tr><td>${r[0]}</td><td>$${r[1]}</td></tr>`).join('')}<tr><th>Total</th><th>$10,580</th></tr></table><h2>What happens next</h2><p>We measure again before ordering. From then on it takes six weeks until the first day of work.</p>`, '<span>Cobble & Pine Joinery</span><span>1</span>')

docs['Contact list'] = page(`<h1>Garden club<br>contact list</h1><p class="m">Please don't pass this on.</p><table style="margin-top:14pt"><tr><th>Name</th><th>Phone</th><th>Email</th></tr>${[['Rosa Whitlock', '(503) 555-0142', 'rosa.whitlock@example.com'], ['Theo Marsh', '(503) 555-0177', 'theo@marsh.example'], ['Ines Calder', '+1 503 555 0118', 'ines.calder@example.org'], ['Paul Renner', '503-555-0163', 'p.renner@example.net']].map(r => `<tr><td>${r[0]}</td><td>${r[1]}</td><td>${r[2]}</td></tr>`).join('')}</table><p style="margin-top:20pt">The club card ends in 4242 4242 4242 4242 and the spare key is with Rosa. Write to rosa.whitlock@example.com if you lose yours.</p>`)

docs['Lemon cake'] = page(`<h1 style="font-size:46pt">Lemon and<br>thyme cake</h1><svg viewBox="0 0 650 260" style="width:100%;margin:8pt 0 14pt"><rect width="650" height="260" rx="6" fill="#f3efe4"/><ellipse cx="325" cy="196" rx="220" ry="26" fill="#d9d2c2"/><path d="M150 120h350v62c0 20-350 20-350 0Z" fill="#d8a657"/><ellipse cx="325" cy="120" rx="175" ry="34" fill="#f4e3ae"/><path d="M160 118c30 40 60 6 86 22s52 10 78-4 60 26 92 2 50-6 76-20" fill="none" stroke="#fffaf0" stroke-width="12" stroke-linecap="round"/><g fill="none" stroke="#6b7f56" stroke-width="4" stroke-linecap="round"><path d="M300 104c18-8 44-10 62-2M322 98l-6-10M340 96l2-12M354 98l10-8"/></g></svg>
<div style="display:flex;gap:34pt"><div style="flex:1"><h2 style="margin-top:0">You need</h2><p class="s" style="font-size:10pt;line-height:1.9">3 lemons<br>250 g butter, soft<br>250 g sugar<br>4 eggs<br>250 g flour<br>2 tsp baking powder<br>6 sprigs of thyme</p></div><div style="flex:1.5"><h2 style="margin-top:0">Then</h2><p>Heat the oven to 170 °C. Beat butter and sugar until pale, then add the eggs one at a time.</p><p>Fold in flour, zest and the leaves of four sprigs. Bake for 45 minutes.</p><p>Warm the juice with two spoons of sugar and pour it over while the cake is hot.</p></div></div>`)

docs['Letter from Ada'] = page(`<div style="font-size:14pt;line-height:1.7"><p style="text-align:right">Fern Cottage, 9 May 1961</p><p>Dear Henry,</p><p>The roof is mended and the swallows are back under it, so the summer may begin whenever it likes. Thank you for the seeds. The beans are up, and the lupins are thinking about it.</p><p>You asked about the piano. It has not been tuned since the flood, but I play it all the same, mostly on Sundays, when the neighbors are at church and cannot complain.</p><p>Come in June if you can. There is a bed in the back room, and the trout do not know you yet.</p><p>Yours always,<br>Ada</p></div>`)

const browser = await chromium.launch()
const tab = await browser.newPage()
for (const [name, body] of Object.entries(docs)) {
  await tab.setContent(`<!doctype html><html lang="en"><head><title>${name}</title><style>${base}</style></head><body>${body}</body></html>`, { waitUntil: 'load' })
  await tab.evaluate(() => document.fonts.ready)
  await tab.pdf({ path: `${out}/${name}.pdf`, preferCSSPageSize: true, printBackground: true, outline: true, tagged: true })
}
// A drawing that becomes the sample photo.
await tab.setViewportSize({ width: 1600, height: 1200 })
await tab.setContent(`<body style="margin:0;background:#efe9df"><div style="width:1600px;height:1200px;background:radial-gradient(circle at 70% 20%,#fff6e6,#e8d6bd 45%,#b98f6d);position:relative;overflow:hidden"><svg viewBox="0 0 1600 1200" width="1600" height="1200"><defs><filter id="n"><feTurbulence type="fractalNoise" baseFrequency=".8" numOctaves="3"/><feColorMatrix values="0 0 0 0 .3 0 0 0 0 .2 0 0 0 0 .1 0 0 0 .22 0"/></filter></defs><path d="M0 760C260 600 460 700 700 760s520-180 900-60v500H0Z" fill="#8c9b7f"/><path d="M0 930c300-120 560-60 860-20s480-90 740-40v330H0Z" fill="#4f6150"/><path d="M980 900V560l170-110 170 110v340Z" fill="#f6efe2"/><path d="M950 575l200-135 200 135-24 30-176-118-176 118Z" fill="#9c3b34"/><rect x="1100" y="700" width="96" height="200" fill="#5b4334"/><rect x="1020" y="620" width="66" height="70" fill="#8fb0bd"/><rect x="1216" y="620" width="66" height="70" fill="#8fb0bd"/><rect width="1600" height="1200" filter="url(#n)"/></svg></div>`)
await tab.screenshot({ path: `${out}/photo.png` })
await browser.close()
