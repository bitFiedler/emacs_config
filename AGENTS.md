# Agent instructions and personal Emacs preferences

These instructions apply to this repository. They record the owner's preferences from the configuration work through 26 November 2026. Follow newer explicit requests when they change a preference. Check the actual configuration before treating a recorded setting as current.

## Working together

- Complete authorized work and routine verification without repeatedly asking for confirmation. Ask when a required choice is missing or an overwrite decision is needed.
- Give concise progress updates and a practical final result. Explain relevant limitations honestly, especially GUI versus terminal behavior.
- When a configuration change needs reloading, provide the smallest working command for the active Emacs session, usually an expression entered with `M-:`. Avoid requiring a restart when a targeted reload works.
- Preserve unrelated settings and the user's own changes. Keep commits focused and report what was committed. Push only when explicitly requested; report authentication failures clearly.

## Git and backups — latest preference

- Git history is the recovery copy for **tracked files whose current contents match HEAD**. Do not make an extra backup before routine edits to those files.
- Before replacing an existing file with **uncommitted changes**, make a separate backup. This includes staged changes as well as unstaged edits: compare against HEAD, not just the index.
- Before replacing an existing **untracked file or a file outside Git**, make a backup. Newly created files do not need a pre-creation backup.
- Resolve a live configuration symlink to its real target when checking Git state. Edit the repository target once and preserve the live symlink.
- Configuration/code backups belong in `~/emacstools/backup/`. Documentation backups belong in `~/Documents/codex/emacs/backups/`. Keep backups out of Git. Remove existing backups only when requested.
- The installer is a separate deployment workflow: conflicting older local files need its backup/skip/cancel decision and recoverable journal. Keep that protection, including preservation of newer edits during recovery.

## Repository and installation

- `~/sourcen/emacs_config` is the authoritative configuration checkout. Live `~/.emacs`, `~/.emacs.d/early-init.el`, personal modules and assets are linked to it by `install.py`.
- Keep `~/emacstools` and `~/.emacs.d` as real directories; link individual personal files. They also contain local packages, upstream checkouts and runtime data.
- Keep an existing `~/.emacs.d/custom.el` local. Seed it as a regular copy only when missing. Promote intentionally shared Customize preferences into tracked configuration rather than replacing device-local settings automatically.
- Use Python for installation/recovery tools. Support dry runs, missing directory creation, repeatable installation, explicit overwrite decisions and rollback to original destinations.
- Never deploy automatically as part of merely editing or testing the installer. Test installation and recovery using temporary home directories.
- Track personal settings, integrations, extensions, tests and documentation. Obtain third-party Emacs libraries from package archives or upstream Git repositories; do not vendor their implementations unnecessarily.
- The owner requested `emacstools/emacs-libvterm` and `emacstools/emacs-lsp-booster` as pinned Git submodules. Temporarily source emacs-lsp-booster from the owner’s fork `bitFiedler/emacs-lsp-booster`, branch `bugfix/Issue/43`, until issue #43’s fix is merged upstream; keep the original repository as local `upstream`. Keep third-party sources in those submodules, build artifacts ignored, and Linux/macOS build/install instructions current. `build-native.py` builds the latest Savannah `emacs-31` branch from an external verified checkout (reuse `~/sourcen/emacs` etc.; preserve untracked prepare.sh, refuse tracked edits/divergent history), uses detached build worktrees and user-local versioned prefixes with recoverable activation links, prepares missing apt/Homebrew prerequisites, installs missing rustup through apt on Linux (official user-local bootstrap on macOS) and prepares stable Rust/Cargo, deploys these native dependencies through the existing recoverable installer, and installs the bundled fonts with the font installer. Preserve read-only dry runs and build-only deployment exclusions; do not run real setup while editing/testing it.
- The legacy `emacstools/ascii-table.el` is also explicitly bundled at the owner's request. Preserve its upstream attribution, GPL-2.0-or-later notice and accompanying license; the personal wrapper keeps the 0–255/read-only/`q` behavior.
- Fonts are an explicit exception: keep the fonts used by this config, preview WOFF2, original licenses, attribution and checksums in the repository for easy setup on new devices.
- Keep package trees, compiled Lisp/native artifacts, caches, histories, sessions, credentials, autosaves and backups out of Git. Preserve existing upstream source checkouts.
- `legacy/` is historical personal material, not part of automatic startup or installation.

