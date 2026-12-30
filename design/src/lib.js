// Shared building blocks for the PDF 100 screen boards.
const fs = require('fs');
const path = require('path');

const FONT_DIR = process.env.INTER_DIR;
const font = w => `@font-face{font-family:Inter;font-weight:${w};src:url(data:font/woff2;base64,${fs.readFileSync(path.join(FONT_DIR, `inter-latin-${w}-normal.woff2`)).toString('base64')}) format('woff2')}`;

const C = { bg: '#FBFAF8', ink: '#1B1A1C', ink2: '#6F6C72', ink3: '#A5A2A8', line: '#ECEAE6', fill: '#F4F2EE', red: '#C2183C', tint: '#FCEDF0', ok: '#1F8A5B', warn: '#B7791F' };

const css = `${[400, 500, 600, 700].map(font).join('')}
*{box-sizing:border-box;margin:0;padding:0}
body{font-family:Inter,sans-serif;background:#F1EFEB;color:${C.ink};-webkit-font-smoothing:antialiased}
.board{padding:96px;width:max-content}
.bh{font-size:56px;font-weight:600;letter-spacing:-.03em}
.bd{font-size:22px;color:${C.ink2};margin-top:14px;width:1100px;line-height:1.45}
.rowz{display:flex;gap:64px;margin-top:72px;align-items:flex-start}
.cell{width:393px;flex:none}
.cap{font-size:18px;font-weight:600;margin-bottom:16px;display:flex;gap:10px}
.cap span{color:${C.red}}
.scr{width:393px;height:852px;background:${C.bg};border-radius:44px;overflow:hidden;position:relative;border:1px solid #E2DFD9;display:flex;flex-direction:column}
.notes{margin-top:18px;font-size:14.5px;line-height:1.5;color:#55525A}
.notes div{display:flex;gap:8px;margin-bottom:6px}
.notes b{color:${C.ink};font-weight:600;flex:none;width:62px}
.sb{height:54px;flex:none;display:flex;align-items:flex-end;justify-content:space-between;padding:0 30px 10px;font-size:16px;font-weight:600}
.sbi{display:flex;gap:6px;align-items:center}
.hi{position:absolute;left:129.5px;bottom:8px;width:134px;height:5px;border-radius:3px;background:${C.ink}}
.nav{height:44px;flex:none;display:flex;align-items:center;padding:0 14px}
.nb{width:86px;display:flex;align-items:center;font-size:16px;font-weight:500;gap:14px}
.nt{flex:1;text-align:center;font-size:17px;font-weight:600}
.ct{flex:1;padding:8px 20px 0;overflow:hidden;display:flex;flex-direction:column}
.bot{flex:none;padding:12px 20px 36px}
.lt{font-size:30px;line-height:36px;font-weight:600;letter-spacing:-.02em}
.t2{font-size:22px;line-height:28px;font-weight:600;letter-spacing:-.01em}
.p{font-size:17px;line-height:25px;color:${C.ink2}}
.s{font-size:14px;line-height:19px;color:${C.ink2}}
.sf{height:48px;flex:none;border-radius:14px;background:${C.fill};display:flex;align-items:center;gap:10px;padding:0 14px;color:#8B888F;font-size:16px}
.sh{font-size:13px;font-weight:600;color:#8B888F;margin:22px 0 8px}
.lc{background:#fff;border:1px solid ${C.line};border-radius:18px;overflow:hidden;flex:none}
.r{display:flex;align-items:center;gap:14px;padding:12px 16px;min-height:60px;border-top:1px solid #F3F1EC}
.r.f{border-top:0}
.ib{width:36px;height:36px;border-radius:10px;background:${C.tint};color:${C.red};display:flex;align-items:center;justify-content:center;flex:none}
.rt{flex:1;min-width:0}
.rt b{display:block;font-size:16px;font-weight:600;line-height:21px}
.rt span{display:block;font-size:14px;color:${C.ink2};line-height:19px}
.tr{color:#C4C1C7;display:flex;align-items:center;gap:6px;font-size:15px;flex:none}
.btn{height:54px;border-radius:16px;background:${C.red};color:#fff;font-size:17px;font-weight:600;display:flex;align-items:center;justify-content:center;gap:8px;flex:none}
.btn.sec{background:${C.fill};color:${C.ink}}
.btn.ghost{background:transparent;color:${C.ink2};height:44px;font-weight:500}
.btn.off{background:#EFEDE8;color:${C.ink3}}
.tb{position:absolute;left:62.5px;bottom:28px;width:268px;height:62px;border-radius:31px;background:#fff;border:1px solid ${C.line};box-shadow:0 8px 24px rgba(27,26,28,.08);display:flex;align-items:center;justify-content:space-around;padding:0 10px}
.ti{display:flex;flex-direction:column;align-items:center;gap:3px;font-size:11px;font-weight:500;color:#8B888F;width:72px}
.chip{height:36px;padding:0 14px;border-radius:18px;border:1px solid #E6E3DE;background:#fff;font-size:14px;font-weight:500;display:flex;align-items:center;gap:6px;flex:none}
.chip.on{background:${C.ink};color:#fff;border-color:${C.ink}}
.chips{display:flex;gap:8px;flex:none}
.sk{background:#EFEDE8;border-radius:8px;flex:none}
.dim{position:absolute;left:0;top:0;width:393px;height:852px;background:rgba(27,26,28,.3)}
.sheet{position:absolute;left:0;bottom:0;width:393px;background:#fff;border-radius:28px 28px 0 0;padding:10px 20px 40px}
.grab{width:36px;height:5px;border-radius:3px;background:#DDD9D2;margin:0 auto 18px}
.pg{background:#fff;border:1px solid #E6E3DE;border-radius:6px;position:relative;overflow:hidden;flex:none}
.tg{width:51px;height:31px;border-radius:16px;background:#E6E3DE;position:relative;flex:none}
.tg i{position:absolute;top:2px;left:2px;width:27px;height:27px;border-radius:14px;background:#fff;box-shadow:0 1px 3px rgba(0,0,0,.15)}
.tg.on{background:${C.red}}.tg.on i{left:22px}
.seg{display:flex;background:${C.fill};border-radius:12px;padding:3px;flex:none}
.seg div{flex:1;height:36px;border-radius:9px;display:flex;align-items:center;justify-content:center;font-size:14px;font-weight:500;color:${C.ink2}}
.seg .on{background:#fff;color:${C.ink};box-shadow:0 1px 3px rgba(0,0,0,.08)}
.pr{height:6px;border-radius:3px;background:#EFEDE8;overflow:hidden;flex:none}
.pr i{display:block;height:6px;border-radius:3px;background:${C.red}}
.fld{height:52px;flex:none;border-radius:14px;border:1.5px solid #E6E3DE;background:#fff;padding:0 14px;display:flex;align-items:center;justify-content:space-between;font-size:17px}
.fc{display:flex;align-items:center;gap:12px;flex:none}
.card{background:#fff;border:1px solid ${C.line};border-radius:18px;padding:16px;flex:none}
.opt{display:flex;align-items:center;gap:12px;padding:14px 16px;border-radius:16px;border:1.5px solid ${C.line};background:#fff;flex:none}
.opt.on{border-color:${C.red};background:#FFFBFC}
.rad{width:22px;height:22px;border-radius:11px;border:1.5px solid #CFCBC4;flex:none;display:flex;align-items:center;justify-content:center}
.rad.on{border-color:${C.red};background:${C.red};color:#fff}
.circ{border-radius:50%;display:flex;align-items:center;justify-content:center;flex:none}
.toast{position:absolute;left:20px;bottom:104px;width:353px;height:52px;border-radius:16px;background:${C.ink};color:#fff;display:flex;align-items:center;justify-content:space-between;padding:0 16px;font-size:15px;font-weight:500}
.col{display:flex;flex-direction:column}.rw{display:flex;align-items:center}
`;

