// Builds each board to a self-contained HTML file. Pass "shots" to also render PNG previews.
const fs = require('fs');
const path = require('path');
const out = path.join(__dirname, '..');
const boards = {};
for (const f of ['b12', 'b34', 'b56', 'b78']) {
  const p = path.join(__dirname, f + '.js');
  if (fs.existsSync(p)) Object.assign(boards, require(p));
}
const only = process.argv.slice(2).filter(a => a !== 'shots');
(async () => {
  let browser;
  if (process.argv.includes('shots')) browser = await require('playwright').chromium.launch();
  for (const [k, html] of Object.entries(boards)) {
    if (only.length && !only.includes(k)) continue;
    const file = path.join(out, `${k}.html`);
    fs.writeFileSync(file, html);
    if (browser) {
      const page = await browser.newPage({ viewport: { width: 1200, height: 800 } });
      await page.setContent(html);
      await page.evaluate(() => document.fonts.ready);
      const el = await page.$('.board');
      await el.screenshot({ path: path.join(process.env.SHOT_DIR, `${k}.png`) });
      const box = await el.boundingBox();
      console.log(k, Math.round(box.width), Math.round(box.height), Math.round(fs.statSync(file).size / 1024) + 'KB');
      await page.close();
    }
  }
  if (browser) await browser.close();
})();