## Documentation and validation

- Update `readme.md` when changing behavior, shortcuts, options, dependencies or installation. It is the consolidated customization/module reference, based on `emacs-customizations-and-modules.md`.
- For C/C++ compiler databases, prefer Bear for Make-based projects and CMake native export with `-DCMAKE_EXPORT_COMPILE_COMMANDS=ON` for CMake projects. Linux Kbuild database generation is an optional alternative, not the default workflow.
- General Eglot setup, public open-source references and generic native/Docker examples may be documented under this repository's `docs/`. Keep private registry names, internal project paths and deployment examples in the internal documentation folder.
- Keep internal project deployment guides and examples outside this repository: use `~/Documents/codex/emacs/` for guides and `~/Documents/codex/emacs/docs/examples/<project-name>/` for examples. Use the actual project name (for example `usb-ibb-driver`), distinguishing it from container mount paths (such as `/usb-ibb`).
- Keep personal Emacs/editor guides and examples out of the LEO project documentation; they belong in `~/Documents/codex/emacs/`. Whenever changing a project `.dir-locals.el`, `.shell-call-check.json` or `.shellcheckrc`, refresh the corresponding internal `docs/examples/<project-name>/` copy in the same task (backing up previous examples first).
- Maintain focused guides under `docs/` when their feature changes. The user's documentation folder is `~/Documents/codex/emacs`, not `~/.codex`; follow the backup rule for files outside Git.
- Keep this preferences file aligned with explicit preference changes; detailed implementation and command inventories belong in the README/guides.
- Test the behavior affected by a change. For installer/recovery changes, use `python3 -m unittest discover -s tests -v`. Emacs modules have their own ERT suites, normally run separately because some exit Emacs themselves.
- Do not load the full live init for automated checks: it can install packages, start services or reconnect language servers. Use isolated `emacs -Q --batch` checks and selected module loads.
- Verify terminal-specific changes in a real isolated `emacs -nw` session where practical. Distinguish configuration tests from actually observing GUI glyph rendering.
- Update affected `export-manifest.json` entries when their exported source changes. The installer selects personal files directly; the export manifest is a provenance record, not a package lockfile.

## Devices, fonts and appearance

- The recorded build is GNU Emacs 31.1.50, revision `bcfc4e7e1973`, with PGTK, HarfBuzz, tree-sitter, native compilation and Xwidgets support. Verify capabilities rather than assuming them on another build.
- The config is shared between `mp-linux` (Pop!_OS) and `N900D9658` (Debian/WSL2). Device differences should be configurable and detected rather than maintained as divergent copies.
- Current GUI font sizes in `my-device-font.el` are JetBrains Mono **11 pt on mp-linux**, **9 pt on N900D9658**, and 11 pt fallback. Keep these as fallback values. Prefer monitor DPI by default: below 110 → 11 pt, 110–139 → 12 pt, 140+ → 13 pt (automatic sizes capped at 13 pt by preference); thresholds, enablement and monitor polling are configurable. Recalculate per graphical frame when its dominant monitor changes; terminals remain untouched.
- Keep GUI and terminal colors as similar as the display supports. Use capability checks for truecolor/256-color/limited-color behavior. Terminal font choice and transparency belong to the terminal application.
- Main text should be neutral gray, not yellowish (`#B8B8B8` in the config). The configured graphical background opacity is **87**.
- Match line-number, minibuffer and breadcrumb backgrounds to the editor. Avoid bright boxes or mismatched background slabs. Do not describe a face color blend as independent transparency.
- Show line numbers in editing buffers, including plain-text/dotfiles; exclude Helm and other utility interfaces. Ordinary buffer cycling should focus on editing buffers rather than transient Helm buffers.