const P = {
  search: '<circle cx="11" cy="11" r="7"/><path d="M20 20l-3.6-3.6"/>', plus: '<path d="M12 5v14M5 12h14"/>',
  chevR: '<path d="M9 6l6 6-6 6"/>', chevL: '<path d="M15 6l-6 6 6 6"/>', chevD: '<path d="M6 9l6 6 6-6"/>',
  x: '<path d="M6 6l12 12M18 6L6 18"/>', check: '<path d="M5 12.5l4.5 4.5L19 7.5"/>',
  more: '<circle cx="5" cy="12" r="1.2"/><circle cx="12" cy="12" r="1.2"/><circle cx="19" cy="12" r="1.2"/>',
  file: '<path d="M7 3h7l5 5v12a1 1 0 0 1-1 1H7a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z"/><path d="M14 3v5h5"/>',
  folder: '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
  home: '<path d="M4 11l8-7 8 7v8a1 1 0 0 1-1 1h-4v-6h-6v6H5a1 1 0 0 1-1-1z"/>',
  grid: '<path d="M4 4h7v7H4zM13 4h7v7h-7zM4 13h7v7H4zM13 13h7v7h-7z"/>',
  scan: '<path d="M4 8V6a2 2 0 0 1 2-2h2M16 4h2a2 2 0 0 1 2 2v2M20 16v2a2 2 0 0 1-2 2h-2M8 20H6a2 2 0 0 1-2-2v-2M7 12h10"/>',
  photo: '<rect x="3" y="5" width="18" height="14" rx="2"/><circle cx="8.5" cy="10" r="1.5"/><path d="M21 16l-5-5-8 8"/>',
  merge: '<path d="M6 4v4c0 3 6 3 6 7v5M18 4v4c0 3-6 3-6 7"/>', split: '<path d="M12 4v5c0 4-6 4-6 7v4M12 9c0 4 6 4 6 7v4"/>',
  compress: '<path d="M4 9h5V4M20 9h-5V4M4 15h5v5M20 15h-5v5"/>',
  pen: '<path d="M4 20l1-4L16.5 4.5a2.1 2.1 0 0 1 3 3L8 19z"/><path d="M14 7l3 3"/>',
  lock: '<rect x="5" y="11" width="14" height="9" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>',
  text: '<path d="M5 6h14M12 6v13M9 19h6"/>',
  ocr: '<path d="M4 8V6a2 2 0 0 1 2-2h2M16 4h2a2 2 0 0 1 2 2v2M20 16v2a2 2 0 0 1-2 2h-2M8 20H6a2 2 0 0 1-2-2v-2M9 9h6M12 9v6"/>',
  rotate: '<path d="M20 12a8 8 0 1 1-2.6-5.9"/><path d="M20 4v5h-5"/>',
  trash: '<path d="M5 7h14M10 7V5h4v2M7 7l1 12h8l1-12"/>',
  share: '<path d="M12 15V4M8 8l4-4 4 4M5 13v5a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-5"/>',
  save: '<path d="M12 4v11M8 11l4 4 4-4M5 20h14"/>',
  sliders: '<path d="M4 7h10M18 7h2M4 17h2M10 17h10"/><circle cx="16" cy="7" r="2"/><circle cx="8" cy="17" r="2"/>',
  swap: '<path d="M4 8h13M13 4l4 4-4 4M20 16H7M11 12l-4 4 4 4"/>',
  out: '<path d="M14 4h6v6M20 4l-8 8M18 13v5a2 2 0 0 1-2 2H6a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h5"/>',
  shield: '<path d="M12 3l7 3v6c0 4.5-3 7.5-7 9-4-1.5-7-4.5-7-9V6z"/>',
  spark: '<path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8z"/>',
  clock: '<circle cx="12" cy="12" r="8"/><path d="M12 8v4l3 2"/>',
  drag: '<path d="M5 9h14M5 15h14"/>', eye: '<path d="M2.5 12s3.5-6.5 9.5-6.5S21.5 12 21.5 12s-3.5 6.5-9.5 6.5S2.5 12 2.5 12z"/><circle cx="12" cy="12" r="2.5"/>',
  info: '<circle cx="12" cy="12" r="8.5"/><path d="M12 11v5M12 8h.01"/>', warn: '<path d="M12 4l9 16H3z"/><path d="M12 10v4M12 17h.01"/>',
  copy: '<rect x="8" y="8" width="12" height="12" rx="2"/><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2"/>',
  move: '<path d="M12 3v18M3 12h18M12 3l-3 3M12 3l3 3M12 21l-3-3M12 21l3-3M3 12l3-3M3 12l3 3M21 12l-3-3M21 12l-3 3"/>',
  camera: '<path d="M4 8h3l2-3h6l2 3h3v11H4z"/><circle cx="12" cy="13" r="3.5"/>', bolt: '<path d="M13 3L5 14h6l-1 7 8-11h-6z"/>',
  clip: '<rect x="6" y="5" width="12" height="16" rx="2"/><path d="M9 5V4a1 1 0 0 1 1-1h4a1 1 0 0 1 1 1v1"/>',
  mic: '<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M6 11a6 6 0 0 0 12 0M12 17v4"/>',
};
const ic = (n, s = 22, c = 'currentColor', w = 1.75) => `<svg width="${s}" height="${s}" viewBox="0 0 24 24" fill="none" stroke="${c}" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round">${P[n]}</svg>`;

