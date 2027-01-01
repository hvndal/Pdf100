// Draws the App Store pictures from the real app screens in ./screens and the words in ../listing.
//   npm install && node render.mjs <output folder> [locale ...] [--only 1,2,search,pages,sign] [--draft]
// 1 to 10, `search` and `header` belong to the normal product page. `pages` are the opening pictures of the 30 custom pages in ../pages/pages.json.
// Sizes and safe areas are Apple's, read on 31 December 2026: screenshots 1320 x 2868, search picture 3840 x 2560
// (safe area 2168 x 1030 at 836, 765), page header 3840 x 1646 (safe area 1646 x 661 at 1097, 493, PNG only).
import { chromium } from 'playwright'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { createRequire } from 'node:module'

const here = path.dirname(fileURLToPath(import.meta.url)), need = createRequire(import.meta.url)
const args = process.argv.slice(2), take = n => { const i = args.indexOf(n); return i < 0 ? null : args.splice(i, 2)[1] }
const only = take('--only')?.split(','), screens = path.resolve(take('--screens') ?? here + '/screens'), draft = args.includes('--draft') && args.splice(args.indexOf('--draft'), 1).length > 0
const out = path.resolve(args.shift() ?? 'out'), wanted = args
const book = JSON.parse(fs.readFileSync(here + '/../pages/pages.json', 'utf8')), pages = Array.isArray(book) ? book : book.pages
const listing = Object.assign({}, ...fs.readdirSync(here + '/../listing').filter(f => f.endsWith('.json')).map(f => JSON.parse(fs.readFileSync(`${here}/../listing/${f}`, 'utf8'))))

// Which letters each language needs: [display face, text face, weight, line height, size]
const scripts = {
  hi: ['devanagari', 1.24, .84], 'mr-IN': ['devanagari', 1.24, .84], 'bn-BD': ['bengali', 1.2, .88], 'gu-IN': ['gujarati', 1.22, .86], 'kn-IN': ['kannada', 1.28, .8], 'ml-IN': ['malayalam', 1.22, .74], 'ta-IN': ['tamil', 1.2, .74], 'te-IN': ['telugu', 1.3, .82], 'pa-IN': ['gurmukhi', 1.2, .86], 'or-IN': ['oriya', 1.26, .84],
  'ar-SA': ['naskh', 1.3, .95], 'ur-PK': ['nastaliq', 1.86, .72], he: ['hebrew', 1.12, .92], th: ['thai', 1.3, .84], ja: ['jp', 1.22, .8], ko: ['kr', 1.2, .86], 'zh-Hans': ['sc', 1.2, .92], 'zh-Hant': ['tc', 1.2, .92],
}
const faces = k => k === 'naskh' ? ['noto-naskh-arabic', 'noto-sans-arabic', 'Noto Naskh Arabic', 'Noto Sans Arabic'] : k === 'nastaliq' ? ['noto-nastaliq-urdu', 'noto-nastaliq-urdu', 'Noto Nastaliq Urdu', 'Noto Nastaliq Urdu']
  : (n => [`noto-serif-${k}`, `noto-sans-${k}`, `Noto Serif ${n}`, `Noto Sans ${n}`])(k.length === 2 ? k.toUpperCase() : k[0].toUpperCase() + k.slice(1))
const rtl = l => ['ar-SA', 'he', 'ur-PK'].includes(l)
const css = f => `<link rel=stylesheet href="${pathToFileURL(need.resolve('@fontsource/' + f))}">`
const esc = s => s.replace(/&/g, '&amp;').replace(/</g, '&lt;')
// Where a line may end. Never inside a word with a hyphen (E-Book), never right after the number 100, and in Chinese, which has no spaces, only between words and best after a comma.
const words = new Intl.Segmenter('zh', { granularity: 'word' }), chinese = s => /[\u4e00-\u9fff]/.test(s) && !/[\u3040-\u30ff\uac00-\ud7af]/.test(s)
const lines = s => !chinese(s) ? esc(s).replace(/(^|\s)100 (?=\S)/, '$1100\u00a0').replace(/(\S)-(?=\S)/g, '$1-\u2060')
  : s.split(/(?<=[，,。])/).map(part => `<span style="display:inline-block">${[...words.segment(part)].map(w => (/^[，。、,：！？]/.test(w.segment) ? '' : '<wbr>') + esc(w.segment)).join('').replace(/^<wbr>/, '')}</span>`).join('<wbr>')