## Ligatures

- Org ligatures must preserve surrounding line colors/weight. Never shape leading heading stars or override hidden-marker/bullet styling, including Org Superstar composition.
- In every mode, ligatures inside comments and strings must keep their normal syntax color/weight, never the special light-gray/bold operator face. Recognize comment/string syntax and comment/documentation/string faces, including inherited faces.
- C/C++ comments, including `/* ... */` and repeated-star banners, should have no ligatures, ligature styling or arrow gaps by default. Preserve their normal syntax colors and ligatures in code.
- Keep the **full** configured JetBrains Mono ligature set. The temporary arrows-only experiment was reverted.
- Style configured ligature sequences **bold, light gray `#D0D0D0`**. Pure white was tried and softened. Keep the color/weight customizable.
- Preserve this appearance after Eglot semantic fontification; do not disable semantic highlighting or code actions to achieve it.
- Keep the configurable display-only arrow gap, currently **0.2 character widths**, for expressions such as `->r`. Preserve the actual source characters, copying, searching and saved file contents.
- Use the installed `ligature` library or existing `~/emacstools/ligature.el` checkout. The init's explicit Git recipe supports machines without either. Keep upstream code external.

## Bookmarks

- Bookmark backgrounds should cover the whole line to the window edge by default. Keep this configurable with `my/bookmark-highlight-full-line`; refreshing must update existing and persistent bookmarks without moving text or markers.
- Preserve the existing orange (`DarkOrange1`, standard RGB `#FF7F00`) and subtle hl-line-like tint rather than a large opaque highlight. Resolve RGB colors before terminal palette approximation.
- Use the actual Nerd Font ribbon **nf-fa-bookmark, U+F02E** in left margins for both graphical and terminal windows. Graphical ribbons use 0.8 height, one-pixel leading padding and a stable four-column gutter; diagnostic trailing spacing is one pixel while Flycheck retains its four-pixel outer safety padding; preserve the existing compact terminal layout. Reserve graphical slot one for bookmarks (empty when absent), with the single diagnostic/status icon always in slot two. Invert only slot two when that line has multiple diagnostic findings, retaining its highest-severity glyph; keep the bookmark unchanged. Match the empty slot to the bookmark glyph pixel width so toggling does not move the status. Remove old BM fringe strings on reload. Use Nerd Font margin icons for Flycheck and Eglot/Flymake too; native Emacs boundary/wrapping bitmaps are a technical exception. Do not intercept arbitrary third-party fringe producers.
- Terminal markers should be compact: **normal weight, one character column, no extra padding**. Reuse existing left margins. Keep that column stable in editing windows so bookmark addition/removal does not shift code or line numbers.
- Preserve existing margins when marker support is disabled or a window changes to a utility buffer. Keep GUI/terminal markers window-appropriate, including when both display the same buffer.
- Match GUI orange/tint in capable terminals; use a readable yellow fallback on very limited color terminals. The terminal must have a suitable Nerd Font configured.
- Preserve F2 toggle, C-F2 next, S-F2 previous and C-S-F2 clear-current-buffer bindings.

## Breadcrumbs