const sbar = (c = C.ink) => `<div class="sb" style="color:${c}"><b>9:41</b><div class="sbi"><svg width="18" height="12" viewBox="0 0 18 12" fill="${c}"><rect x="0" y="8" width="3" height="4" rx="1"/><rect x="5" y="5.5" width="3" height="6.5" rx="1"/><rect x="10" y="3" width="3" height="9" rx="1"/><rect x="15" y="0" width="3" height="12" rx="1"/></svg><svg width="26" height="12" viewBox="0 0 26 12" fill="none"><rect x=".5" y=".5" width="22" height="11" rx="3.5" stroke="${c}" opacity=".4"/><rect x="2" y="2" width="19" height="8" rx="2" fill="${c}"/><rect x="24" y="4" width="2" height="4" rx="1" fill="${c}" opacity=".4"/></svg></div></div>`;

const S = (body, o = {}) => `<div class="scr" style="${o.bg ? `background:${o.bg};` : ''}${o.h ? `height:${o.h}px;` : ''}">${sbar(o.light ? '#fff' : undefined)}${body}${o.nohi ? '' : `<div class="hi" style="${o.light ? 'background:#fff' : ''}"></div>`}</div>`;
const cell = (no, name, screen, notes = []) => `<div class="cell"><div class="cap"><span>${no}</span>${name}</div>${screen}<div class="notes">${notes.map(([a, b]) => `<div><b>${a}</b><p>${b}</p></div>`).join('')}</div></div>`;
const board = (title, desc, rows) => `<!doctype html><html><head><meta charset="utf-8"><title>${title}</title><style>${css}</style></head><body><div class="board"><div class="bh">${title}</div><div class="bd">${desc}</div>${rows.map(r => `<div class="rowz">${r.join('')}</div>`).join('')}</div></body></html>`;

