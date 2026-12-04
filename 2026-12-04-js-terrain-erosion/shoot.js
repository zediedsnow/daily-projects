// Renders index.html headlessly with Playwright and saves screenshots.
// Usage: node shoot.js [seed] [terrain|flow|height]
const { chromium } = require('playwright');
const path = require('path');
(async () => {
  const seed = process.argv[2] || '1234';
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 2 });
  const errors = [];
  page.on('pageerror', e => errors.push(String(e)));
  const url = 'file://' + path.join(__dirname, 'index.html') + '?seed=' + seed + (process.argv[3] ? '&mode=' + process.argv[3] : '');
  const t = Date.now();
  await page.goto(url);
  await page.waitForSelector('body[data-ready="1"]', { timeout: 120000 });
  const info = await page.evaluate(() => window.__orogeny);
  console.log(JSON.stringify({ ...info, ms: Date.now() - t, errors }));
  if (!process.argv[3]) await page.screenshot({ path: path.join(__dirname, 'screenshot.png') });
  await page.locator('#c').screenshot({ path: path.join(__dirname, process.argv[3] === 'flow' ? 'rivers.png' : 'view-' + (process.argv[3] || 'terrain') + '.png') });
  await browser.close();
})();