const img = n => pathToFileURL([`${screens}/${n.replace(/\.\w+$/, '.webp')}`, `${screens}/${n}`].find(f => fs.existsSync(f)) ?? `${screens}/${n}`)
const phone = (n, style) => `<div class=phone style="${style}"><img src="${img(n)}"></div>`
const icon = fs.readFileSync(here + '/../../brand/pdf100-logo.svg', 'utf8')

function page(loc, body, size, extra = '') {
  const [k, leading, scale] = scripts[loc] ?? [null, 1.04, 1], f = k && faces(k), w = k === 'oriya' || k === 'naskh' || k === 'nastaliq' ? '600' : '600'
  return `<!doctype html><html lang="${loc}" dir="${rtl(loc) ? 'rtl' : 'ltr'}"><meta charset=utf-8>
${css('noto-serif-display/600.css')}${css('noto-serif-display/700.css')}${css('noto-sans/500.css')}${css('noto-sans/600.css')}${f ? css(f[0] + `/${w}.css`) + css(f[1] + '/500.css') : ''}
<style>
*{margin:0;box-sizing:border-box}
:root{--red:#C2183C;--blush:#FCEDF0;--paper:#FBFAF8;--ink:#1B1A1C;--soft:#6F6C72;--line:#E2DDD7;--lead:${leading};--scale:${scale};
 --display:"Noto Serif Display"${f ? `,"${f[2]}"` : ''},serif;--text:"Noto Sans"${f ? `,"${f[3]}"` : ''},sans-serif}
html,body{width:${size[0]}px;height:${size[1]}px;overflow:hidden}
body{position:relative;background:var(--paper);color:var(--ink);font-family:var(--text)}
.head{font-family:var(--display);font-weight:600;line-height:var(--lead);letter-spacing:${k ? '0' : '-.018em'};text-wrap:balance;overflow-wrap:normal;word-break:${loc === 'ko' ? 'keep-all' : loc === 'ja' ? 'auto-phrase' : loc.startsWith('zh') ? 'keep-all' : 'normal'}}
.small{font-weight:500;line-height:1.42;text-wrap:balance;${loc === 'ko' ? 'word-break:keep-all' : loc === 'ja' ? 'word-break:auto-phrase' : loc.startsWith('zh') ? 'word-break:keep-all' : ''}}
.digit{position:absolute;font-family:"Noto Serif Display";font-weight:700;line-height:1;color:var(--red);direction:ltr;white-space:nowrap}
.phone{position:absolute;direction:ltr;background:#101012;border-radius:128px;padding:20px;box-shadow:0 0 0 3px #47474b,0 50px 110px rgba(27,26,28,.24)}
.phone img{display:block;width:100%;border-radius:108px}
.block{position:absolute;inset-inline:96px}
.block .small{margin-top:30px}
</style>${extra}<body>${body}
<script>
// Makes a headline as large as fits its box: no word cut, no more lines or height than allowed.
window.fit=()=>{const g=document.querySelector('[data-sign]');if(g){const c=document.createElement('canvas').getContext('2d');c.font='700 1000px "Noto Serif Display"';const t=c.measureText(g.textContent),w=t.actualBoundingBoxLeft+t.actualBoundingBoxRight,h=t.actualBoundingBoxAscent+t.actualBoundingBoxDescent
  // Scale by what is really drawn, then put the middle of that at the middle of the box 96, 150, 1128 x 770.
  const z=Math.min(1128/w,770/h,2.6);g.style.fontSize=z*1000+'px';const up=z*t.fontBoundingBoxAscent,box=z*(t.fontBoundingBoxAscent+t.fontBoundingBoxDescent),shift=(z*1000-box)/2
  g.style.left=660-z*(t.actualBoundingBoxRight-t.actualBoundingBoxLeft)/2+'px';g.style.top=535-(shift+up-z*(t.actualBoundingBoxAscent-t.actualBoundingBoxDescent)/2)+'px'}
 for(const e of document.querySelectorAll('[data-max]')){const s=parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--scale')),max=+e.dataset.max*s,min=+e.dataset.min*s*.8,h=+e.dataset.height,rows=+(e.dataset.rows||9);let z=max
 const ok=()=>{e.style.fontSize=z+'px';const r=document.createRange();r.selectNodeContents(e);const lines=Math.round(e.offsetHeight/parseFloat(getComputedStyle(e).lineHeight));return e.scrollWidth<=e.clientWidth+1&&e.offsetHeight<=h&&lines<=rows}
 while(!ok()&&z>min)z-=2;if(!ok())document.title+=' OVERFLOW '+e.textContent}}
</script></html>`
}
const head = (t, max, height, rows = 4, style = '', min = 84) => `<div class=head data-max=${max} data-min=${min} data-height=${height} data-rows=${rows} style="${style}">${lines(t)}</div>`
const small = (t, size = 54, style = '') => t ? `<div class=small style="font-size:${size}px;${style}">${lines(t)}</div>` : ''

