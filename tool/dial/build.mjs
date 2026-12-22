// Bundles the scene into one page: assets/dial/index.html.
//
// The output is not minified, so what ships in the app can be read. The page's
// security policy admits this exact script by hash and nothing else.
import { createHash } from 'node:crypto';
import { readFile, writeFile } from 'node:fs/promises';
import { build } from 'esbuild';

const numerals = await readFile(new URL('src/numerals.woff2', import.meta.url));
const { outputFiles } = await build({
  entryPoints: [new URL('src/dial.js', import.meta.url).pathname],
  bundle: true,
  write: false,
  format: 'iife',
  target: 'chrome90',
  legalComments: 'inline',
  define: { NUMERALS: JSON.stringify(`data:font/woff2;base64,${numerals.toString('base64')}`) },
});
const script = outputFiles[0].text.replaceAll('</script', '<\\/script');
const hash = createHash('sha256').update(script).digest('base64');
const page = (await readFile(new URL('src/index.html', import.meta.url), 'utf8'))
  .replace('{{HASH}}', `sha256-${hash}`)
  .replace('{{SCRIPT}}', () => script);
await writeFile(new URL('../../assets/dial/index.html', import.meta.url), page);
console.log(`assets/dial/index.html  ${(page.length / 1024).toFixed(0)} KiB`);