- Default to a top breadcrumb; make placement configurable. A bottom breadcrumb must be a separate row **above** the mode line.
- Hide the filename and macro-call leaves by default; keep both configurable. Use file/mode-specific Nerd Font icons, with `nf-cod-file_code` fallback.
- Show the actual enclosing scopes: include loops, avoid unrelated `try` scopes in catches, and flatten an `else if` chain to its selected branch rather than duplicating every preceding branch.
- Use the shared VS Code semantic icon mapping for breadcrumbs and Eglot, without copying VS Code colors. Namespaces use the namespace/module icon (superseding the earlier class-icon preference), retain class-like label formatting, omit the word “namespace”, and preserve the namespace syntax color. Distinguish structures and enumerations; retain key/file/control-flow exceptions and shared optical sizing.
- Keep branch detail and else hints always enabled in the user's config. Distinguish hints with `nf-cod-type_hierarchy_sub`; provide always/offscreen/off choices.
- Keep typography independent of Org heading scaling, with configurable face attributes and an editor-matching background. Avoid separate framed boxes.
- Breadcrumb Helm selects an existing breadcrumb when its header/target is on the starting cursor line (any column); otherwise append and select the actual current line, indented two spaces deeper than the preceding scope. Preserve the original point and viewport on opening. It follows highlighted entries by default; keep the picker open, accept with RET, cancel with C-g back to the original point/scroll, and toggle following with picker-local C-c f. Keep the default configurable and avoid intermediate xref entries.
- Compress intelligently in narrow split windows, keeping the recent/inner context readable. Keep clickable navigation, jump-back support, keyboard shortcuts, Helm navigation and dynamically switchable debug logging.
- Preserve supported code, JSON, YAML, Elisp and Org contexts; keep the supported-mode documentation current.

## Editing, search, preview and integrations

- Prefer lowercase letters for new personal shortcuts; avoid requiring Shift for capitals. The owner explicitly moved Helm to `C-c H` as an exception, freeing `C-c h` for local-file-history. Builds use `C-c b` (`b` choose, `p` preview, `c` container); repeat with `g` in the build buffer. Buffer Ediff uses `C-c c`. Preserve Vundo `C-c u` and breadcrumb `C-c .`.
- Enable Which-Key prefix discovery with readable labels and width-aware descriptions; keep popup text legible in split windows and preserve the real command names for `M-x`/`C-h k`.

