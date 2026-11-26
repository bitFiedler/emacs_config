# Copying mixed-encoding logs to the system clipboard

`my-clipboard-export.el` wraps the configured `interprogram-cut-function`
after clipboard setup. It works with the selected native GUI or Wayland
writer rather than changing clipboard backends. Loading it into an existing
session also wraps the current writer; repeated loads do not wrap recursively.
When no external writer is configured, it does not install a new backend.

Some serial logs contain incomplete UTF-8 sequences, for example a lone `0xE2`
where a three-byte character was truncated. Emacs preserves these as raw-byte
characters. `M-w` can put them into the kill ring, but those raw bytes do not
form valid Unicode text for external applications. A terminal/Wayland/Windows
clipboard bridge or browser can then fail to paste the copied text. This is
separate from whether syslog rendering hides controls on screen.

The wrapper replaces undecodable bytes **only in the external clipboard text**
with `�` (U+FFFD), preserving valid Unicode. Unibyte text is decoded as UTF-8
before replacing undecodable bytes. The buffer, file and original kill-ring
entry remain unchanged, so Emacs's internal copy still retains the raw data.
This does not reconstruct missing bytes or assume an incomplete character was
an ellipsis. The replacement count is reported in the minibuffer and
`*Messages*`, for example:

```text
Clipboard: replaced 3 invalid bytes with "�"; original text preserved
```

`my/clipboard-invalid-byte-replacement` controls the replacement text; set it
to an empty string to omit invalid bytes instead. This is not a control-code
filter: valid ESC, CR and NUL characters are not removed by this helper.
Syslog's display-only overlays remain separate and are not copied as rendered
text. Existing paste/CRLF/timeout handling is unchanged.

Apply in an active session using `M-:`, then select the original lines and run
`M-w` **again**:

```elisp
(load-file "~/emacstools/my-clipboard-export.el")
```

Previously exported clipboard data is not rewritten automatically. If you
change the clipboard backend later, run `M-x my/clipboard-export-enable` or
reload the module after that change. To restore the unwrapped writer for
diagnosis, evaluate:

```elisp
(when (eq interprogram-cut-function #'my/clipboard-copy)
  (setq interprogram-cut-function my/clipboard--original-cut-function))
```

Four isolated ERT tests cover valid Unicode, incomplete UTF-8/raw bytes,
preserving the source buffer and original kill-ring entry, delegation, repeated
setup and a missing backend. An additional check on the reported three log
lines found three raw-byte characters and produced Unicode clipboard text
without modifying the source. The live Windows clipboard bridge/browser was
not available for an end-to-end paste test.

```sh
emacs -Q --batch -l emacstools/my-clipboard-export-tests.el
```