// 1 to 3 stand side by side in search results and read as a giant 100. Right-to-left stores show the first picture on the right, so there the digits swap.
const trio = (loc, m, n) => {
  const digit = (rtl(loc) ? '001' : '100')[n - 1], shot = ['home.png', 'tools.png', 'files.png'][n - 1], [h, s] = m.shots[n]
  return page(loc, `<div class=digit style="font-size:1820px;top:-${digit === '1' ? 452 : 440}px;left:0;width:1320px;text-align:center">${digit}</div>
<div class=block style="top:1180px;height:640px;display:flex;flex-direction:column;justify-content:center">${head(h, 172, s ? 470 : 590, 3)}${small(s, 52, 'color:var(--soft)')}</div>
${phone(shot, 'width:1060px;left:130px;top:1890px')}`, [1320, 2868])
}
const draw = {
  1: (l, m) => trio(l, m, 1), 2: (l, m) => trio(l, m, 2), 3: (l, m) => trio(l, m, 3),
  // Signing: the signature itself is the picture.
  4: (l, m) => page(l, `<div style="position:absolute;inset:0;background:var(--blush)"></div>
<div class=block style="top:150px">${head(m.shots[4][0], 196, 640, 3)}${small(m.shots[4][1], 56, 'color:#6b4a53')}</div>
${phone('sign.png', 'width:1130px;left:95px;top:980px')}`, [1320, 2868]),
  // A crooked photo and what the app makes of it.
  5: (l, m) => page(l, `<div style="position:absolute;inset:0;background:#E9E3D6"></div>
<img src="${img('letter-before.jpg')}" style="position:absolute;width:1120px;left:-120px;top:1010px;transform:rotate(-9deg);box-shadow:0 30px 80px rgba(60,45,20,.35)">
<div class=block style="top:150px">${head(m.shots[5][0], 190, 640, 3)}${small(m.shots[5][1], 56, 'color:#5d5546')}</div>
${phone('clean.png', 'width:920px;left:450px;top:1380px')}`, [1320, 2868]),
  6: (l, m) => page(l, `${phone('edit.png', 'width:1130px;left:95px;top:-470px')}
<div style="position:absolute;inset-inline:0;top:1960px;bottom:0;background:var(--paper)"></div>
<div class=block style="top:2060px">${head(m.shots[6][0], 186, 560, 3)}${small(m.shots[6][1], 56, 'color:var(--soft)')}</div>`, [1320, 2868]),
  // File kinds need no translation.
  7: (l, m) => page(l, `<div style="position:absolute;inset:0;background:var(--red)"></div>
<div style="position:absolute;top:900px;left:96px;direction:ltr;font-family:'Noto Serif Display';font-weight:600;font-size:214px;line-height:1.13;letter-spacing:-.02em;color:#E58A9D">PowerPoint<br>Markdown<br>Word<br>EPUB<br>HEIC<br>JPG<br>PNG<br>CSV</div>
<div class=block style="top:150px;color:var(--paper)">${head(m.shots[7][0], 186, 560, 3)}${small(m.shots[7][1], 56, 'color:#F6C6D0')}</div>
${phone('word.png', 'width:800px;left:690px;top:1450px;transform:rotate(4deg)')}`, [1320, 2868]),
  8: (l, m) => page(l, `<div style="position:absolute;inset:0;background:var(--ink)"></div>
<div class=block style="top:150px;color:var(--paper)">${head(m.shots[8][0], 196, 600, 3)}${small(m.shots[8][1], 56, 'color:#B9B4BC')}</div>
${phone('redact.png', 'width:1130px;left:95px;top:960px;box-shadow:0 0 0 3px #5a5a60')}`, [1320, 2868]),
  // A magazine's contents page. The counts add up to 100.
  9: (l, m) => page(l, `<div class=block style="top:150px">${head(m.shots[9][0], 196, 440, 2)}</div>
<div class=block style="top:690px;bottom:110px;display:flex;flex-direction:column">${m.groups.map((g, i) => `<div style="flex:1;display:flex;align-items:center;gap:52px;border-top:3px solid var(--line)"><div style="font:600 176px/1 'Noto Serif Display';letter-spacing:-.03em;color:var(--red);width:236px;flex:none;direction:ltr;text-align:${rtl(l) ? 'right' : 'left'}">${[16, 14, 19, 20, 8, 12, 8, 3][i]}</div><div style="flex:1;min-width:0">${head(g, 96, 230, 2, '', 50)}</div></div>`).join('')}</div>`, [1320, 2868]),
  10: (l, m) => page(l, `<div style="position:absolute;inset:0;background:var(--blush)"></div>
<div class=block style="top:150px">${head(m.shots[10][0], 214, 720, 3)}${small(m.shots[10][1], 60, 'color:#6b4a53')}</div>
<div style="position:absolute;left:70px;right:70px;bottom:330px">${icon.replace(/width="\d+" height="\d+"/, 'width="1180"')}</div>`, [1320, 2868]),
  // In search results on newer iPhones. Everything that matters stays in the middle.
  search: (l, m) => {
    const t = m.search.replace(/^100\s+/, ''), big = t !== m.search
    return page(l, `<div class=digit style="font-size:1000px;top:606px;left:0;width:3840px;text-align:center;letter-spacing:-.04em">100</div>
<div style="position:absolute;left:836px;width:2168px;top:1530px;text-align:center">${head(big ? t : m.search, 236, 262, 1, 'white-space:nowrap')}</div>
${phone('home.png', 'width:900px;left:-190px;top:560px;transform:rotate(-8deg)')}${phone('sign.png', 'width:900px;left:3130px;top:560px;transform:rotate(8deg)')}`, [3840, 2560])
  },
  header: (l, m) => page(l, `<div style="position:absolute;inset:0;background:var(--blush)"></div>
<div style="position:absolute;left:1097px;width:1646px;top:493px;height:661px;display:flex;flex-direction:column;align-items:center;justify-content:center;text-align:center">${head(m.header, 236, 640, 2, 'width:1440px')}</div>
${phone('home.png', 'width:620px;left:-150px;top:330px;transform:rotate(-8deg)')}${phone('clean.png', 'width:620px;left:425px;top:760px;transform:rotate(5deg)')}${phone('redact.png', 'width:620px;left:2795px;top:760px;transform:rotate(-5deg)')}${phone('sign.png', 'width:620px;left:3370px;top:330px;transform:rotate(8deg)')}`, [3840, 1646]),
}
// The custom pages: one giant sign that says what the page is about, its headline, and the real screen.
const sand = ['#EFE9DC', '#C2183C', '#1B1A1C', '#5d5546'], blush = ['#FCEDF0', '#C2183C', '#1B1A1C', '#6b4a53'], paper = ['#FBFAF8', '#C2183C', '#1B1A1C', '#6F6C72'], dark = ['#1B1A1C', '#E2405F', '#FBFAF8', '#B9B4BC'], red = ['#C2183C', '#F3B4C1', '#FBFAF8', '#F6C6D0']
const ground = { sign: blush, scan: sand, photos: sand, heic: sand, copytext: sand, redact: dark, lock: dark, unlock: dark, private: dark, word: red, jpg: red, ebook: red, excel: red, slides: red, markdown: red, mark: blush, study: blush, cv: blush, email: blush }
const drawn = { // No typeface here has these three, so they are drawn.
  '✓': '<svg viewBox="0 0 1000 800"><path d="M40 430Q150 372 226 372Q330 470 392 640Q600 250 940 20Q964 8 980 22Q700 330 470 780Q446 800 400 796Q352 800 330 772Q220 520 40 430Z"/></svg>',
  '■': '<svg viewBox="0 0 1160 560"><rect width="1160" height="240" rx="18"/><rect y="320" width="760" height="240" rx="18"/></svg>',
  '≠': '<svg viewBox="0 0 900 800"><path d="M0 210H900V330H0ZM0 480H900V600H0ZM610 0H700L290 800H200Z"/></svg>',
}
for (const p of pages) draw['page:' + p.id] = (l, m) => {
  const [back, mark, ink, soft] = ground[p.id] ?? paper, [h, s] = m.pages[p.id]
  return page(l, `<div style="position:absolute;inset:0;background:${back}"></div>
${drawn[p.sign] ? `<div style="position:absolute;left:96px;width:1128px;top:150px;height:770px;display:flex;align-items:center;justify-content:center;fill:${mark}">${drawn[p.sign].replace('<svg', '<svg style="max-width:100%;max-height:100%;width:1128px;height:' + (p.sign === '■' ? 560 : 740) + 'px"')}</div>`
    : `<div class=digit data-sign style="color:${mark};left:0;top:0">${esc(p.sign)}</div>`}
<div class=block style="top:960px;height:580px;display:flex;flex-direction:column;justify-content:center;color:${ink}">${head(h, 168, s ? 430 : 560, 3)}${small(s, 52, 'color:' + soft)}</div>
${phone(p.screen + '.png', `width:1060px;left:130px;top:1600px${back === dark[0] ? ';box-shadow:0 0 0 3px #5a5a60' : ''}`)}`, [1320, 2868])
}
const sizes = n => n === 'search' ? [3840, 2560] : n === 'header' ? [3840, 1646] : [1320, 2868]