- In Eglot-managed buffers use Flymake and suspend Flycheck; resume Flycheck when Eglot disconnects. Elsewhere enable Flycheck in programming modes except `*scratch*`. Render at most one highest-severity diagnostic marker per source line (plus its bookmark), retaining every diagnostic message/underline. Use Nerd Font diagnostic markers on the left and clear, bright underlines with a subtle background tint; retain syntax foreground colors and existing Eglot/Flymake behavior.
- Keep unresolved shell call checking opt-in through `.shell-call-check.json`, using the separate tree-sitter batch worker and Flymake backend. Never execute scripts/helpers to inspect definitions. Use explicit target source/command roots or inventories, not desktop PATH assumptions; report unresolved/uncertain calls honestly. Preserve other diagnostic backends and bounded async cancellation/stale-result protection. Keep internal project JSON examples outside the public repo.
- ShellCheck diagnostic explanations and fix examples should be available offline, on hover, in an idle popup and from the keyboard, including for Eglot/Flymake diagnostics. Keep the wiki as a separate local upstream checkout and update it only through an explicit command.
- Shell-script modes (`sh-mode`, `bash-ts-mode`) should detect tabs versus spaces and indentation width from existing code, honoring explicit local settings. Use a four-column fallback for ambiguous/missing width evidence; literal tabs cannot reveal their display width. Keep contextual SMIE indentation guessing disabled so malformed layout cannot teach zero-column block bodies. Do not apply this editing policy to interactive `shell-mode`.
- Create a temporary `*notes*` Org buffer without changing startup windows. Offer `~/Documents/org/` when first saving; preserve notes on module reload.
- Keep `C-<f5>` for reloading a buffer while preserving position where possible.
- Pair deletion must work forward and backward, including when point is on the closing delimiter. Preserve C-S-d / M-S-d bindings and ordinary C-d / M-d behavior.
- ASCII reference buffers show values **0–255** together in `dec | hex | val` columns, use Latin-1 for the extended range and named controls, adapt column groups to window width, are read-only, use `g` to refresh and `q` to quit. Preserve the C/C++ F10 integration.
- Finished Helm result buffers should be read-only without breaking editable active input. Keep the wide Find Files presentation and the shortcut back to the originating file directory.
- Deadgrep defaults to recursive search and exposes a recursive on/off control. Preserve matches when ripgrep reports permission failures, keep errors understandable, and retain result/error hiding with `z`, `u` and `U`.
- Keep `syslog-terminal-rendering-mode` as the public toggle for display-only ANSI/control rendering. Disabling it restores the original ESC, CR, NUL and ellipsis display without changing file contents.
- Syslog `time=` values use timestamp styling; `msg="..."` values support multiline strings. Every new timestamped record must reset quote state so an unfinished message cannot color following records as one string.
- YAML scalar/script handling should not make most of a CI file appear string-colored. Preserve the existing targeted font-lock integration.
- For legacy clangd compiler compatibility, preserve raw Bear databases and real build flags. Use exact exclusions in a separate generated analysis database when project config is insufficient. Capture a project's existing `build.sh` for normal builds; do not substitute a destructive packaging/signing build merely for an editor check.
- For container-based LEO clangd, select the running container by configured image and exact host checkout mount, not a generated container name or first image match. Honor the device-local validated shared build/Eglot container choice; fail clearly on missing or unresolved duplicate matches and preserve clean LSP stdin/stdout.
- Project build tasks should reuse a running exact image/checkout-mount match and auto-start a background container only when none is running. When multiple running matches exist, offer an explicit container choice and reuse/restart/cancel actions; never automatically stop duplicates. Pin the selection for rebuilds and validate its image/mount before use. Keep previews side-effect free, report error states, never pull images automatically, and leave containers running after builds for reuse. Support disabling auto-start per task for custom environments.
- In Eglot-managed buffers, keep `M-.` = `xref-find-definitions`, `M-,` = `xref-go-back`, and `M-?` = `xref-find-references` ahead of competing tag-mode bindings. Prefer Eglot's installed Xref backend while preserving explicit GTAGS shortcuts and ordinary bindings after disconnect.
- Eglot mode-line indicator uses nf-md-rocket_launch_outline, ordinary icon foreground when healthy, orange for warnings and red for errors. Include current-buffer Flymake diagnostics and connection/RPC failures. Cache per-buffer indicators outside redisplay so inactive splits retain their own status. Use a dedicated Doom segment to preserve Nerd Font properties; its inactive misc-info text formatter strips them. Apply the current mode-line background to the rocket and padding; warning/error faces supply only foreground so inactive windows have no active black background slab. Clicking an orange/red rocket opens that window’s server stderr separately; preserve the source pane and support retained dead-server logs. Recover deleted stderr views and reattach a surviving stderr pipe without changing LSP stdout; label lost-log/status-only views honestly. Do not start/reconnect servers just to display status.
- Show type/declaration-first Eglot hover summaries in a multiline echo area (five screen lines by default, configurable), rather than variable headings and Markdown spacing. Variables show kind/type/name; functions retain return type, pointers and parameters; macros show definitions. Compact multiline signatures across supported server formats, preserving types/defaults and marking omissions explicitly. Wrap to the echo window’s actual width and frame height limit. Normalize ElDoc kind icons to the function icon’s readable visible height using configurable per-kind optical corrections. Prefer Nerd Font kind icons with a text fallback, preserving the font family and configurable red color. Use syntax highlighting in summary code. Keep a full-hover echo-style option. Enable asynchronous mouse-hover documentation by default (0.8-second dwell), using the bounded ShellCheck popup geometry, diagnostic priority, preserved editing point and stale-response rejection. Keep mouse enablement, delay and full/summary presentation configurable. Keep complete documentation accessible through eldoc-doc-buffer and restore prior buffer-local settings on disconnect.
- Keep the UTF-8 string fix in emacs-lsp-booster as a focused, exportable upstream-style patch commit with binary-buffer regression tests, rather than a temporary Elisp decoding workaround. Do not push or open a PR without instruction.
- On first local Eglot use, automatically install missing pyright and bash-language-server packages like Markdown preview. Notify the user when Node.js or required npm is missing.
- Limit repeated Eglot startup failures to **10 attempts**. Avoid restart loops across projects/languages and unintended reconnection when navigating to library stubs.
- Clipboard integration should read fresh clipboard contents, normalize CRLF, report timeouts and check tool availability. Replace undecodable raw bytes only in external clipboard exports, report the replacement count, and preserve the file, buffer and original kill-ring entry; valid Unicode must pass through unchanged. Enable wl-copy/wl-paste support based on installed tools and display capabilities rather than assuming every device has them.
- Saved outer frame sizes that exceed the current monitor work area should fall back to 85% of both usable dimensions (configurable), preserving fitting sizes and terminal/fullscreen behavior. Stored geometry uses character columns/rows.
- Session restoration should restore the selected frame’s split layout, displayed buffers, selected pane and cursor/scroll positions, independently of outer frame geometry. Keep older file-only desktops usable.
- Keep terminal/WSL startup fast. Avoid repeated slow executable probes through mounted Windows directories during startup. Package upgrade checks should be weekly rather than noisy on every launch, with the next eligible launch handling elapsed time.
- Markdown preview uses **Livedown**, defaults to dark, updates automatically after edits/saves, and embeds Nerd Font symbols in HTML exports. Prefer Xwidget WebKit when supported, with browser fallback.
- Keep independent Markdown preview sessions keyed by canonical file path. Reusing the same file focuses its preview; closing the source buffer leaves its last preview running until explicit stop or Emacs exit. Use free loopback ports for concurrent sessions.
- Markdown renderer and missing Livedown installation/downloads happen only on first preview with missing components or explicit `my/markdown-preview-update-assets` / `C-c C-c U`. Never download at module load, Emacs startup or export. Keep the versioned cache outside Git and standalone HTML exports self-contained for offline use.
- Show npm request/package activity and periodic elapsed-time updates in `*Markdown Assets*`, especially for WSL installs; fail clearly instead of waiting indefinitely on an unavailable registry.
- Apply monitor-aware default zoom to embedded WebKit previews too, using physical monitor DPI because WebKit does not inherit Emacs font scaling, while preserving extra manual zoom.
- Keep the dark/light chooser at the top left, visible at the document top and hidden after scrolling. Preserve Xwidget page-navigation shortcuts. GitHub README rendering cannot load the custom embedded preview font; keep documentation clear about the separate viewers.

