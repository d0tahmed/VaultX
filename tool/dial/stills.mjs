// Renders the resting lock to assets/dial/still_<theme>.webp.
//
// The app shows these until the live scene has drawn its first frame, and
// instead of it when 3D is turned off or not available.
// Needs a browser: npm install --no-save playwright
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
import { writeFile } from 'node:fs/promises';

const { chromium } = createRequire(import.meta.url)('playwright');
const page = new URL('../../assets/dial/index.html', import.meta.url);
const browser = await chromium.launch({
  args: ['--use-angle=swiftshader', '--enable-unsafe-swiftshader', '--ignore-gpu-blocklist'],
});
await Promise.all(['light', 'dark'].map(async (theme) => {
  const tab = await browser.newPage({ viewport: { width: 540, height: 540 }, deviceScaleFactor: 2 });
  await tab.goto(`${page}?still&theme=${theme}`);
  await tab.waitForFunction('window.ready');
  const data = await tab.evaluate(() => {
    dial.at(0);
    return document.querySelector('canvas').toDataURL('image/webp', 0.9);
  });
  const file = fileURLToPath(new URL(`../../assets/dial/still_${theme}.webp`, import.meta.url));
  await writeFile(file, Buffer.from(data.split(',')[1], 'base64'));
}));
await browser.close();
