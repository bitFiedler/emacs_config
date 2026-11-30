# Flycheck diagnostics

ShellCheck warnings now include offline examples on hover and in a graphical
idle popup. Mouse hover and cursor idle share frame-aware positioning: prefer
below, flip above when needed, and stay inside the frame. Mouse hover anchors
to the hovered diagnostic without moving point; this positioning also applies
to other Flycheck warnings, all Flymake diagnostics, and existing hover text
in Eglot-managed programming buffers. `C-c ! h` opens the full local page; Flycheck's `C-c ! e` also uses
the local wiki. This supports Eglot/Flymake ShellCheck warnings too. See
[offline ShellCheck help](shellcheck-offline-help.md) for download/update,
settings and verification.

`emacstools/my-flycheck-appearance.el` enables Flycheck through `prog-mode-hook`
and activates it in already-open programming buffers when the module is
reloaded. `*scratch*` is excluded even in Lisp Interaction mode; reloading also
disables Flycheck there if it was already enabled. Text, Helm, and interactive shell buffers are not enabled by this
hook. Checker selection stays automatic; missing external checker programs
are not installed automatically. Use `M-x flycheck-verify-setup` to check the
current buffer. ShellCheck setup is described in [shell indentation](shell-indentation.md).

Left-hand diagnostic markers use Nerd Font Codicons:

| Level | Nerd Font name | Code point | Color |
| --- | --- | --- | --- |
| Error | `nf-cod-error` | U+EA87 | `#ff6b6b` |
| Warning | `nf-cod-warning` | U+EA6C | `#ffbf47` |
| Info | `nf-cod-info` | U+EA74 | `#63c5ef` |

Graphical Emacs defaults to actual Nerd Font glyphs at **80%** of the text
height, displayed in the left margin. This preserves the font's smooth
outlines instead of squeezing them into an 8-pixel bitmap. A stable
two-column base margin holds the icon and spacing; graphical windows reserve
an additional column for a configurable **4-pixel left safety gap**
(`my/flycheck-icon-left-padding`). This moves the glyph away from the split
boundary so its left edge is not clipped. The margin it does not grow or shrink as
diagnostics appear and clear. The module preserves larger existing margins,
right margins and fringe widths. Window configuration, buffer and size changes
recheck each pane independently, so a side-by-side split cannot leave the right
pane with a narrower gutter than its buffer default. Already-correct geometry
is left unchanged.

Set `my/flycheck-graphical-marker-style` to `bitmap` to use the earlier
Nerd Font-derived 8×16 fringe bitmaps instead. Existing fringes at least
16 pixels wide use 16×16 variants. This option does not add a graphical
margin or resize the fringe. Switching styles restores a previously reserved
margin if it has not subsequently changed. The bitmaps were rasterized from
`fonts/SymbolsNerdFontMono/NFM.ttf`; attribution and licenses remain under
[fonts](../fonts/SymbolsNerdFontMono/).

Terminal Emacs uses font glyphs in the same stable margin. Terminals control
their font size, so Emacs's icon height setting has no effect there. Select a
Nerd Font in the terminal emulator. If the `nerd-icons` library is unavailable,
markers fall back to `!` and `i`.

Diagnostics use a bright straight underline and a 14% color tint blended
with the frame background. Syntax foreground colors are preserved. Frame
creation and theme enable hooks reapply the styling. Terminal colors and
underline rendering depend on the terminal's capabilities.

## Options and reload

| Option | Default | Purpose |
| --- | --- | --- |
| `my/flycheck-graphical-marker-style` | `font` | Small font glyphs in the margin; `bitmap` selects the graphical fringe. |
| `my/flycheck-icon-left-padding` | `4` | Graphical pixels before the icon; margin expands to fit. |
| `my/flycheck-icon-height` | `0.8` | Graphical icon height relative to buffer text; try `0.7` or `0.9`. |
| `my/flycheck-underline-style` | `line` | Straight underline; set to `wave` to restore waves. |
| `my/flycheck-background-tint` | `0.14` | Tint strength, clamped to 0–1; zero removes the tint. |
| `my/flycheck-colors` | Error/warning/info colors above | Icon, underline and tint colors. |

After changing appearance options, run `M-x my/flycheck-appearance-apply`.
For activation and styling in an existing session, use `M-:`:

