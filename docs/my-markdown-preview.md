# Emacs Markdown Preview and HTML Export

Documentation updated for extended rendering on 2026-12-17.

## What the feature does

`markdown-preview` uses Livedown's UI/parser through a local preview wrapper. It prefers embedded xwidget WebKit when available in the current graphical Emacs frame and otherwise opens an external browser. Edits update automatically after a short idle delay; saving refreshes immediately.

HTML exports use the same Markdown parser and plugins as Livedown. Preview and export include tables, embedded Nerd Font symbols, dark/light styling and a theme chooser. Dark is the initial default; a previously saved browser choice can override it.

This is local configuration layered onto `markdown-mode`, not a separate Markdown major mode. It does not require Eglot or Tree-sitter. It does not enable or replace `markdown-live-preview-mode`.

## Files and initialization

| File | Purpose |
|---|---|
| `~/emacstools/my-markdown-preview.el` | Emacs commands, browser selection, live updates, export integration |
| `~/emacstools/my-markdown-render.cjs` | Shared parser/export using Livedown's Markdown dependencies |
| `~/emacstools/my-markdown-server.cjs` | Local live-preview server and cached asset route |
| `~/emacstools/my-markdown-assets.py` | On-demand installer, cache verification and atomic updates |
| `~/emacstools/my-markdown-build.cjs` | Builds the self-contained runtime and embeds math fonts |
| `~/emacstools/my-markdown-preview-tests.el` | ERT regression checks |
| `~/emacstools/assets/nerd-symbols.woff2` | Compressed Symbols Nerd Font embedded in HTML |
| `~/emacstools/assets/markdown-theme.css` | Dark/light colors, typography, tables and chooser layout |
| `~/emacstools/assets/markdown-theme.js` | Theme persistence, reload handling and scroll visibility |
| `~/emacstools/assets/markdown-theme-controls.html` | Native Dark/Light radio controls |
| `~/.emacs` | Loads the integration |
| `~/Documents/codex/emacs/my-markdown-preview.md` | This documentation |

The initialization entry is:

```elisp
(load-file "~/emacstools/my-markdown-preview.el")
```

The older `~/emacstools/livedown.el` is not required. The personal Node server reuses the installed Livedown parser, UI and libraries, serves the offline cache on the same loopback port, and broadcasts edits to connected preview pages. No shell command is constructed. Loading the Emacs module only defines commands and bindings; it does not install or download renderer packages.

## Diagrams, math and highlighted code

Live preview and standalone HTML exports now render these common extensions:

| Source | Result |
|---|---|
| Fenced `d2` | Declarative diagrams rendered locally with D2.js/WebAssembly |
| Fenced `mermaid` | Flowcharts, sequence/class/state diagrams, ER diagrams, Gantt charts and other Mermaid diagrams |
| Fenced `math`, `latex` or `tex` | Display equations rendered with KaTeX |
| `$x^2$` / `$$x^2$$` in prose | Inline / display math |
| Fenced `python`, `bash`, `javascript`, `json`, `cpp`, etc. | Syntax highlighting for languages in highlight.js's common browser bundle (`sh`/`bash`/`shell` use Bash) |

For example:

````markdown
```mermaid
flowchart LR
    A[Edit Markdown] --> B[Live preview]
    B --> C[Export HTML]
```

```d2
direction: right
client -> server -> database
database.shape: cylinder
```

```math
E = mc^2
```

```python
print("Hello")
```
````

D2 graphics are always shown directly in the document. If a D2 fence is inside `<details>`, its graphic appears immediately after the folded section, while the original editable source remains available inside. Multiple graphics retain source order, and rendering errors are also shown outside the fold. Ordinary non-D2 folded sections retain their behavior. The Markdown file is not changed.