const nav = (title = '', o = {}) => `<div class="nav"><div class="nb">${o.left !== undefined ? o.left : ic('chevL', 24)}</div><div class="nt">${title}</div><div class="nb" style="justify-content:flex-end">${o.right || ''}</div></div>`;
const btn = (t, cls = '', icon) => `<div class="btn ${cls}">${icon ? ic(icon, 20) : ''}${t}</div>`;
const row = (icon, t, s, trail, first, o = {}) => `<div class="r${first ? ' f' : ''}">${icon ? (o.raw ? icon : `<div class="ib" style="${o.ib || ''}">${ic(icon, 20)}</div>`) : ''}<div class="rt"><b>${t}</b>${s ? `<span>${s}</span>` : ''}</div><div class="tr">${trail === undefined ? ic('chevR', 18) : trail}</div></div>`;
const lc = rows => `<div class="lc">${rows.map((r, i) => row(r[0], r[1], r[2], r[3], i === 0, r[4] || {})).join('')}</div>`;
const tab = on => `<div class="tb">${[['home', 'Home'], ['grid', 'Tools'], ['folder', 'Files']].map(([i, l], k) => `<div class="ti" style="${k === on ? `color:${C.red}` : ''}">${ic(i, 24, 'currentColor', k === on ? 2.1 : 1.75)}${l}</div>`).join('')}</div>`;
const tg = on => `<div class="tg${on ? ' on' : ''}"><i></i></div>`;
const chip = (t, on, icon) => `<div class="chip${on ? ' on' : ''}">${icon ? ic(icon, 16) : ''}${t}</div>`;
const pg = (w, h, o = {}) => {
  const n = o.lines ?? Math.max(3, Math.floor(h / 15)); let l = '';
  for (let i = 0; i < n; i++) l += `<div style="height:${Math.max(2, Math.round(w / 24))}px;border-radius:2px;background:${o.dark ? '#D9D5CE' : '#E9E6E1'};width:${[84, 66, 76, 52, 80, 60, 72][i % 7]}%;margin-bottom:${Math.max(3, Math.round(h / 17))}px"></div>`;
  return `<div class="pg" style="width:${w}px;height:${h}px;padding:${Math.round(w / 8)}px ${Math.round(w / 9)}px;${o.style || ''}">${o.title === false ? '' : `<div style="height:${Math.max(3, Math.round(w / 13))}px;width:46%;background:#CFCAC2;border-radius:2px;margin-bottom:${Math.round(h / 12)}px"></div>`}${l}${o.over || ''}</div>`;
};
const fileChip = (name, meta, w = 40, h = 52) => `<div class="fc">${pg(w, h, { lines: 3 })}<div class="rt"><b>${name}</b><span>${meta}</span></div></div>`;
const circ = (size, bg, inner) => `<div class="circ" style="width:${size}px;height:${size}px;background:${bg}">${inner}</div>`;
const sp = h => `<div style="height:${h}px;flex:none"></div>`;
const logo = (w, vb) => fs.readFileSync(path.join(__dirname, '../../brand/pdf100-logo.svg'), 'utf8').replace(/width="\d+" height="\d+" viewBox="[^"]+"/, `width="${w}" ${vb ? `height="${vb.h}" viewBox="${vb.box}" preserveAspectRatio="xMidYMid slice"` : `height="${Math.round(w * 700 / 936)}" viewBox="44 172 936 700"`}`);

module.exports = { C, css, ic, S, cell, board, nav, btn, row, lc, tab, tg, chip, pg, fileChip, circ, sp, logo, sbar };
