# Fringe layout design demo

This is a review prototype, not active configuration. It uses simulated marks,
a read-only buffer and a separate graphical frame. No source files, checkers,
bookmarks, Eglot settings or production fringe definitions are changed.

![Three fringe layout alternatives](images/fringe-layout-demo.svg)

## Native symbols first

The demo now opens with **24 actual built-in Emacs bitmap shapes**, shown in
both fringes and labelled with their exact bitmap names. No custom bitmap
approximations are used in this gallery. Scroll down to see every shape.
Press `g` for scenarios; the initial scenario uses native shapes too. `n`/`p`
cycle four layouts, including the three older custom-icon designs for comparison.
The static image above illustrates only the earlier custom-icon designs.

The native scenario selects exclamation/question marks for diagnostics, a filled
rectangle for bookmarks, an arrow for debugger state and a bar for Git. These
are proposed assignments of native shapes, **not every package's factory
settings**. In particular, upstream Flycheck normally uses its own double-arrow
bitmap for all three severities and distinguishes them by colour; your personal
configuration replaces those shapes. The demo does not load Flycheck or change
its error levels. Package-specific factory bitmaps are not part of the gallery.

## Open the actual Emacs demo

Evaluate with `M-:` in graphical Emacs:

```elisp
(progn
  (load-file "~/sourcen/emacs_config/demos/fringe-demo.el")
  (fringe-demo))
```

| Key | Action |
| --- | --- |
| `g` | Toggle the built-in bitmap gallery and scenarios |
| `n` / `p` | Compare native, balanced, combined and priority layouts |
| `s` | Split the demo side by side, including the same buffer in both panes |
| `RET` | List all simulated marks on the current line, including hidden marks |
| `t` | Toggle real native boundary/empty-line indicators and truncation versus wrapping; resize/scroll to inspect collisions |
| `q` | Close the dedicated demo frame and its temporary buffer |

The sample contains single bookmarks, errors, warnings, information, a bookmark
plus error, bookmark plus warning plus Git, a crowded debugger example, a fold
example, multiple diagnostics, and an intentionally long line. Marks are
miniature hand-drawn bitmap approximations, not final Nerd Font rasterizations.
The three designs trade visibility against complexity:

- **Balanced:** bookmark + highest diagnostic on the left; Git/debug/fold on
  the right. Different fringes can have different colours.
- **Combined:** two left symbols, sharing one foreground. Other categories
  remain available through `RET` rather than being silently lost.
- **Priority:** one left symbol, with the highest diagnostic taking precedence.
  This is visually simpler but hides more information.

## Technical constraints and corrected proposal

The installed Emacs `define-fringe-bitmap` documentation limits bitmap widths
to **1–16 pixels**. A fringe can be wider (the demo uses 20 pixels for padding),
but that does not create unlimited bitmap columns. Each displayed bitmap has
one face/foreground. Two symbols can be rasterized into a single bitmap, but
cannot retain independent colours within that bitmap.

Independent overlays on one display row do not provide a dependable compositing
system: a shared renderer would need to collect marks and emit one composite
per side/row. The demo already composes its own marks; it does not intercept
other packages. Its `help-echo` metadata is not a guarantee of fringe hover
support, so `RET` provides the reliable details view. Click targets, actions,
accessible descriptions, theme backgrounds and HiDPI bitmap variants would
need implementation after choosing a design. Tiny two-symbol slots may be
less legible than the existing font glyphs; judge them on your actual display.

## Producers and conflicts to cover before integration

No finite list can cover every third-party mode: packages can define arbitrary
fringe bitmaps. The shared system would need explicit adapters and a policy for
unknown producers, not a global interception of every overlay.

| Producer | Evidence/status in this configuration | Proposed handling |
| --- | --- | --- |
| BM bookmarks | Configured graphical fringe bitmaps | Bookmark category; preserve persistent/temporary distinction in details |
| Flycheck | Configured font-margin markers, optional fringe bitmaps | Adapter collects all diagnostics, renders highest severity, exposes all messages |
| Eglot/Flymake | Configured; Eglot diagnostics use Flymake | One diagnostic category with Flycheck; deduplicate only identical diagnostics |
| GDB/GUD execution arrows and breakpoints; DAP packages | Potential consumers; not established as active by this audit | Execution gets explicit priority; retain breakpoint status in details; arrow mechanisms need separate handling |
| diff-hl, git-gutter-fringe(+), other VC gutter packages | No active declaration found; historical package-list comment exists | Optional adapter for added/modified/deleted regions; right fringe candidate |
| Folding packages, hideshow/Origami fringe extensions | Potential optional producers | Keep fold actions and hidden-range information; do not assume all folding uses fringes |
| Native truncation and continuation arrows, visual-line indicators | Built-in display mechanisms | Reserve the right side or offer native-only policy; wrapping works per display row rather than source line |
| Buffer boundaries and empty-line indicators | Built-in optional display mechanisms | Separate conflict policy; toggle them in the demo with `t` |
| Native overlay arrows, mark-navigation/debugger packages | Built-in mechanism available to arbitrary packages | Must coordinate with overlay-arrow variables, not only overlay before-strings |
| Unknown bitmap-producing modes | Open-ended | Preserve native rendering by default, report conflict; opt-in adapter rather than silently suppress marks |
| Terminal Emacs | No graphical fringe | Separate stable margin fallback; outside this graphical demo |

The audit examines configuration declarations, not the user's current running
mode state. The demo is not evidence that all these packages interoperate.
Real producer integration, screenshots of actual GUI rendering, mixed-font
sizes/HiDPI, native conflict resolution and mouse actions remain review work.