For readable D2 text, small labels of 13px or less are doubled (the default connection label goes from 13px to 26px); larger node/container labels increase by 1px (e.g. 16px to 17px, 24px to 25px). The renderer compiles again with these font sizes so boxes and edge routes are measured correctly. D2 images keep their native SVG resolution and open in a viewer fitted to the available width. The view resizes automatically with the window. Use **100%** for the enlarged native label sizes, **− / +** to zoom, **Fit** to return to the overview, and drag or scroll to pan. **Expand** opens a large overlay that fits the diagram width and scrolls vertically; close it with **Close** or Escape. Each diagram has independent zoom, preserved across theme changes. The inline view has no height limit: the document scrolls naturally. Fit always uses the fixed SVG dimensions and available width, so repeated Fit clicks keep the same size, and subsequent +/− actions start from that fitted size. Ctrl+wheel retains its existing page-zoom behavior in xwidget WebKit. These adjustments apply in both themes and exports, without editing the Markdown source or accumulating on repeated updates.

Printing and browser Save as PDF hide the diagram controls and details sections containing only editable D2 source, ignore on-screen zoom, remove all viewport scrolling/clipping, and fit each full diagram to the printable area. The D2 canvas and image widths are reset for print rather than inherited from a zoomed screen view. Diagrams remain vector SVG graphics in the page; the print stylesheet keeps each graph together with a maximum printed height of 240mm. Very tall or dense diagrams may therefore print with smaller labels; larger paper or a separate diagram print is useful when readability at a specific size is required. Chromium A4 PDF output is regression-checked; printer margins and browser print settings can change pagination.

The D2 dark template matches the preview background (`#0d1117`) and uses readable gray labels with muted blue, cyan, violet, amber, green and red categories. Theme overrides style default shapes; a rendering-only adaptation also converts explicit light hex fills, strokes and dark label colors into dark equivalents. Light mode uses the original authored colors. Transparent fills, gradients and other non-hex custom values retain their D2 meaning.

Use a `math` fence for complex TeX: it preserves backslashes and underscores before Markdown parsing. Dollar-delimited prose math passes through Markdown first. Code/diagrams are excluded from prose-math scanning. Unknown fence languages remain ordinary code. Existing tables, task checkboxes, emoji and raw HTML (including `<details>` sections) continue to work. PlantUML, Graphviz and executable notebook blocks are not included.

The browser runtime contains **D2.js 0.4.0**, **Mermaid 12.3.0**, **KaTeX 0.16.25** and **highlight.js 11.11.1**. It is installed into a private versioned cache on first preview use, then served locally. No CDN connection or browser download cache is required for subsequent rendering. JavaScript is required. Diagram source stays in the local browser; no rendering service receives it.

D2 runs in a WebAssembly module worker and requires neither a local D2 executable nor globally installed renderer npm packages. Blocks are self-contained: imports from other local D2 files are not resolved. Generated D2 SVGs are displayed as isolated data-URL images, so their styles and IDs cannot affect other diagrams. D2 needs a browser supporting WebAssembly and module workers. A library load or block-rendering failure leaves the source visible; fenced-block failures also show an error. Mermaid uses strict security mode and KaTeX uses `trust: false`.

Diagrams follow the Dark/Light chooser. Mermaid uses the ELK layout with classic shapes to avoid the overlapping transition labels and distorted self-loops seen in the older state-diagram renderer. Flowcharts reserve extra space above nodes for wrapped subgraph headings, so two-line titles remain fully visible. A DOM observer processes replaced Livedown content, with one observer/library cache per page. Restart the preview and refresh its page after updating the assets; re-export old HTML. Embedded WebKit still needs a sufficiently recent browser engine with JavaScript module support; use the external-browser option if necessary.

## Offline installation and explicit updates

On the first `M-x markdown-preview`, missing Livedown and renderer assets are installed asynchronously into the private cache. Emacs stays responsive. The preview starts automatically when setup succeeds. Subsequent previews reuse an installed Livedown and the verified renderer cache without invoking npm or contacting the network. Nothing downloads merely because Emacs starts, the module loads, a Markdown buffer opens, or an HTML export runs.

Install or refresh explicitly with either:

```text
M-x my/markdown-preview-update-assets
C-c C-c U
```

The binding uses uppercase **U**, as requested. It is local to Markdown mode. Both forms install Livedown 2.1.1 if it is missing, then refresh the supported pinned renderer versions, not arbitrary latest upstream releases. Package pins are maintained with this configuration; npm's lockfile records their resolved dependencies. The installer uses npm with lifecycle scripts, audit and funding requests disabled, then bundles with esbuild-wasm 0.25.12. npm/Node/Python themselves are existing prerequisites and are not installed automatically.