## Local file history

- Keep all personal history policy, activation and C-c h bindings in `local-file-history-config.el`; `.emacs` has only its load entry. Use the dedicated Elisp + Python worker implementation, not vendored real-backup.
- Protect continuous editing and repeated C-k with five-second draft checkpoints and pre-deletion captures, in addition to idle/save baselines. Keep old backups, autosave and persistent undo enabled during rollout.
- Preserve raw saved bytes and lossless LFH1 drafts, including raw-byte characters/CRLF; reject ambiguous/unsupported region mappings rather than guessing. Require a durable safety checkpoint before any recovery mutation; preserve one-step undo and unsaved results.
- Use Helm's source-local keymap for SPC mark/a apply and quoted input, not an unsupported helm keyword or global bindings. Retain Ediff default/configurability, Nerd Icons and which-key labels.
- Never publish metadata before verified/fsynced objects. Keep SQLite DELETE/EXTRA and cross-process filesystem locking. Retain failed ready captures, reject corrupt stores without reinitializing, and describe pending versus acknowledged state honestly. Do not claim physical-power-loss certification from process-kill tests.
- Management exports/validates independent backups and currently merges restores; do not silently replace live history. Cleanup requires a fresh preview/confirmation and protects labels plus two newest valid revisions. Keep initial runtime limitations and future design requirements distinct in docs/local-file-history-usage.md.