```elisp
(load-file "~/emacstools/my-flycheck-appearance.el")
```

This activates checking in existing programming buffers and can start their
available checkers. It does not edit or save their text or restart Eglot.
Use `M-x flycheck-mode` to toggle checking in an individual buffer. Diagnostics
can be listed with `M-x flycheck-list-errors`; `C-c ! n` / `C-c ! p` navigate
Flycheck diagnostics. Eglot and Flymake continue their existing operation;
Flycheck highlighting is unchanged. Flymake (including Eglot) now uses Nerd Font
margin indicators too: error, warning and note use the same Codicons, retaining
Flymake's severity colours. Existing Flymake overlays switch on module reload
without starting a checker/server. `flymake-indicator-type` is `margins` and
automatic margin resizing is disabled; the window gutter hook reserves space.

Bookmarks now use actual Nerd Font ribbons in graphical and terminal margins.
Graphical editing windows reserve four columns, use 80% bookmark glyphs and a
one-pixel leading gap (`my/bookmark-graphical-icon-padding`). Diagnostic trailing
spacing is also one pixel (`my/diagnostic-icon-spacing`), replacing a full
character space. Flycheck retains its four-pixel left safety padding. Terminal ribbons retain the existing one-cell layout.
Reload both modules to remove existing bookmark fringe markers:

```elisp
(progn
  (load-file "~/emacstools/my-flycheck-appearance.el")
  (load-file "~/emacstools/bookmarks_config.el"))
```

This font policy covers configured bookmark, Flycheck and Flymake/Eglot markers.
Emacs native truncation, continuation and buffer-boundary indicators still use
bitmaps. Arbitrary third-party fringe producers are not intercepted. The earlier
Flycheck bitmap option remains an explicit legacy alternative, not the default.

## Verification

Twelve isolated ERT checks cover programming-only activation, scratch exclusion, preserved larger
margins, restored small margins, graphical fringe selection without margin
growth, removal of the old graphical margin, severity-specific narrow/wide
bitmaps, 80% graphical font glyphs, Nerd Font icon/underline configuration and actual ShellCheck diagnostics
for an unquoted expansion, plus independent left/right split-window gutters,
preserved right margins, idempotent geometry updates and real Flymake diagnostic
font-margin configuration. No graphical
rendering assessment is implied by these checks.

## Bookmarks beside diagnostics

Graphical lines containing both a bookmark and diagnostic now use **one composed
margin string**, rather than two independently padded overlays. The separator
is exactly `my/bookmark-diagnostic-gap` pixels (default 1). Diagnostic-specific
leading/trailing padding is omitted inside the pair; the bookmark's outer pad
remains. The highest severity on that line supplies the diagnostic icon, while
all underlying diagnostic overlays, underlines and messages remain intact.
Original diagnostic marker strings are restored when the bookmark is removed.
Terminal windows retain separate original indicators, including when the same
buffer is shown in graphical and terminal frames. Checker reports refresh the
combined display. Reload `bookmarks_config.el` to apply this correction.

This corrects the earlier spacing-only change, which did not control the gap
between independently rendered margin indicators. Batch tests check the exact
composed string, one-pixel separator and restoration; actual graphical font
spacing still requires visual review.

The graphical gutter default is **four columns**, selected by the user after
correcting pixel spacing. Three columns previously clipped one of the symbols. Gutter width controls available
room, not the gap. Configure it with `my/bookmark-graphical-column-width`.

The pixel separator must be emitted as its **own top-level margin display
specification**: `((margin left-margin) (space :width (1)))`. Emacs ignores
nested `display` properties on a replacement string (Emacs Lisp Reference,
“Other Display Specifications”). Earlier attempts put the spacer inside the
replacement string, where it became an ordinary full-width space. The renderer
now emits separate direct margin specs for the outer pad, bookmark, separator
and diagnostic; the glyphs retain Nerd Font faces and colours. Tests inspect
the actual top-level output rather than only the intermediate string.

For an already-running session, explicitly set the compact gutter and reload:

```elisp
(progn
  (setq my/bookmark-graphical-column-width 4
        my/bookmark-diagnostic-gap 1)
  (load-file "~/emacstools/bookmarks_config.el"))
```

The setting controls the added separator between glyph cells; any blank bearings
inside the font glyph itself remain. A zero-pixel separator is also supported.