`C-c C-c U` opens `*Markdown Assets*`. It now shows npm package/request logs, the selected Node/npm paths, and an elapsed-time message every 10 seconds while npm runs. npm prefers cached packages and uses shorter registry fetch retries; an install that runs longer than five minutes stops with a registry/DNS/proxy hint. A successful manual refresh restarts all active preview servers on their assigned ports; connected pages reconnect and refresh. With no active preview it just prepares the cache. Stopping a preview while its initial installation runs cancels the pending automatic opening; installation may finish preparing the cache.

The default cache is `${XDG_CACHE_HOME:-~/.cache}/emacs-markdown-preview/`; change `my/markdown-assets-directory` to choose another location. The fallback Livedown installation has its own versioned generation under `livedown/` in this cache. Third-party packages/build scratch directories remain outside Git. The installer publishes a checksummed generation only after all assets are complete, then atomically updates `current.json`. Failed downloads/builds preserve the working generation. Older generations remain available to already-open previews. Concurrent installers are rejected. Only the initial download or an explicit refresh needs internet access.

HTML exports embed the runtime, D2 worker/WASM, math CSS/fonts, library notices and existing Nerd Font/theme assets. They work directly from a local HTML file without the cache, Node, a preview server, or internet on the recipient's machine. This increases HTML size considerably (the browser runtime alone is about 12 MB before base64 encoding). An export with a missing cache asks you to start preview or run `C-c C-c U`; it never installs silently. Images, icons and resources explicitly linked by the document/diagram are not automatically downloaded or embedded; supply local copies for those when sharing offline.

## Renderer validation

Browser regression checks (Playwright with Chromium installed, after preparing the renderer cache):

```sh
node emacstools/my-markdown-render-tests.cjs /absolute/path/to/livedown
```

The suite blocks every non-loopback HTTP/HTTPS request. It checks Mermaid SVG, D2 SVG images and direct local HTML exports, math/fonts/highlighting, folded source visibility, source ordering, dark palette adaptation, authored light-color restoration, label sizing, repeated width-only Fit, zoom after high magnification, unrestricted height, panning, expanded views and PDF printing, syntax failures, live replacement, repeated scripts, real local-server socket/asset routes, and automatic reconnect/page refresh after server loss. A focused WebKit check also verified two successive server restarts. An optional document argument checks its diagrams and JSON/shell fences. Set `MARKDOWN_ASSETS_DIRECTORY` for a non-default test cache.

Real Ctrl+wheel input is checked in Chromium and WebKit. Pass `--wheel-only` for wheel tests without a runtime cache, or `--offline-smoke` for offline renderers and a standalone export. Set `MARKDOWN_TEST_BROWSER=webkit` to select WebKit and optionally `MARKDOWN_TEST_BROWSER_EXECUTABLE` for a custom launcher. These automated browser checks do not establish rendering in the active Emacs WebKit instance.

Cache publication tests never use the network:

```sh
python3 -m unittest discover -s tests -p test_markdown_assets.py -v
```

Eight tests cover read-only missing-cache checks, cache reuse, interrupted-update recovery, corruption repair, retained old generations, concurrent installation, and the private pinned Livedown install. Twenty-two Emacs tests include independent file sessions, buffer reattachment, monitor zoom defaults, manual zoom preservation and stale-source protection, as well as no startup downloads, first-preview installation gating, no export downloads, asynchronous continuation, bindings, live updates and native/page zoom reset. Separate isolated checks verified first-use asset installation and two real concurrent preview servers with distinct ports, per-file restart, buffer reattachment and independent shutdown.

## Requirements and installed tools

Required: `markdown-mode`, Node.js (20 or newer recommended), Python 3, npm and the bundled font/theme assets. Livedown is installed automatically when missing on first preview or `C-c C-c U`; npm is used only for that setup, initial renderer setup and explicit updates. Embedded browsing additionally requires an Emacs build with xwidget WebKit and a graphical frame.

At setup time the installed Livedown was version 2.1.1, located at:

```text
~/.nvm/versions/node/v24.21.0/bin/livedown
```

