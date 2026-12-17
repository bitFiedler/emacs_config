// Build a self-contained browser runtime. Invoked only by the asset installer.
const fs = require('node:fs');
const path = require('node:path');
const {createRequire} = require('node:module');
const stage = path.resolve(process.argv[2]);
const fromStage = createRequire(path.join(stage, 'package.json'));
const output = path.join(stage, 'output');
fs.mkdirSync(output, {recursive: true});
const d2worker = fs.readFileSync(path.join(stage, 'node_modules/@d2lang/d2/dist/browser/worker.js'));
const workerURL = 'data:text/javascript;base64,' + d2worker.toString('base64');
fs.writeFileSync(path.join(stage, 'entry.js'), `
import mermaid from 'mermaid';
import { D2 } from '@d2lang/d2';
import katex from 'katex';
import renderMathInElement from 'katex/dist/contrib/auto-render.mjs';
import hljs from 'highlight.js/lib/common';
function createD2() { return new D2({workerURL: ${JSON.stringify(workerURL)}}); }
export {mermaid, createD2, katex, renderMathInElement, hljs};
`);
(async () => {
  const result = await fromStage('esbuild-wasm').build({
    absWorkingDir: stage, entryPoints: ['entry.js'], bundle: true,
    platform: 'browser', format: 'iife', globalName: 'EmacsMarkdownRuntime',
    target: 'es2020', minify: true, legalComments: 'inline', metafile: true,
    outfile: path.join(output, 'runtime.js'),
  });
  for (const file of Object.values(result.metafile.outputs)) {
    if (file.imports.some(item => item.external)) throw new Error('Runtime contains external imports');
  }
  const katex = path.join(stage, 'node_modules/katex/dist');
  const css = fs.readFileSync(path.join(katex, 'katex.min.css'), 'utf8')
    .replace(/url\(([^)]+)\)/g, (_, raw) => {
      const file = raw.replace(/["']/g, '');
      if (!file.startsWith('fonts/')) throw new Error('Unexpected KaTeX resource: ' + file);
      const type = file.endsWith('.woff2') ? 'font/woff2' : file.endsWith('.woff') ? 'font/woff' : 'font/ttf';
      return 'url(data:' + type + ';base64,' + fs.readFileSync(path.join(katex, file)).toString('base64') + ')';
    });
  fs.writeFileSync(path.join(output, 'math.css'), css);
  fs.copyFileSync(path.join(stage, 'package-lock.json'), path.join(output, 'package-lock.json'));
  const notices = [];
  // Retain installed dependency notices without vendoring libraries in Git.
  for (const file of fs.readdirSync(path.join(stage, 'node_modules'), {recursive: true})) {
    if (/(^|\/)(licen[cs]e|copying|notice)(\.[^/]*)?$/i.test(file)) {
      const full = path.join(stage, 'node_modules', file);
      if (fs.statSync(full).isFile()) notices.push(file + '\n' + fs.readFileSync(full, 'utf8'));
    }
  }
  fs.writeFileSync(path.join(output, 'licenses.txt'), notices.join('\n\n'));
  console.log('Offline runtime built: ' + fs.statSync(path.join(output, 'runtime.js')).size + ' bytes');
})().catch(error => { console.error(error); process.exitCode = 1; });
