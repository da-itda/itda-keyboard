// Draws demo.html once per frame from trace.jsonl (what the engine really shows after each key).
// NODE_PATH=<node_modules with playwright-core> node docs/readme-demo/render.js <frames dir>
const fs = require('fs'), path = require('path'), { chromium } = require('playwright-core');
(async () => {
  const out = process.argv[2]; fs.mkdirSync(out, { recursive: true });
  const steps = fs.readFileSync(path.join(__dirname, 'trace.jsonl'), 'utf8').trim().split('\n').map(JSON.parse);
  const browser = await chromium.launch({ executablePath: process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome' });
  const page = await browser.newPage({ viewport: { width: 1200, height: 420 } });
  await page.goto('file://' + path.join(__dirname, 'demo.html'));
  let n = 0;
  const frame = async (i, fresh, times) => {
    await page.evaluate(([s, i, f]) => window.show(s, i, f), [steps, i, fresh]);
    const image = await page.locator('#stage').screenshot({ omitBackground: true });
    for (let t = 0; t < times; t++) fs.writeFileSync(path.join(out, `f${String(++n).padStart(4, '0')}.png`), image);
  };
  await frame(-1, null, 8);
  for (let i = 0; i < steps.length; i++) {
    let fresh = null;
    if (steps[i].converted) {  // the part of the line the conversion changed
      const now = steps[i].shown;
      fresh = { from: now.lastIndexOf(' ', now.trimEnd().length - 1) + 1 };  // the word just changed
    }
    await frame(i, fresh, fresh ? 8 : 2);
  }
  await frame(steps.length - 1, null, 34);
  await browser.close(); console.log(n, 'frames');
})();