The executable is discovered through Emacs' executable path, then an NVM installation path, then the private pinned cache if necessary. Node is located beside an existing Livedown executable when possible, then through `executable-find`, then in an NVM installation. This also lets setup start when Livedown is missing and Emacs did not inherit the shell's NVM path.

For preview and export, the renderer resolves the real Livedown executable path and loads `markdown-it` and its task-checkbox, emoji and GitHub-heading plugins from that installation. It supports GitHub-style tables and preserves raw HTML. Livedown is a preview server, so it is not used directly as a stdin-to-HTML converter. The old `/usr/bin/markdown` converter is no longer used by this configuration.

## Start, stop and reload

Open a Markdown buffer and run:

```text
M-x markdown-preview
```

`M-x my/markdown-livedown-preview` starts the same preview directly. The normal `markdown-preview` function is overridden by this integration; its usual keybindings continue to invoke that command.

Each file gets an independent preview session and a free loopback port. The assigned URL appears in the process log when its server is ready. `C-c C-c p` (or `M-x markdown-preview`) on the same file reuses its session and focuses its existing WebKit view when available. Symlinks to the same canonical file share one session.

Closing a source buffer detaches its edit hooks but leaves the preview running with its last rendered content. Reopen that file and run preview again to reattach and update it. Disk edits made while no buffer is attached do not update the snapshot until reattachment. Unsaved buffers use a temporary identity and cannot be reattached after closing unless saved first.

Use `M-x my/markdown-preview-switch` to choose any running preview, `M-x my/markdown-preview-stop` to stop the current file/view (or choose one), and `M-x my/markdown-preview-stop-all` to stop every preview. Explicit stop removes that session’s temporary Markdown copy; exiting Emacs stops all owned servers. Browser buffers can remain open after a stop.

Reload implementation changes with `M-:`:

```elisp
(load-file "~/emacstools/my-markdown-preview.el")
```

Then run `markdown-preview` again from a source buffer if needed. Loading this version over the former single-preview implementation closes its old untracked server; existing sessions created by this version remain managed. Refresh an already-open external browser if it retains an old page. Existing exported HTML must be exported again to receive updated fonts, styles, controls or scripts.

## Browser selection

The default `my/markdown-preview-browser` value is `auto`.

Embedded browsing is selected only when all of these are true:

- The originating frame is graphical.
- Emacs provides the compiled `xwidget-internal` feature.
- The `xwidget` library loads successfully.
- `xwidget-webkit-browse-url` is available.

An autoload or function name alone is not proof of compiled WebKit support. In terminal Emacs, preview uses the external browser.

For embedded browsing, Livedown starts without `--open`. The process filter waits for its verbose “markdowning started on” readiness message and schedules `xwidget-webkit-browse-url` with a new session in the originating frame. Opening is deferred outside the process filter, and callbacks from a stopped/replaced preview are ignored. This avoids navigating before the server is listening or changing the source buffer during startup hook installation.

If opening WebKit raises an error, the code reports it and falls back to `browse-url-default-browser`. When internal browsing is unavailable or explicitly disabled, Livedown starts with `--open` and uses its external browser launcher.

Force external browsing:

```elisp
(setq my/markdown-preview-browser 'external)
```

Restore automatic preference for xwidget:

```elisp
(setq my/markdown-preview-browser 'auto)
```

Restart the preview after changing browser settings. These settings govern `markdown-preview`; `markdown-export-and-preview` retains markdown-mode's ordinary `browse-url-of-file` behavior.

## Complete customization reference

Use `M-x customize-group RET my-markdown-preview RET`, or evaluate settings in Emacs Lisp. Restart the preview to apply startup settings. To persist changes, place them in `.emacs` after the module load or save through Customize.

