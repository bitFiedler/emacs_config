# Prefix help and personal shortcuts

The configuration enables `which-key-mode` through
`~/emacstools/my-key-discovery.el`. Which-Key is bundled with Emacs 30 and
later; older Emacs installations need its package. The module does not install
anything, load Helm eagerly, start builds or enable local-file-history (its separate config does that).

## Current shortcuts

| Key | Action |
| --- | --- |
| `C-c H` | Helm command prefix; an explicitly requested uppercase exception. |
| `C-c b b` | Choose and run a project build task. |
| `C-c b p` | Preview a task's command. |
| `C-c b c` | Choose its build/Eglot container without starting a build. |
| `g` in the build buffer | Repeat that build; no separate C-c b r shortcut. |
| `C-c c` | Compare buffers with Ediff. |
| `C-c u` | Vundo; unchanged. |
| `C-c .` | Breadcrumb navigation; unchanged. |

The old `C-c B` build prefix is removed when it still points at this config's
build map. The old global `C-c h` Helm binding is removed, leaving lowercase
`C-c h` available for the local-file-history prefix. History commands are enabled by the separate `local-file-history-config.el`; see
[recording and recovery](local-file-history-usage.md). Helm Find Files keeps its local `C-c h` path-history key.

Prefer lowercase letters for future personal shortcuts. Other candidates not
assigned in the audited personal config include `C-c d`, `C-c j`, `C-c k` and
`C-c o`. This is a global-config audit, not a claim that every major/minor mode
leaves them free. Inspect effective bindings with `C-h k`, or use
`M-x which-key-show-major-mode` to see the current mode's commands.

## Reading prefix help

Press `C-c` and pause for **0.5 seconds** to see available next keys. Continue
with `b` and pause to see the build actions. Which-Key follows actual active
maps; it does not list hypothetical history commands that are not installed.
`C-h` during an unfinished prefix requests help early. `C-g` cancels the prefix.

The bottom side window uses the frame width, so a half-width editing split
does not force the help into that same narrow pane. Its maximum height is 40%
of the frame, with at most two columns. Long descriptions use the extra width
and usually result in one column. Names are no longer limited to the default
27 characters; the description budget follows the available popup width while
reserving room for keys and separators. Very narrow frames and extremely long
names still require ellipsis/paging rather than unlimited wrapping.

Build entries have explicit labels such as **Choose build task** and
**Repeat last build**. Other symbol names are displayed as words, for example
`my/context-breadcrumb-parent` becomes `context breadcrumb parent`. Existing
human-readable labels remain intact. This changes display text only: actual
command names and `M-x` lookup are unchanged. `C-h k` on a complete sequence
shows the exact function and its documentation.

This uses Which-Key's supported description-replacement mechanism; it does
not modify the upstream library. See the [Which-Key customization guide](https://github.com/justbur/emacs-which-key#custom-string-replacement-options).

## Configuration and reload

All layout, timing and personal key migration settings are in
`emacstools/my-key-discovery.el`. Customize
`my/which-key-humanize-command-names` to retain raw function names instead, or
`M-x customize-group RET which-key` for standard settings. The file reapplies
the shared defaults when reloaded; copy intended persistent shared changes
into it rather than keeping competing values in local `custom.el`.

For an active session, run with `M-:`:

```elisp
(load-file "~/emacstools/my-key-discovery.el")
```

This migrates the requested keys and enables Which-Key without reloading the
full init or rerunning an active build. Existing build settings/tasks remain
untouched. Restarting Emacs applies the same configuration automatically.