## Stable diagnostic colours beside bookmarks

Flycheck and Flymake can report the same ShellCheck findings through different
paths (Flycheck's checker and bash-language-server/Eglot). Previously both remained enabled;
earlier presentation changes alone did not remove duplicate reports. The
backend-selection policy below now prevents both engines running automatically
in Eglot-managed buffers. In addition, line
221 in the inspected script genuinely had two SC2254 findings at different
columns, so several overlays can exist even with a single checker.

Diagnostic glyphs now use the same configured severity palette with or without
a bookmark: error red, warning amber, information blue, from
`my/flycheck-colors`. The combined renderer no longer changes colours according
to which checker wins a same-severity tie. The bookmark ribbon retains orange.

Flymake margin glyphs now carry an explicit named Nerd Font face after its
wrapper runs, rather than nested inheritance that can lose the font family.
The trailing font-space has also been removed: each Flymake marker is exactly
one glyph. Mouse/help properties are retained. This addresses likely causes of
a missing-glyph rectangle; the actual reported rectangle was not visually
inspected. Thirteen bookmark tests, thirteen diagnostic presentation tests and
the independent lazy-startup test pass, including standalone/combined colour
identity and single-glyph font-face assertions.

## One diagnostic icon per line and automatic checker selection

The previous compact pair applied only when a bookmark existed. Independent
Flycheck and Flymake overlays could otherwise each add a marker for every
finding on the line, overflowing the gutter. The renderer now leaves only
one highest-severity diagnostic before-string visible per source line:
**error > warning > information**. No diagnostic objects, text highlighting,
messages or navigation are removed. Several findings are still available in
Flymake's buffer diagnostics or Flycheck's error list and diagnostic hover.
A graphical bookmark adds its ribbon beside this single marker. The same
aggregation applies to terminal diagnostic markers.

By default `my/diagnostics-prefer-eglot` is t: entering Eglot-managed mode
suspends Flycheck in that buffer; Eglot continues to supply Flymake diagnostics.
Leaving Eglot management re-enables Flycheck in programming buffers except
`*scratch*`. Mere Eglot installation or loading does not trigger the switch.
Set the option to nil to opt out, then reload this module. Aggregation still
limits visible markers if both engines are enabled manually.

Apply this update with the existing two-module reload expression above.
No language server restart is required. Fifteen diagnostic tests, fourteen
bookmark tests and the lazy-startup test pass, including six findings on one
line, higher-severity replacement, Eglot handoff, and bookmark removal without
resurrecting extra diagnostic markers. Physical GUI rendering is not implied.

## Fixed graphical slots

The first graphical slot is always reserved for the bookmark ribbon; the second
contains the single highest-severity diagnostic. Without a bookmark, the first
slot is a direct pixel-space display matching the ribbon's measured glyph width
in that window. Outer padding and the one-pixel separator are the same with or
without a bookmark. The status therefore no longer changes position when a
bookmark is toggled. A per-window overlay renders diagnostic-only lines too,
while preserving source diagnostic messages and underlines. Terminal rendering
is unchanged. The compact four-column graphical gutter is retained.

Reload `bookmarks_config.el` to apply this change. Fifteen bookmark tests pass,
including fixed-slot structure and colour/glyph preservation across add/remove,
plus the fifteen diagnostic tests and independent startup test. This verifies
display specifications; visual appearance still needs review in graphical Emacs.

## More than one finding: inverted slot-two icon

The graphical diagnostic icon in slot two now uses inverse video when its source
line has more than one diagnostic overlay. It retains the highest-severity glyph,
with foreground/background swapped; the bookmark, spacing and position are not
changed. One remaining finding returns to the normal icon. This applies with
or without a bookmark and counts all severity levels, including information.
All messages remain available through the diagnostic interfaces; icon help text
also reports the number of findings. If both engines are manually enabled,
their reported findings each count; identical reports are not deduplicated here.

`my/bookmark-diagnostic-invert-multiple` defaults to t; set it to nil and run
`my/bookmarks-refresh-terminal-markers` to disable this cue. Reload the bookmark
module to apply the update. Sixteen bookmark tests pass, including multiple to
single transitions, bookmark independence and disabling the inversion option.
Terminal presentation remains unchanged by this graphical-slot feature.