| Variable | Default | Meaning |
|---|---|---|
| `my/markdown-livedown-program` | Discovered executable, NVM fallback, or `livedown` | Livedown program; also locates its export dependencies |
| `my/markdown-livedown-port` | `0` | Preferred first port; zero chooses a free port, and further sessions always choose free ports |
| `my/markdown-livedown-open-browser` | `t` | Automatically open an embedded/external browser; nil starts only the server |
| `my/markdown-preview-browser` | `auto` | `auto` prefers available graphical xwidget WebKit; `external` always uses the external launcher |
| `my/markdown-nerd-font-file` | `~/emacstools/assets/nerd-symbols.woff2` | WOFF2 file embedded in generated content |
| `my/markdown-assets-directory` | `${XDG_CACHE_HOME:-~/.cache}/emacs-markdown-preview/` | Offline renderer cache; first-use or explicit setup only |
| `my/markdown-webkit-auto-dpi-zoom` | `t` | Adjust embedded WebKit defaults using physical monitor DPI |
| `my/markdown-webkit-dpi-zoom-levels` | `((110 . 1.1) (0 . 1.0))` | DPI thresholds and native zoom factors; highest matching threshold wins |

Example:

```elisp
(setq my/markdown-preview-browser 'auto
      my/markdown-livedown-open-browser t
      my/markdown-livedown-port 0)
```

Setting automatic opening to nil allows manual navigation to the URL. There is no separate “force internal even when unsupported” option.

## Automatic update behavior

Preview uses a hidden temporary sibling file named `.emacs-livedown-*.md` in the source buffer's `default-directory`. Keeping it beside the source allows Livedown's relative image/resource paths to resolve from that directory. The directory must be local and writable; remote/TRAMP directories are rejected. Unsaved buffers work if their default directory meets those requirements.

The preview copy includes the complete widened source buffer, theme controls, embedded font CSS, styling/scripts and a small configuration pointing to the local cached runtime. Large renderer libraries are served separately and are not rewritten on each edit. It does not save or modify the original Markdown buffer. The file need not be saved before previewing edits.

- `after-change-functions` schedules an update after 0.4 seconds of Emacs idle time. Further edits reset that timer.
- `after-save-hook` performs an immediate update and cancels a pending timer.
- Content is written completely to a staging file in the same directory, then renamed over the watched preview copy.
- Staging files are removed after success or failure. A failure before replacement leaves the last complete preview file intact.

Atomic replacement prevents the browser from receiving an empty/truncated copy during a large rewrite, especially because the embedded font makes the preview copy relatively large.

Livedown's older native watcher could stop detecting changes after an inode replacement. Its process therefore receives these environment settings:

```text
CHOKIDAR_USEPOLLING=1
CHOKIDAR_INTERVAL=100
```

These settings apply to the child process, not Emacs' global environment. Polling the single preview path detects repeated atomic replacements. Watcher polling is separate from the 0.4-second source edit delay.

Before starting or restarting preview, an externally changed file is reloaded if its Emacs buffer has no unsaved edits. Modified buffers retain their edits; the minibuffer reports that preview uses unsaved content if the saved file changed too. This avoids continuing to preview old buffer text after a diagram was fixed on disk.

The original Markdown file is never overwritten by these preview updates. If you stop the preview, its source hooks and timer are removed. Browser disconnection does not itself stop the server; reopening the URL reconnects it.

## Connection loss and server restart

The local preview client explicitly retries disconnected connections without a retry limit. A status notice says “Preview disconnected — reconnecting…” while the server is unavailable. It reconnects when the server returns on the same port. Each server run has a new session token; reconnecting to a new run reloads the document automatically so old renderer singletons and scripts do not survive a server/cache update. The page remains open when an older Livedown server sends its shutdown event.

This restores the browser connection, not unsaved editor text. If a parser error refers to an identifier already corrected on disk, restart preview with an unmodified source buffer to pick up the external fix; review/replace the old identifier yourself if the buffer contains unsaved edits. No unsaved changes are discarded automatically.

## Dark/light theme chooser

The chooser is pinned to the top-left corner, with extra space above document content. It is visible at the top of the page, hides as soon as you scroll below the top, and reappears when you return to the very top.

The controls are native Dark/Light radio buttons. Dark is the default when there is no saved choice. JavaScript stores your selection under the browser local-storage key `emacs-markdown-theme`, retains it across live updates and removes duplicate controls. It moves the active chooser outside Livedown's replaced article so the toolbar survives content refreshes.

The scroll listener uses the window's vertical scroll offset and the control's `hidden` attribute. CSS explicitly honors that attribute even though the chooser normally uses flex layout.

Theme colors cover page backgrounds, body text, links, code, syntax highlighting, tables, borders and blockquotes. The chooser is hidden when printing.

