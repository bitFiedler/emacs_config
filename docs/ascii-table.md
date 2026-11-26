# ASCII and Latin-1 reference

Open the reference with `M-x ascii-table`, `M-x ascii-table-hex`, or `F10` in
C/C++ buffers. The personal wrapper shows decimal, hexadecimal and character
values together, covering **0–255** by default:

```text
┌─────┬──────┬──────────┐
│ dec │ hex  │ val      │
├─────┼──────┼──────────┤
│  10 │ 0x0A │ LF (^J)  │
│  13 │ 0x0D │ CR (^M)  │
│  65 │ 0x41 │ 'A'      │
│ 124 │ 0x7C │ '|'      │
│ 255 │ 0xFF │ 'ÿ'      │
└─────┴──────┴──────────┘
```

The sample rows above are excerpts. The actual table includes every value up
to the chosen limit, with repeated column groups fitted to the window width.
Borders are subdued; headings and numbers use syntax faces from the current
theme. No Nerd Font is required. Terminal Emacs needs Unicode box-drawing and
Latin-1 glyphs in its terminal font.

Control characters use their names and caret notation, for example `NUL (^@)`,
`TAB (^I)`, `CR (^M)` and `ESC (^[)`. Printable characters are quoted so that
characters such as `|` are distinguishable from the table borders. `SPC` is
space, `NBSP` is nonbreaking space and `SHY` is soft hyphen. C1 controls
(128–159) are represented as `U+0080` through `U+009F`. No actual control bytes
are inserted into the reference buffer.

ASCII defines values 0–127. The extended range 128–255 is displayed as Latin-1
characters, not CP437/Windows-1252 or UTF-8 byte decoding. A byte's appearance
in another encoding can differ from the character shown here.

The table is read-only. Press `q` to quit and `g` to refresh, including after
resizing or splitting the window. `revert-buffer` refreshes it too.
`my/ascii-table-columns` defaults to nil (automatically fit up to four groups);
set it to an integer from 1 to 4 to choose a fixed layout, then press `g`.
A fixed layout may require horizontal scrolling in a narrow window.

All legacy commands remain available: decimal and hexadecimal entry points
show both bases; `M-x ascii-table-octal` additionally includes an `oct` column.
An explicit numeric prefix limits the last value, for example
`C-u 127 M-x ascii-table`. The bundled upstream `ascii-table.el` is unchanged;
the personal layout is implemented in `my-ascii-table.el`.

Reload in an existing session with `M-:` and reopen the table or press `g`:

```elisp
(load-file "~/emacstools/my-ascii-table.el")
```

Four isolated ERT tests check combined bases and pipe/extended representations,
control-byte safety, read-only/quit behavior, narrow-window layout, refresh,
explicit limits and the legacy hexadecimal/octal commands:

```sh
emacs -Q --batch -l emacstools/my-ascii-table-tests.el
```
