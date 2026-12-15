// Render the HTML screens of screens.py to PNG:  node screens.js DIR
// Each DIR/NAME.html becomes DIR/NAME.png at twice the CSS pixel size.
const fs = require('fs');
const path = require('path');
const { chromium } = require('playwright');

(async () => {
  const dir = process.argv[2];
  const browser = await chromium.launch();
  const page = await browser.newPage({ deviceScaleFactor: 2, viewport: { width: 1100, height: 900 } });
  for (const f of fs.readdirSync(dir).filter((n) => n.endsWith('.html')).sort()) {
    await page.setContent(fs.readFileSync(path.join(dir, f), 'utf8'));
    const pre = await page.$('pre');
    await pre.screenshot({ path: path.join(dir, f.replace(/\.html$/, '.png')) });
    console.log('png', f.replace(/\.html$/, '.png'));
  }
  await browser.close();
})();
