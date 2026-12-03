# ShellCheck examples and offline help

`emacstools/my-shellcheck-help.el` uses a local clone of the
[official ShellCheck wiki](https://github.com/koalaman/shellcheck/wiki).
The installed copy is `~/emacstools/shellcheck.wiki/`, with 522 diagnostic
pages at setup time. It is a separate upstream checkout, not vendored into
this configuration repository. The documentation remains attributed to
ShellCheck and its wiki contributors. Hover and help lookups never use the
network or run ShellCheck to obtain explanations.

## Using the help

- Hover over an underlined ShellCheck warning to see its message plus local
  explanation and examples. This supports both Flycheck's `sh-shellcheck`
  checker and ShellCheck diagnostics delivered by Eglot through Flymake.
  Mouse hover uses the same bounded child-frame renderer as cursor idle: it
  anchors at the hovered diagnostic, flips above when needed, and clamps to
  the Emacs frame without moving editing point. Other Flycheck warnings also
  use this positioning, even when they have no ShellCheck wiki page. All
  Flymake diagnostics and existing hover text in Eglot-managed programming
  buffers use it too, without requiring an SC code. Tooltips outside these
  contexts are unchanged. This routes existing hover text; it does not add
  language-server hover requests on every mouse movement. If child frames are unavailable, mouse hover falls
  back to normal Emacs tooltip handling. Moving away hides the mouse popup;
  cursor-idle help does not overwrite an active mouse popup. Normal tooltip
  callbacks often carry no mouse-motion event; the integration reads live
  mouse pixels and resolves the hovered frame/window/character directly,
  rather than using editing point or a stale debugger mouse event.
- In graphical Emacs, leave point on the warning for 0.8 seconds to show a
  compact posframe popup. It prefers space below point and flips above when
  there is insufficient room below. Its width and height adapt to the available
  frame space, and its final position is clamped inside the Emacs frame,
  including near the left and right edges. On small frames, the preview is
  shortened; use `C-c ! h` for the complete page. The next editing command hides it. If child frames
  are unavailable, a native tooltip is used. No automatic popup is shown in
  terminal Emacs; the keyboard help command works there.
- Press **`C-c ! h`** for the full offline page in a read-only help buffer.
  This works with either Flycheck or Eglot/Flymake. `q` closes the help.
- Use **`C-u C-c ! h`** to choose a diagnostic code from the local pages,
  even without a warning at point.
- Flycheck's existing **`C-c ! e`** also shows the offline explanation for
  its ShellCheck diagnostics, including when explaining from the error list.
- The help buffer provides a button to open the original local Markdown
  file. Its upstream-web button uses the network only when clicked.

For example, SC1090's local page explains dynamic source paths and shows
how a `# shellcheck source=...` directive helps the checker. The examples
are documentation, not automatic edits to the user's script.

Diagnostics from other tools retain their normal help. Eglot's completion,
language-server hover and Flymake checking remain active. Flymake hover
augmentation uses its current internal formatting interface, covered by
tests for the installed Emacs 31 version.

## Downloading and updating

On another machine, install Git and run:

```text
M-x my/shellcheck-update-docs
```

The explicit command clones the wiki if missing, otherwise runs
`git pull --ff-only`. It runs asynchronously; progress and errors appear in
`*ShellCheck documentation update*`. Network access is needed only for
download/update. Existing local Git changes are subject to Git's normal
merge protections; the updater does not discard them. A missing page gives
a download hint instead of fetching silently.

You can also clone it manually:

```bash
git clone --depth 1 https://github.com/koalaman/shellcheck.wiki.git \
    ~/emacstools/shellcheck.wiki
```

Copying this directory to another device works for offline reading, too.
Keep its `.git` directory if you want to update it later.

## Configuration and reload

| Option | Default | Purpose |
| --- | --- | --- |
| `my/shellcheck-doc-directory` | `~/emacstools/shellcheck.wiki/` | Local Markdown wiki checkout. |
| `my/shellcheck-popup-enabled` | `t` | Enable/disable the idle popup; hover and keyboard help still work. |
| `my/shellcheck-popup-delay` | `0.8` | Idle seconds; reload after changing. |
| `my/shellcheck-preview-lines` | `22` | Maximum Markdown source lines in a compact preview. Long lines may wrap or be clipped by the popup bounds; open the full page to read everything. |

The Flycheck appearance module loads this help module automatically. Reload
the complete integration with `M-:`:

```elisp
(load-file "~/emacstools/my-flycheck-appearance.el")
```

`posframe` is declared as a package dependency. Its availability is checked
before showing a child frame. No language server restart is necessary.

## Verification

Thirteen isolated ERT checks verify local examples without network requests,
code/path validation, Flycheck tooltip and explanation integration,
Eglot/Flymake hover formatting, read-only full help and key bindings, and
idle-popup selection/disable behavior, above/below positioning, edge clamping
size limits for small frames, mouse-anchor placement without moving point,
non-ShellCheck Flycheck warnings, unrelated-tooltip preservation, and mouse
popup cancellation, and mouse-only callbacks with nil/stale events while
editing point stays elsewhere, generic Flymake warnings, and Eglot-managed
hover text without a diagnostic or ShellCheck code. Nine appearance/checker checks also
pass. Graphical popup rendering still needs a visual review in a live
graphical Emacs session.

### Lazy-load startup regression fixed

The first offline-help integration could raise `Symbol’s function definition is void: (setf flycheck-checker-get)` when Flycheck was initially unloaded. Its deferred body was expanded before Flycheck registered the generalized-variable setter. Eager-load tests missed this path. The integration now sets the documented checker property representation directly, without depending on that setter. An independent fresh-process regression starts without Flycheck, loads the modules, opens a shell file and checks that Flycheck, offline explanations and line numbers work. An isolated terminal startup with a `.bashrc` command-line argument also opened the file and displayed line numbers. The full live init was not loaded by these checks. This was a startup integration failure, not missing `.dir-locals.el` settings.


Eglot mouse documentation uses configurable bounds independent of ordinary
ShellCheck popups: `my/eglot-eldoc-mouse-max-width` 120 columns,
`my/eglot-eldoc-mouse-min-width` 60 columns, and
`my/eglot-eldoc-mouse-max-height` 40 rows. These are preferred limits rather
than guaranteed dimensions: the entire parent frame and available space above
or below the hovered symbol take precedence. A right-hand split can use space
to its left, rather than being restricted to that split. Short content may use
the minimum width; small frames shrink it. Position still flips/clamps within
the frame. Geometry and option forwarding were tested in isolation; a live GUI
hover was not observed. Reload both `my-shellcheck-help.el` and
`my-eglot-eldoc.el` for these changes to take effect without restarting.
