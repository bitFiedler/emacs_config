# Syslog terminal rendering

`emacstools/my-syslog-display.el` enables `syslog-terminal-rendering-mode` in syslog buffers, including `.log` and `.clog` files assigned to `syslog-mode` by the main configuration. It also updates already-open syslog buffers when loaded.

- Treat NUL (`^@`) bytes like carriage returns: at the beginning or inside text they produce a visual line break; before an existing newline/end of buffer they are hidden. Mixed/repeated CR/NUL runs produce one break.
- Display carriage returns within a line as visual line breaks, separating progress/status fragments in file order. A repeated internal CR run produces one visual break. CR runs before an existing newline or end of buffer are hidden, including CRLF and CRCRLF endings. This does not replay terminal cursor overwriting.
- Hide systemd ellipsis markers (`…`, UTF-8 octal `\342\200\246`), including raw-byte characters retained in mixed-encoding logs. This applies to ellipsis characters throughout syslog buffers; truncated names cannot be reconstructed from the log.
- Render ANSI SGR colors and emphasis using Emacs's built-in `ansi-color` overlays. Explicit terminal colors take precedence over syslog syntax colors; ordinary text keeps its existing highlighting.
- Hide terminal controls such as clear-screen, cursor-position and erase-line sequences, OSC title/hyperlink wrappers, short ESC controls and truncated fragments. This includes `^[e`, `^[[o`, `^[[-`, and a bare `^[` (here `^[` denotes the actual ESC byte, not literal caret/bracket text). Corrupted ESC/CSI fragments interrupted by ellipses are hidden without consuming the following ordinary text. This is a log viewer, not a terminal emulator: screen erasure, cursor movement and progress-line rewrites are not replayed.
- Preserve every source character and the buffer's modified state. Saving retains the original control bytes; copying raw buffer text may retain them too. This display feature does not repair invalid UTF-8 bytes.
- Refresh after edits and appended/auto-reverted content once Emacs has been idle for 0.25 seconds. Each refresh scans the buffer to reconstruct ANSI state; very large rapidly growing logs may take longer.

Open a log normally. For an existing Emacs session, evaluate with `M-:`:

```elisp
(load-file "~/emacstools/my-syslog-display.el")
```

Use `M-x syslog-terminal-rendering-mode` to toggle rendering in the current buffer and inspect the original controls. `M-x syslog-terminal-rendering-refresh` refreshes immediately. Disabling removes only this module's overlays, preserving bookmarks, diagnostics and other overlays. Both graphical and terminal Emacs use Emacs's supported ANSI colors; actual terminal colors depend on terminal capabilities.

Six isolated ERT tests cover unchanged text/modified state, leading/inline/repeated CR/NUL endings, complete/incomplete escape controls, preserved text following corrupted sequences, Unicode/raw-byte ellipses, ANSI faces, preserving unrelated overlays, repeated refresh, disabling, fontification and appended content. An additional check on the supplied serial log verifies every matching CR run and ellipsis marker has its display replacement without modifying its contents. GUI rendering was not inspected in a running user session.

The public feature name is `syslog-terminal-rendering-mode`. Its state is local to each buffer: toggle off for the original unfiltered view, toggle on for rendering. Reloading preserves an explicitly disabled view. New syslog buffers default to rendering enabled. The old commands `my/syslog-display-mode` and `my/syslog-display-refresh` remain compatibility aliases. The sixth test covers interactive toggling, preserving the unfiltered view on reload and the old command alias.