CSS `:has()` selectors allow theme switching through the native controls even without the theme script in browsers supporting that selector. JavaScript supplies persistence and automatic scroll hiding; those extras are unavailable when scripts are blocked. Browsers without `:has()` require the JavaScript path to switch colors.

Both JavaScript-enabled and CSS-only Dark → Light → Dark switching were checked in headless Firefox. This does not guarantee identical behavior on every embedded WebKit version. If a page has old controls after an update, restart the preview and refresh it.

## Nerd Font icons and portable export

Private-use characters such as ``, `` and `` require a font containing those glyphs. Installing the font only in Emacs or WSL does not make it available to a separate Windows browser.

The integration embeds the WOFF2 font as a base64 `data:font/woff2` URL in `@font-face`. The CSS font family is `Emacs Nerd Symbols`, restricted to private-use Unicode ranges. Regular prose and code use system/monospace fallback fonts; the Nerd Font supplies the icons. Code elements also include the icon font in their stack.

The local WOFF2 asset was generated from `~/.local/share/fonts/NFM.ttf` (Symbols Nerd Font Mono). Its glyph map was checked for every breadcrumb icon. Font CSS is cached by path and modification time; changing the font file invalidates that cache.

Exported HTML contains the font, CSS, controls, scripts and offline renderer runtime, so the recipient needs neither a Nerd Font installation nor renderer downloads. Images and linked documents are not embedded automatically and still need their normal paths/resources. The embedded font also increases output size.

## Export commands

| Command | Result |
|---|---|
| `M-x markdown-export` | Export HTML, normally beside the source with `.html` extension |
| `M-x markdown-export-and-preview` | Export, then open the HTML through markdown-mode's browser handling |
| `M-x markdown-standalone` | Generate standalone HTML in an output buffer |
| `M-x markdown-preview` | Start the Livedown live preview instead of static export |

`markdown-command` is set to `my/markdown-render`; `markdown-command-needs-filename` is nil. Rendering accepts a buffer region on stdin and writes HTML into markdown-mode's output buffer.

An around-advice on `markdown-standalone` adds the embedded font/theme to `markdown-xhtml-header-content` and the controls to `markdown-xhtml-body-preamble`, preserving existing configured content. Export continues to use markdown-mode's normal file handling. The live-preview promise not to save the source applies to the Livedown preview; export uses markdown-mode's own save/restore behavior.

## Xwidget WebKit navigation

Select the xwidget window before using its keys. The integration adds direct bindings for page movement, avoiding dependence on global scrolling remaps. Both shifted-space event forms are covered.

| Action | Keys |
|---|---|
| Page down | `SPC`, `C-v`, `PageDown` |
| Page up | `Backspace`, `M-v`, `Shift-SPC`, `PageUp` |
| Top of page | `M-<` |
| Bottom of page | `M->` |
| Previous webpage | `b` |
| Next webpage | `f` |
| Reload | `r` |
| Open a URL | `g` |
| Search within the page | `C-s` / `C-r` |
| Zoom in / out | `+` / `-`, `C-<wheel-up>` / `C-<wheel-down>` |
| Reset zoom to monitor default | `0` |

Ctrl+wheel zooms the WebKit page, including the legacy Ctrl+mouse-4/5 event forms. GTK/WebKit can consume wheel events before the Emacs keymap; the page therefore also handles Ctrl+wheel directly, cancels the scrolling action, and applies page zoom. Unmodified wheel events keep ordinary scrolling, including inside diagram viewports. The personal `0` binding clears the in-page fallback and restores the native monitor-default zoom (100% on ordinary monitors, 110% on higher physical DPI). In ordinary Emacs editing buffers, use `C-x C-0` to reset text scaling. Stock Emacs only binds `+` and `-`. Zoom changes are tracked independently for each newly opened WebKit view, with a 10% lower limit. WebKit does not inherit Emacs font sizing: the integration uses `my/device-font-monitor-info` to choose 110% default zoom from 110 physical DPI upward, otherwise 100%. WebKit does not inherit Emacs font scaling; using effective DPI here could cancel the needed zoom on a scaled 4K monitor. The existing font monitor-change detection updates visible views and preserves extra manual zoom; no extra timer is created. Disable `my/markdown-webkit-auto-dpi-zoom` or customize `my/markdown-webkit-dpi-zoom-levels` to change this. Run `M-x my/markdown-webkit-refresh-dpi` to reapply changed settings immediately. For a view opened before this integration was loaded, its prior zoom is unknown; the first reset opens the same URL in a fresh view at the monitor default, retaining the old buffer. Subsequent resets in tracked views preserve the current page and navigation history. Reload the module to install the keys and reset integration. Kill the old preview xwidget buffer and start `markdown-preview` again to load the page-side wheel handler. External browsers can use Ctrl+0 to clear both their native zoom and the fallback. Printing ignores the in-page zoom.

