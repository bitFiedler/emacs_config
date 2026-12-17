// Browser integration check. Run with Playwright available on NODE_PATH:
// node emacstools/my-markdown-render-tests.cjs /absolute/path/to/livedown
const {chromium, webkit} = require('playwright');
const {readFileSync, realpathSync, mkdtempSync, writeFileSync, renameSync, rmSync} = require('node:fs');
const {spawnSync, spawn} = require('node:child_process');
const {tmpdir, homedir} = require('node:os');
const path = require('node:path');
const assert = require('node:assert/strict');
const rawAsset = name => readFileSync(path.join(__dirname, 'assets', name), 'utf8');
let cacheInfo, embedded;
if (process.argv[3] !== '--wheel-only') {
  const cache = process.env.MARKDOWN_ASSETS_DIRECTORY || path.join(process.env.XDG_CACHE_HOME || path.join(homedir(), '.cache'), 'emacs-markdown-preview');
  const status = spawnSync('python3', [path.join(__dirname, 'my-markdown-assets.py'), 'status', '--cache', cache], {encoding: 'utf8'});
  assert.equal(status.status, 0, 'Install the offline renderer cache before browser tests');
  cacheInfo = JSON.parse(status.stdout);
  embedded = {
    runtime: 'data:text/javascript;base64,' + readFileSync(path.join(cacheInfo.directory, 'runtime.js')).toString('base64'),
    mathCss: 'data:text/css;base64,' + readFileSync(path.join(cacheInfo.directory, 'math.css')).toString('base64')
  };
}
const asset = (name, preview = false) => {
  if (name !== 'markdown-theme.js' || !cacheInfo) return rawAsset(name);
  const base = '/__emacs_markdown_assets/' + cacheInfo.key + '/';
  const settings = preview ? {runtime: base + 'runtime.js', mathCss: base + 'math.css'} : embedded;
  return 'window.emacsMarkdownAssets = ' + JSON.stringify(settings) + ';\n' + rawAsset(name);
};
async function offlinePage(browser, options = {}) {
  const page = await browser.newPage(options);
  await page.route('**/*', route => {
    const url = new URL(route.request().url());
    if ((url.protocol === 'http:' || url.protocol === 'https:') &&
        !['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)) return route.abort();
    return route.continue();
  });
  return page;
}
const render = source => {
  const result = spawnSync(process.execPath,
    [path.join(__dirname, 'my-markdown-render.cjs'), realpathSync(process.argv[2])],
    {input: source, encoding: 'utf8'});
  assert.equal(result.status, 0, result.stderr);
  return result.stdout;
};
const markdown = '# Extended preview\n\n```mermaid\nflowchart LR\n A[Edit] --> B[Preview]\n```\n\n' +
  '```math\nE = mc^2\n```\n\nInline $x^2$ and display:\n\n$$a^2 + b^2 = c^2$$\n\n' +
  '```javascript\nconst answer = 42;\n```\n\n' +
  '```json\n{"enabled": true}\n```\n\n```c\nint main(void) { return 0; }\n```\n\n' +
  '```bash\nif true; then echo "$HOME"; fi\n```\n\n```shell\nif true; then echo "$HOME"; fi\n```\n\n' +
  '```mermaid\nthis is invalid\n```\n\n```mermaid\nsequenceDiagram\n Alice->>Bob: Hello\n```';
const subgraphs = `flowchart LR
  subgraph L["CB_1060 BT: 975.07 MiB FAT"]
    L1["Live 598.54 MiB"] --- L2["Rescue 192.82 MiB"] --- L3["Free 183.32 MiB"]
  end
  subgraph R["CB_9160 EL: 975.08 MiB FAT"]
    R1["Live 429.44 MiB"] --- R2["Rescue 130.09 MiB"] --- R3["Free 414.79 MiB"]
  end`;
const states = `stateDiagram-v2
  [*] --> Absent
  Absent --> Stopped: create
  Stopped --> Starting: start or install
  Starting --> Running: capabilities and sidecars ready
  Starting --> Failed: timeout or process exit
  Running --> Running: reboot / watchdog reset
  Running --> Stopping: graceful request
  Running --> Failed: unexpected exit
  Stopping --> Stopped: all processes closed
  Stopping --> Failed: cleanup failure
  Failed --> Stopped: verified cleanup
  Stopped --> Stopped: snapshot or restore`;
async function checkStateLabels(page) {
  await page.waitForSelector('.emacs-markdown-diagram svg .edgeLabel');
  const labels = await page.locator('.emacs-markdown-diagram svg').evaluate(svg =>
    [...svg.querySelectorAll('.edgeLabel')]
      .filter(e => e.textContent.trim() && !e.parentElement.closest('.edgeLabel'))
      .map(e => { const r = e.getBoundingClientRect(); return {
        text: e.textContent.trim(), left: r.left, right: r.right, top: r.top, bottom: r.bottom
      }; }));
  assert.equal(labels.length, 11);
  for (let i = 0; i < labels.length; i++) {
    for (let j = i + 1; j < labels.length; j++) {
      const a = labels[i], b = labels[j];
      const overlap = Math.min(a.right, b.right) - Math.max(a.left, b.left) > 1 &&
        Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top) > 1;
      assert.equal(overlap, false, 'Overlapping transitions: ' + a.text + ' / ' + b.text);
    }
  }
}
async function checkSubgraphSpacing(page) {
  await page.waitForSelector('svg .cluster');
  const gaps = await page.locator('svg .cluster').evaluateAll(clusters => clusters.map(cluster => {
    const title = cluster.querySelector('.cluster-label').getBoundingClientRect();
    const text = cluster.textContent.includes('CB_1060') ? 'Live 598.54 MiB' : 'Live 429.44 MiB';
    const first = [...cluster.closest('svg').querySelectorAll('.node')]
      .find(node => node.textContent.trim() === text);
    return first.getBoundingClientRect().top - title.bottom;
  }));
  assert.equal(gaps.length, 2);
  assert.ok(gaps.every(gap => gap >= 8), 'Subgraph titles must clear first nodes: ' + gaps);
}
async function checkPageWheel(browser) {
  const page = await offlinePage(browser, {viewport: {width: 900, height: 700}});
  try {
    await page.setContent('<!doctype html><html><body style="height:3000px">' +
      '<div id="scroller" style="position:fixed;top:40px;left:40px;width:200px;height:120px;overflow:auto">' +
      '<div style="height:600px">Diagram viewport</div></div></body></html>');
    await page.addScriptTag({content: asset('markdown-theme.js')});
    await page.evaluate(() => {
      window.wheelEvents = [];
      document.addEventListener('wheel', event => window.wheelEvents.push({
        control: event.ctrlKey, prevented: event.defaultPrevented
      }), {capture: true});
    });
    await page.mouse.move(600, 400);
    await page.keyboard.down('Control');
    await page.mouse.wheel(0, -120);
    await page.waitForFunction(() => Number(document.documentElement.style.zoom) === 1.1);
    assert.deepEqual(await page.evaluate(() => window.wheelEvents.at(-1)), {control: true, prevented: true});
    await page.mouse.wheel(0, 120);
    await page.waitForFunction(() => Number(document.documentElement.style.zoom) === 1);
    await page.keyboard.up('Control');
    const scrollTop = await page.evaluate(() => window.scrollY);
    await page.mouse.wheel(0, 120);
    await page.waitForFunction(top => window.scrollY > top, scrollTop);
    assert.equal(await page.evaluate(() => document.documentElement.style.zoom), '1');
    assert.equal(await page.evaluate(() => window.wheelEvents.at(-1).prevented), false);
    // Events above an embedded diagram viewport must zoom instead of
    // scrolling that viewport, and repeated live script loads must not
    // install duplicate listeners.
    await page.addScriptTag({content: asset('markdown-theme.js')});
    const scroller = page.locator('#scroller');
    await scroller.hover();
    await page.keyboard.down('Control');
    await page.mouse.wheel(0, -120);
    await page.waitForFunction(() => Number(document.documentElement.style.zoom) === 1.1);
    assert.equal(await scroller.evaluate(element => element.scrollTop), 0);
    await page.keyboard.press('0');
    await page.keyboard.up('Control');
    assert.equal(await page.evaluate(() => document.documentElement.style.zoom), '');
    // The same API is called by the Emacs 0 command.
    await page.keyboard.down('Control');
    await page.mouse.wheel(0, -120);
    await page.keyboard.up('Control');
    await page.waitForFunction(() => Number(document.documentElement.style.zoom) === 1.1);
    await page.evaluate(() => window.emacsMarkdownPageZoom.reset());
    assert.equal(await page.evaluate(() => document.documentElement.style.zoom), '');
  } finally { await page.close(); }
}
(async () => {
  const useWebkit = process.env.MARKDOWN_TEST_BROWSER === 'webkit';
  const browser = await (useWebkit ? webkit : chromium).launch({headless: true,
    ...(useWebkit ? (process.env.MARKDOWN_TEST_BROWSER_EXECUTABLE ?
      {executablePath: process.env.MARKDOWN_TEST_BROWSER_EXECUTABLE} : {}) : {args: ['--no-sandbox']})});
  try {
    await checkPageWheel(browser);
    if (process.argv[3] === '--wheel-only') {
      console.log('Passed: Ctrl+wheel zoom, normal wheel scrolling, nested viewport, reset, repeated script loads.');
      return;
    }
    const page = await offlinePage(browser, );
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    const html = '<!doctype html><html data-emacs-markdown-theme="dark"><head><style>' +
      asset('markdown-theme.css') + '</style></head><body><article>' + render(markdown) +
      '</article><script>' + asset('markdown-theme.js') + '</script></body></html>';
    await page.setContent(html);
    async function check() {
      await page.waitForFunction(() =>
        document.querySelectorAll('.emacs-markdown-diagram svg').length === 2 &&
        document.querySelectorAll('.katex').length === 3 &&
        document.querySelector('code.language-javascript .hljs-keyword') &&
        document.querySelector('.emacs-markdown-render-error'), {timeout: 60000});
      assert.equal(await page.locator('code.language-mermaid').nth(1).isVisible(), true);
      assert.equal(await page.locator('code.language-mermaid').nth(0).isVisible(), false);
    }
    await check();
    for (const language of ['json', 'c', 'bash', 'shell']) {
      assert.ok(await page.locator('code.language-' + language + ' span[class^="hljs-"]').count(), language);
    }
    const first = await page.locator('.emacs-markdown-diagram svg').first().getAttribute('id');
    await page.evaluate(() => document.documentElement.setAttribute('data-emacs-markdown-theme', 'light'));
    await page.waitForFunction(id => document.querySelector('.emacs-markdown-diagram svg').id !== id, first);
    await check();
    // Livedown replaces its article without reloading the document.
    await page.locator('article').evaluate((article, content) => { article.innerHTML = content; }, render(markdown));
    await check();
    // Reexecuting embedded scripts during updates must reuse the installed observer.
    assert.equal(await page.evaluate(source => {
      const installed = window.emacsMarkdownRendering;
      window.eval(source);
      return installed === window.emacsMarkdownRendering;
    }, asset('markdown-theme.js')), true);
    await page.waitForTimeout(500);
    assert.equal(await page.locator('.emacs-markdown-diagram').count(), 2);
    assert.deepEqual(errors, []);
    const offline = await offlinePage(browser, );
    await offline.route('https://**/*', route => route.abort());
    await offline.setContent(html);
    await offline.waitForSelector('.emacs-markdown-render-error');
    await offline.waitForSelector('.emacs-markdown-diagram svg');
    assert.equal(await offline.locator('code.language-mermaid').first().isVisible(), false);
    const layout = await offlinePage(browser, );
    await layout.setContent('<!doctype html><html><head><style>' + asset('markdown-theme.css') +
      '</style></head><body>' + render('```mermaid\n' + subgraphs + '\n```') +
      '<script>' + asset('markdown-theme.js') + '</script></body></html>');
    for (const width of [1100, 420]) {
      await layout.setViewportSize({width, height: 900});
      for (const theme of ['dark', 'light']) {
        const previous = await layout.locator('.emacs-markdown-diagram svg').getAttribute('id').catch(() => null);
        const previousTheme = await layout.evaluate(() =>
          document.documentElement.getAttribute('data-emacs-markdown-theme') || 'dark');
        await layout.evaluate(theme => document.documentElement.setAttribute('data-emacs-markdown-theme', theme), theme);
        if (previous && previousTheme !== theme) await layout.waitForFunction(id =>
          document.querySelector('.emacs-markdown-diagram svg')?.id !== id, previous);
        await checkSubgraphSpacing(layout);
      }
    }
    const statePage = await offlinePage(browser, );
    await statePage.setContent('<!doctype html><html><head><style>' + asset('markdown-theme.css') +
      '</style></head><body>' + render('```mermaid\n' + states + '\n```') +
      '<script>' + asset('markdown-theme.js') + '</script></body></html>');
    for (const width of [1100, 420]) {
      await statePage.setViewportSize({width, height: 1100});
      for (const theme of ['dark', 'light']) {
        await statePage.waitForSelector('.emacs-markdown-diagram svg');
        const previous = await statePage.locator('.emacs-markdown-diagram svg').getAttribute('id');
        const previousTheme = await statePage.evaluate(() =>
          document.documentElement.getAttribute('data-emacs-markdown-theme') || 'dark');
        await statePage.evaluate(theme => document.documentElement.setAttribute('data-emacs-markdown-theme', theme), theme);
        if (previousTheme !== theme) await statePage.waitForFunction(id =>
          document.querySelector('.emacs-markdown-diagram svg')?.id !== id, previous);
        await checkStateLabels(statePage);
      }
    }
    const d2Page = await offlinePage(browser, );
    const d2Markdown = '```d2\nclient -> server: request\n```\n\n```d2\na ->\n```\n\n```d2\nqueue -> worker\n```';
    const d2Html = '<!doctype html><html><head><style>' + asset('markdown-theme.css') +
      '</style></head><body><article>' + render(d2Markdown) + '</article><script>' +
      asset('markdown-theme.js') + '</script></body></html>';
    const exportDirectory = mkdtempSync(path.join(tmpdir(), 'markdown-d2-export-'));
    const exportFile = path.join(exportDirectory, 'preview.html');
    writeFileSync(exportFile, d2Html);
    await d2Page.goto(require('node:url').pathToFileURL(exportFile).href);
    async function checkD2() {
      await d2Page.waitForFunction(() => {
        const pictures = [...document.querySelectorAll('.emacs-markdown-d2 img')];
        return pictures.length === 2 && pictures.every(img => img.complete && img.naturalWidth > 0) &&
          document.querySelector('.emacs-markdown-render-error');
      }, null, {timeout: 60000});
      assert.equal(await d2Page.locator('code.language-d2').nth(1).isVisible(), true);
      assert.equal(await d2Page.locator('code.language-d2').first().isVisible(), false);
    }
    await checkD2();
    if (process.argv[3] === '--offline-smoke') {
      console.log('Passed: offline Mermaid, D2, math and highlighting, including a local HTML export.');
      rmSync(exportDirectory, {recursive: true, force: true});
      return;
    }
    const darkPicture = await d2Page.locator('.emacs-markdown-d2 img').first().getAttribute('src');
    assert.ok(decodeURIComponent(darkPicture).includes('client'));
    const fontRule = size => new RegExp('font-size[:=]\\s*[\'"]?' + size + '(?:px|[\'";])');
    assert.match(decodeURIComponent(darkPicture), fontRule(26), 'Small 13px connection labels double');
    assert.match(decodeURIComponent(darkPicture), fontRule(17), 'Default 16px node labels increase by 1px');
    await d2Page.evaluate(() => document.documentElement.setAttribute('data-emacs-markdown-theme', 'light'));
    await d2Page.waitForFunction(src => document.querySelector('.emacs-markdown-d2 img')?.src !== src, darkPicture);
    await checkD2();
    assert.notEqual(await d2Page.locator('.emacs-markdown-d2 img').first().getAttribute('src'), darkPicture);
    await d2Page.locator('article').evaluate((article, content) => { article.innerHTML = content; },
      render(d2Markdown.replace('client -> server', 'client -> updated_server')));
    await checkD2();
    assert.ok(decodeURIComponent(await d2Page.locator('.emacs-markdown-d2 img').first().getAttribute('src'))
      .includes('updated_server'));
    const folded = await offlinePage(browser, );
    const blueSource = 'first: "Stage one with a deliberately long label to check horizontal scrolling" {style.fill: "#DBEAFE"; style.stroke: "#2563EB"; style.font-color: "#172033"; style.font-size: 24}';
    const amberSource = 'second: Stage two {style.fill: "#FEF3C7"; style.stroke: "#D97706"; style.font-color: "#172033"}\n' +
      'second -> third -> fourth -> fifth -> sixth -> seventh -> eighth -> ninth -> tenth';
    const foldedMarkdown = '<details>\n<summary>Editable source</summary>\n\n```d2\n' +
      blueSource + '\n```\n\n```d2\n' + amberSource + '\n```\n\n</details>\n\n' +
      '<details>\n<summary>Broken source</summary>\n\n```d2\na ->\n```\n\n</details>';
    const foldedHtml = render(foldedMarkdown);
    await folded.setContent('<!doctype html><html><head><style>' + asset('markdown-theme.css') +
      '</style></head><body><article>' + foldedHtml + '</article><script>' +
      asset('markdown-theme.js') + '</script></body></html>');
    await folded.setViewportSize({width: 420, height: 900});
    async function checkUnfoldedPictures() {
      await folded.waitForFunction(() => {
        const images = [...document.querySelectorAll('.emacs-markdown-d2 img')];
        return images.length === 2 && images.every(img => img.complete && img.naturalWidth) &&
          document.querySelector('.emacs-markdown-render-error');
      }, null, {timeout: 60000});
      assert.equal(await folded.locator('.emacs-markdown-d2').first().isVisible(), true);
      assert.equal(await folded.locator('.emacs-markdown-render-error').isVisible(), true);
      assert.equal(await folded.locator('details .emacs-markdown-d2').count(), 0);
      assert.equal(await folded.locator('details[open]').count(), 0);
      const pictures = await folded.locator('.emacs-markdown-d2 img').evaluateAll(images =>
        images.map(img => decodeURIComponent(img.src).toLowerCase()));
      assert.ok(pictures[0].includes('stage one'));
      assert.ok(pictures[1].includes('stage two'));
      return pictures;
    }
    let pictures = await checkUnfoldedPictures();
    assert.match(pictures[0], fontRule(25), 'Authored larger 24px labels increase by 1px');
    const firstView = folded.locator('.emacs-markdown-d2').first();
    await folded.waitForFunction(() => {
      const viewport = document.querySelector('.emacs-d2-viewport');
      const img = viewport.querySelector('img');
      return img.getBoundingClientRect().width <= viewport.clientWidth + 1 &&
        img.getBoundingClientRect().width > 0;
    });
    await firstView.getByRole('button', {name: 'Show full-size labels', exact: true}).click();
    assert.equal(await firstView.locator('.emacs-d2-viewport').evaluate(viewport => {
      const img = viewport.querySelector('img');
      return viewport.scrollWidth > viewport.clientWidth &&
        Math.abs(img.getBoundingClientRect().width - img.naturalWidth) < 1;
    }), true, '100% preserves enlarged labels with horizontal scrolling');
    await firstView.getByRole('button', {name: 'Zoom in', exact: true}).click();
    assert.equal(await firstView.locator('.emacs-d2-percent').textContent(), '125%');
    await firstView.getByRole('button', {name: 'Zoom out', exact: true}).click();
    assert.equal(await firstView.locator('.emacs-d2-percent').textContent(), '100%');
    const viewport = firstView.locator('.emacs-d2-viewport');
    await viewport.evaluate(element => { element.scrollLeft = 0; });
    const box = await viewport.boundingBox();
    await folded.mouse.move(box.x + box.width - 30, box.y + 35);
    await folded.mouse.down();
    await folded.mouse.move(box.x + 30, box.y + 35, {steps: 5});
    await folded.mouse.up();
    assert.ok(await viewport.evaluate(element => element.scrollLeft > 0), 'Dragging pans an enlarged diagram');
    await firstView.getByRole('button', {name: 'Fit diagram to width', exact: true}).click();
    await folded.setViewportSize({width: 680, height: 900});
    await folded.waitForFunction(() => {
      const viewport = document.querySelector('.emacs-d2-viewport');
      return Math.abs(viewport.querySelector('img').getBoundingClientRect().width - viewport.clientWidth) < 2;
    });
    const fittedWidth = await firstView.locator('img').evaluate(img => img.getBoundingClientRect().width);
    for (let i = 0; i < 5; i++) {
      await firstView.getByRole('button', {name: 'Fit diagram to width', exact: true}).click();
      assert.ok(Math.abs(await firstView.locator('img').evaluate(img => img.getBoundingClientRect().width) - fittedWidth) < 1);
    }
    await firstView.getByRole('button', {name: 'Open expanded diagram', exact: true}).click();
    const dialog = folded.getByRole('dialog', {name: 'Expanded D2 diagram', exact: true});
    await dialog.waitFor();
    await folded.waitForFunction(() => {
      const viewport = document.querySelector('dialog .emacs-d2-viewport');
      const image = viewport.querySelector('img').getBoundingClientRect();
      return image.width <= viewport.clientWidth + 1;
    });
    const dialogFit = dialog.getByRole('button', {name: 'Fit diagram to width', exact: true});
    const dialogWidth = await dialog.locator('img').evaluate(img => img.getBoundingClientRect().width);
    for (let i = 0; i < 5; i++) {
      await dialogFit.click();
      assert.ok(Math.abs(await dialog.locator('img').evaluate(img => img.getBoundingClientRect().width) - dialogWidth) < 1);
    }
    for (let i = 0; i < 12 && parseInt(await dialog.locator('.emacs-d2-percent').textContent()) < 300; i++) {
      await dialog.getByRole('button', {name: 'Zoom in', exact: true}).click();
    }
    assert.ok(parseInt(await dialog.locator('.emacs-d2-percent').textContent()) >= 300);
    await dialogFit.click();
    const refittedWidth = await dialog.locator('img').evaluate(img => img.getBoundingClientRect().width);
    assert.ok(Math.abs(refittedWidth - dialogWidth) < 1);
    await dialog.getByRole('button', {name: 'Zoom in', exact: true}).click();
    const enlargedWidth = await dialog.locator('img').evaluate(img => img.getBoundingClientRect().width);
    assert.ok(enlargedWidth > refittedWidth, 'Plus after Fit must enlarge instead of shrink');
    await dialog.getByRole('button', {name: 'Zoom out', exact: true}).click();
    assert.ok(await dialog.locator('img').evaluate(img => img.getBoundingClientRect().width) < enlargedWidth);
    await folded.keyboard.press('Escape');
    await folded.locator('dialog').waitFor({state: 'detached'});
    assert.equal(await folded.locator('dialog').count(), 0);
    const tallView = folded.locator('.emacs-markdown-d2').nth(1);
    assert.equal(await tallView.locator('.emacs-d2-viewport').evaluate(viewport =>
      viewport.clientHeight >= viewport.querySelector('img').getBoundingClientRect().height - 1), true,
    'Inline height must not be restricted');
    await tallView.getByRole('button', {name: 'Open expanded diagram', exact: true}).click();
    await folded.waitForFunction(() => {
      const viewport = document.querySelector('dialog .emacs-d2-viewport');
      const img = viewport.querySelector('img');
      return img.complete && img.getBoundingClientRect().height > viewport.clientHeight &&
        img.getBoundingClientRect().width <= viewport.clientWidth + 1;
    });
    await folded.getByRole('button', {name: 'Close', exact: true}).click();
    await folded.locator('dialog').waitFor({state: 'detached'});
    await firstView.getByRole('button', {name: 'Show full-size labels', exact: true}).click();
    await firstView.getByRole('button', {name: 'Zoom in', exact: true}).click();
    await folded.emulateMedia({media: 'print'});
    assert.equal(await firstView.locator('.emacs-d2-tools').isVisible(), false);
    assert.equal(await firstView.locator('.emacs-d2-viewport').evaluate(viewport => {
      const style = getComputedStyle(viewport);
      const canvas = viewport.querySelector('.emacs-d2-canvas');
      return style.overflow === 'visible' && style.maxHeight === 'none' &&
        canvas.querySelector('img').getBoundingClientRect().width <= viewport.clientWidth + 1;
    }), true, 'Printing must fit the paper width and remove scroll clipping regardless of zoom');
    const pdf = await folded.pdf({format: 'A4', printBackground: true, margin: {top: '12mm', bottom: '12mm', left: '12mm', right: '12mm'}});
    assert.equal(pdf.subarray(0, 4).toString(), '%PDF');
    await folded.emulateMedia({media: 'screen'});
    assert.equal(await firstView.locator('.emacs-d2-percent').textContent(), '125%');
    assert.ok(pictures[0].includes('#162b45'));
    assert.ok(pictures[1].includes('#332819'));
    assert.ok(pictures.every(svg => svg.includes('#e6edf3') && !svg.includes('#172033')));
    await folded.locator('summary').first().click();
    assert.equal(await folded.locator('code.language-d2').first().isVisible(), true);
    assert.equal((await folded.locator('code.language-d2').first().textContent()).trim(), blueSource);
    await folded.locator('summary').first().click();
    const darkSource = await folded.locator('.emacs-markdown-d2 img').first().getAttribute('src');
    await folded.evaluate(() => document.documentElement.setAttribute('data-emacs-markdown-theme', 'light'));
    await folded.waitForFunction(src => document.querySelector('.emacs-markdown-d2 img')?.src !== src, darkSource);
    pictures = await checkUnfoldedPictures();
    assert.ok(pictures[0].includes('#dbeafe') && pictures[0].includes('#172033'));
    assert.ok(pictures[1].includes('#fef3c7'));
    await folded.locator('article').evaluate((article, content) => { article.innerHTML = content; }, foldedHtml);
    await checkUnfoldedPictures();
    await offline.setContent(d2Html);
    await offline.waitForSelector('.emacs-markdown-render-error');
    await offline.waitForSelector('.emacs-markdown-d2 img');
    assert.equal(await offline.locator('code.language-d2').first().isVisible(), false);
    rmSync(exportDirectory, {recursive: true, force: true});
    // Exercise Livedown's real socket callback and legacy highlightBlock API.
    const directory = mkdtempSync(path.join(tmpdir(), 'markdown-browser-'));
    const preview = path.join(directory, 'preview.md');
    const source = '<style>\n' + asset('markdown-theme.css') + '\n</style>\n<script>\n' +
      asset('markdown-theme.js', true) + '\n</script>\n\n' + markdown + '\n\n```mermaid\n' + subgraphs +
      '\n```\n\n```d2\nclient -> server\n```';
    writeFileSync(preview, source);
    const portServer = require('node:net').createServer();
    await new Promise(resolve => portServer.listen(0, '127.0.0.1', resolve));
    const port = portServer.address().port;
    await new Promise(resolve => portServer.close(resolve));
    function launchServer() {
      return spawn(process.execPath,
        [path.join(__dirname, 'my-markdown-server.cjs'), 'start', preview, '--port', String(port), '--livedown', realpathSync(process.argv[2]), '--assets', cacheInfo.store, '--verbose'],
        {env: {...process.env, CHOKIDAR_USEPOLLING: '1', CHOKIDAR_INTERVAL: '100'}});
    }
    function ready(server) {
      return new Promise((resolve, reject) => {
        const timeout = setTimeout(() => reject(new Error('Preview did not start')), 10000);
        server.stdout.on('data', chunk => {
          if (String(chunk).includes('markdowning started')) { clearTimeout(timeout); resolve(); }
        });
        server.once('error', reject);
      });
    }
    let server = launchServer();
    try {
      await ready(server);
      const live = await offlinePage(browser, );
      const liveErrors = [];
      live.on('pageerror', error => liveErrors.push(error.message));
      await live.goto('http://localhost:' + port);
      await live.waitForSelector('.emacs-markdown-diagram svg', {timeout: 60000});
      await live.waitForSelector('code.language-javascript .hljs-keyword');
      await checkSubgraphSpacing(live);
      await live.waitForSelector('.emacs-markdown-d2 img', {timeout: 60000});
      assert.equal(await live.evaluate(() => typeof window.hljs.highlightBlock), 'function');
      writeFileSync(preview + '.new', source.replace('A[Edit]', 'A[Updated]') + '\n\nUpdate complete\n');
      renameSync(preview + '.new', preview);
      await live.locator('.emacs-markdown-diagram').filter({hasText: 'Updated'}).waitFor({timeout: 30000});
      assert.deepEqual(liveErrors, []);
      await live.evaluate(() => { window.oldPreviewPage = true; });
      const stopped = new Promise(resolve => server.once('exit', resolve));
      server.kill();
      await stopped;
      await live.getByRole('status').filter({hasText: 'reconnecting'}).waitFor();
      writeFileSync(preview, source + '\n\nRestarted preview\n');
      server = launchServer();
      await ready(server);
      await live.getByText('Restarted preview', {exact: true}).waitFor({timeout: 30000});
      await live.waitForFunction(() => window.oldPreviewPage === undefined && Boolean(window.emacsMarkdownServerToken));
      await live.waitForSelector('.emacs-markdown-diagram svg', {timeout: 60000});
      assert.deepEqual(liveErrors, []);
    } finally {
      server.kill();
      rmSync(directory, {recursive: true, force: true});
    }
    if (process.argv[3]) {
      const source = readFileSync(process.argv[3], 'utf8');
      const documentPage = await offlinePage(browser, );
      await documentPage.setContent('<!doctype html><html><head><style>' + asset('markdown-theme.css') +
        '</style></head><body>' + render(source) + '<script>' + asset('markdown-theme.js') + '</script></body></html>');
      const count = await documentPage.locator('code.language-mermaid').count();
      await documentPage.waitForFunction(count =>
        document.querySelectorAll('.emacs-markdown-diagram svg').length +
        document.querySelectorAll('.emacs-markdown-render-error').length >= count, count, {timeout: 120000});
      const errors = await documentPage.locator('.emacs-markdown-render-error').count();
      if (errors) console.error(await documentPage.locator('.emacs-markdown-render-error').allTextContents());
      assert.equal(await documentPage.locator('.emacs-markdown-diagram svg').count() + errors, count);
      for (const notice of await documentPage.locator('.emacs-markdown-render-error').all()) {
        assert.equal(await notice.evaluate(element => !element.previousElementSibling.hidden), true);
      }
      for (const language of ['json', 'sh']) {
        const codes = documentPage.locator('code.language-' + language);
        for (const code of await codes.all()) {
          // A shell block of bare custom command names may have no Bash
          // keywords/strings to color, but must still reach the highlighter.
          await documentPage.waitForFunction(element => element.classList.contains('hljs'),
            await code.elementHandle(), {timeout: 30000});
          if (language === 'json') assert.ok(await code.locator('span[class^="hljs-"]').count());
        }
        console.log('Document highlighted ' + language + ' blocks: ' + await codes.count());
      }
      console.log('Document Mermaid diagrams rendered: ' + (count - errors) + '/' + count +
        '; readable source fallbacks: ' + errors);
    }
    console.log('Passed: Mermaid, D2, math, highlighting, invalid source, theme change, live replacement, singleton, offline rendering with remote requests blocked.');
  } finally { await browser.close(); }
})().catch(error => { console.error(error); process.exitCode = 1; });
