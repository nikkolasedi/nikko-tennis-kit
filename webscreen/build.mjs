// Packs the page, its script and three.js into the single file the iPhone app hands out.
import { build } from 'esbuild';
import { readFile, writeFile } from 'node:fs/promises';

const result = await build({
  entryPoints: ['src/main.js'], bundle: true, minify: true, format: 'iife', target: 'safari15',
  write: false, legalComments: 'inline',
});
// "</script" inside the code would end the script element early.
const script = result.outputFiles[0].text.replaceAll('</script', '<\\/script');
const page = await readFile('src/index.html', 'utf8');
const out = '../NikkoTennisKit/Resources/SecondScreen.html';
await writeFile(out, page.replace('/*SCRIPT*/', () => script));
console.log(`${out}: ${Math.round(script.length / 1024)} KB`);