Page-up bindings explicitly call `xwidget-webkit-scroll-down`; page-down bindings call `xwidget-webkit-scroll-up`. These names follow Emacs scrolling terminology: moving the content down reveals an earlier part of the page.

The direct bindings are installed after `xwidget` loads and also apply to existing xwidget buffers after reloading this module. Browser edit/input modes or desktop key interception can affect delivery of a shortcut; Backspace and PageUp are useful alternatives. Use `C-h k` in the xwidget buffer to inspect a delivered key's binding.

## Logs and troubleshooting

Each session has a process buffer named `*Markdown Livedown:ID*` for server output and errors. Its process is named `markdown-livedown-ID`. The minibuffer reports starts, reuse, stopped processes and embedded-browser fallback errors. Owned servers do not ask for confirmation when Emacs exits.

| Symptom | Check / action |
|---|---|
| Preview still invokes `markdown` | Reload this module, then invoke `markdown-preview` again |
| Missing Livedown or Node | Run `C-c C-c U` to install Livedown into the private cache; check Node/npm and Emacs' executable path |
| Preview does not open in Emacs | Confirm a graphical frame, compiled `xwidget-internal` support and browser setting `auto`; inspect the process log for startup errors |
| Want an external browser | Set browser to `external`, then restart the preview |
| Browser opens too early | Current internal path waits for Livedown's readiness message; reload and restart |
| Preview goes blank or stops updating | Reload and restart so atomic writes, save hooks and polling are active; inspect the log |
| Preview stops when switching to another file's preview | Only one source is previewed at a time by design |
| Saving does not update | Check `after-save-hook` in the source buffer and restart the preview to reinstall current hooks |
| Temporary file cannot be created | The source buffer's local default directory must be writable |
| Port already occupied | Choose another port and restart; the personal wrapper reports a bind error and does not stop unrelated servers |
| Icons appear as boxes | Re-export/restart using this module and confirm the WOFF2 asset exists; inspect browser font loading if necessary |
| Old theme chooser remains | Restart the preview and refresh the page; regenerate existing exports |
| Chooser disappears while reading | Expected: scroll all the way to the top to show it |
| Page-up shortcut fails | Reload the module for direct bindings, select the xwidget window, or use Backspace/PageUp |

## Validation and maintenance

Run the regression suite:

```sh
emacs -Q --batch -l /home/mp/emacstools/my-markdown-preview-tests.el
```

The test file runs ERT and exits Emacs. The latest run passed fifteen tests, including per-view zoom reset and the fallback for existing views, as well as table/icon/font HTML, unsaved preview content and save hooks, font caching, atomic publication, keeping the previous preview after a failed update, automatic browser selection, readiness detection and fallback after a WebKit opening error. Browser dispatch tests use mocked opening functions; they do not establish actual embedded WebKit rendering quality.

Additional checks performed during implementation:

- Five consecutive live updates over Livedown's HTTP/socket connection after atomic replacements, with polling enabled and no empty frames.
- Headless Firefox Dark → Light → Dark switching, both with and without the theme script.
- Presence of all breadcrumb icon code points in the embedded WOFF2 font.
- Explicit xwidget keymap bindings for Meta-v, both Shift-Space forms and PageUp.

Follow the repository backup policy: clean tracked files are recoverable from Git; back up uncommitted changes and existing files outside Git before replacing them. Code backups belong in `~/emacstools/backup/`, documentation backups in `~/Documents/codex/emacs/backups/`. Avoid leaving stale `.elc` files beside edited source; use temporary copies for compilation checks.
