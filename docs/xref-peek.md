# Scrollable Peek with Eglot and Xref

`C-c p` (`my/xref-peek`) previews the symbol definition in a bottom pane,
selecting the pane so scrolling works immediately. Source position and the
original window layout are retained until acceptance or cancellation.

| Key inside Peek | Action |
| --- | --- |
| d | Definition of the original symbol |
| r | References to the original symbol |
| t | Type definition through Eglot |
| n / p | Next / previous result, wrapping at either end |
| C-v / M-v | Scroll down / up |
| Mouse wheel | Normal Emacs window scrolling |
| RET | Open the currently viewed position in the ordinary source buffer |
| q / C-g | Close and restore the original layout and cursor |

Lookups always use the starting symbol, even after scrolling the preview.
The header shows result index/count and available commands. The preview is a
read-only indirect buffer sharing the source text and syntax highlighting;
it does not set the original source buffer read-only. Only one Peek session
is open at a time. Definitions/references use the active Xref backend; type
lookup requires Eglot and language-server support. No-result errors preserve
an existing preview, or restore the original layout when opening a new session.

`RET` preserves normal `M-,` Xref back navigation. Existing `M-.`, `M-,` and
`M-?` bindings are unchanged. `C-c p` previously printed the buffer;
printing remains available with `M-x ps-print-buffer-with-faces`.

The height option is `my/xref-peek-height` (default 0.35 of frame height).
The pane uses ordinary Emacs windows, including in terminal Emacs. Results
are requested using ordinary synchronous Xref/Eglot lookup: a slow server can
still delay opening. This first version provides n/p result navigation rather
than an additional Helm chooser. The type lookup uses an internal Eglot helper
and may need adjustment after an Eglot API change.

Load in an active session with `M-:`:

```elisp
(load-file "~/emacstools/my-xref-peek.el")
```

Isolated tests cover scrolling, read-only isolation, source/layout restoration
and failed initial lookup. Live Eglot, mouse-wheel and Waypipe behavior still
need practical testing on the target device.

Peek binds both terminal RET and graphical `<return>` ahead of source-mode
keymaps. Switching results retains a stable preview buffer name; the previous
preview is replaced, not accumulated. Accepting a result preserves its numeric
source position after the indirect preview buffer is killed.

Peek now enables context breadcrumbs at the top of supported preview buffers.
The preview result/help status uses a separate tab line above the breadcrumb
header, so both remain visible. Context updates through the existing breadcrumb mode
as point moves; existing breadcrumb navigation shortcuts remain available.

`my/xref-peek-prefer-tree-sitter` defaults to t. If a matching mode and grammar
are installed, previews of conventional C/C++, Python, shell, JavaScript, JSON
and YAML buffers use the corresponding Tree-sitter mode. Existing Tree-sitter
source modes are retained; unsupported or unavailable modes keep their source
mode. Conversion affects the indirect preview only and suppresses major-mode
hooks, leaving the original buffer's mode and server setup unchanged. Reload
`my-xref-peek.el`, then close/reopen an existing Peek to initialize this layout.

Peek explicitly initializes Font Lock after selecting the preview mode, even
when source major-mode hooks are suppressed. Its separate tab line contains
result count and shortcuts; the header line contains dynamic breadcrumbs.
Reload `my-xref-peek.el` and close/reopen Peek to apply both changes.

When the source already uses a supported Tree-sitter mode, Peek reinitializes
that mode in its indirect buffer: cloning copies the mode name and primary
parser variable but not the attached parser list. Without this step, a preview
can report c++-ts-mode yet have no functional syntax highlighting. The help
line now displays the actual preview major-mode name. A C++ regression test
removes inherited faces and verifies fresh highlighting and preview-owned
parser attachment while preserving the original buffer's parser.

Programming-mode Peek previews enable display-line-numbers-mode. The shared
line-number policy recognizes read-only Peek views even though indirect buffers
have no buffer-file-name, so refreshing the policy keeps their numbers visible.