const missing = new Set()
const jobs = Object.keys(listing).filter(l => !wanted.length || wanted.includes(l)).flatMap(l => Object.keys(draw).filter(n => !only || only.includes(n) || n.startsWith('page:') && (only.includes('pages') || only.includes(n.slice(5)))).filter(n => !n.startsWith('page:') || listing[l].pages?.[n.slice(5)] || (missing.add(l), false)).map(n => [l, n]))
const browser = await chromium.launch(), temp = fs.mkdtempSync(path.join(out.startsWith('/') ? path.dirname(out) : '.', '.art-')); let bad = 0, done = 0
await Promise.all(Array.from({ length: 5 }, async (_, w) => {
  const context = await browser.newContext({ deviceScaleFactor: draft ? .25 : 1 }), tab = await context.newPage()
  for (let job; (job = jobs.shift());) {
    const [l, n] = job, [width, height] = sizes(n), folder = path.join(out, l, n.startsWith('page:') ? 'pages' : ''), file = path.join(folder, (/^\d+$/.test(n) ? n.padStart(2, '0') : n.replace('page:', '')) + (n === 'header' || draft ? '.png' : '.jpg'))
    fs.mkdirSync(folder, { recursive: true }); fs.writeFileSync(`${temp}/${w}.html`, draw[n](l, listing[l]))
    await tab.setViewportSize({ width, height }); await tab.goto(pathToFileURL(`${temp}/${w}.html`).href)
    await tab.evaluate(async () => { await document.fonts.ready; window.fit(); await document.fonts.ready; window.fit(); await Promise.all([...document.images].map(i => i.decode().catch(() => { document.title += ' MISSING ' + i.src }))) })
    const t = await tab.title(); if (t) { bad++; console.log(l, n, t) }
    await tab.screenshot(file.endsWith('png') ? { path: file } : { path: file, type: 'jpeg', quality: 93 }); done++
  }
}))
await browser.close(); fs.rmSync(temp, { recursive: true }); console.log(`${done} pictures, ${bad} with a problem` + (missing.size ? `, no custom page words yet: ${[...missing].join(' ')}` : ''))
