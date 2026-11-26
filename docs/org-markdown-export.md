# Export Org to Markdown

The built-in Org Markdown backend (`ox-md`) is enabled on demand by
`emacstools/org_config.el`. No external converter or additional package is
required. Export leaves the source Org buffer unchanged.

From an Org buffer, press `C-c C-e` to open the export dispatcher, then:

| Keys after `C-c C-e` | Result | Direct command |
| --- | --- | --- |
| `m m` | Export to a `.md` file | `M-x org-md-export-to-markdown` |
| `m M` | Export to `*Org MD Export*` | `M-x org-md-export-as-markdown` |
| `m o` | Export to a `.md` file and open it | Dispatcher action |

`M` means uppercase M (`Shift+m`). The export buffer can be copied or saved
with `C-x C-w`. Org initially puts that buffer in Text mode; use
`M-x markdown-mode` for Markdown syntax highlighting and the existing Markdown
preview integration.

A file export normally uses the source filename and directory, replacing
`.org` with `.md`. For an unsaved buffer such as `*notes*`, Org asks for an
output filename, starting in the buffer's current directory. `*notes*` starts
in `~/Documents/org/`. An export-only filename can be specified in the source:

```org
#+EXPORT_FILE_NAME: report.md
#+OPTIONS: toc:nil num:nil
```

The options above omit the table of contents and heading numbering. They are
per-document choices; the configuration does not impose them on every export.
When a region is active, the exporter exports that region. The usual export
dispatcher switches also support subtree and visible-only exports. Export
uses Org's normal Markdown backend and existing export/Babel confirmation
settings; it does not change those settings.

For an in-place conversion of selected Org text, use
`M-x org-md-convert-region-to-md`. Unlike file/buffer export, this command
**replaces the selected text**. It is useful for Org snippets in an existing
Markdown document.

Apply in an active session with `M-:`:

```elisp
(load-file "~/emacstools/org_config.el")
```

Verification in isolated Emacs checked that the config leaves the exporter
unloaded until needed, that Markdown appears among the registered export
backends, and that headings, lists and links export to both a temporary buffer
and a `.md` file while preserving source text. It did not load the live init
or execute source blocks.


## “Unable to resolve link: :space:” and shell examples

Org can interpret `[[:space:]]` in an unprotected shell regex as a bracket link
to `:space:`. Put shell commands in a valid source block:

```org
#+begin_src shell
printf '%s\n' 'hello' | grep '^[[:space:]]*hello'
#+end_src
```

The closing marker must be `#+end_src`, on its own line. A trailing character
such as `#+end_src>` prevents Org from recognizing the block correctly and can
expose its contents to link parsing. For a short inline fragment, Org verbatim
markup can also protect it: `=[[:space:]]=`.

Do not use `org-export-with-broken-links` merely to hide this syntax problem:
`t` skips unresolved links and can omit regex text. For actual unresolved links
that should remain visible in an exported draft, add
`#+OPTIONS: broken-links:mark` to that document; Org then emits a broken-link
marker. The global default remains unchanged.

A regression check reproduced the `:space:` export error with malformed block
endings, then confirmed that corrected endings export successfully and preserve
`[[:space:]]`. Source-block execution was disabled for that check.
