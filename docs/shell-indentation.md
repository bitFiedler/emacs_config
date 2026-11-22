# Shell indentation

`my-shell-indentation.el` keeps shell indentation predictable in `sh-mode` and `bash-ts-mode`. It detects both tabs versus spaces and the indentation step from existing code. The fallback is four display columns (`my/shell-indent-offset`).

`my/shell-indent-detect-width` defaults to `t`. Width detection counts positive steps of 1–8 columns between a space-indented block opener (`then`, `do`, `else` or `{`) and its first code line. It uses the most frequent step and ignores blank lines, comments, multiline strings and arbitrary continuation alignment. Tied or absent evidence falls back to `my/shell-indent-offset`; malformed zero-column bodies do not vote. This is a conservative heuristic, not a full inference of every shell layout. Tab-only indentation cannot reveal its intended display width, so it uses the fallback. Unless explicitly configured, `tab-width` follows the effective `sh-basic-offset`.

`my/shell-indent-tabs` defaults to `detect`: use tabs or spaces according to the majority of indented code lines in the existing file. Leading whitespace containing a tab votes for tabs; spaces-only indentation votes for spaces. Blank lines, comments and multiline string content do not vote. Ties and files without indented code default to spaces.

Set `my/shell-indent-tabs` to `t` to force tabs or nil to force spaces. Set `my/shell-indent-detect-width` to nil to always use `my/shell-indent-offset` instead of detecting a width. Explicit file/directory-local `indent-tabs-mode`, `sh-basic-offset` and `tab-width` settings take precedence, including when reloading the module. Interactive `shell-mode` (a comint terminal buffer) is unchanged; classic shell-script editing uses `sh-mode`.

## Shell modes and ShellCheck diagnostics

For examples explaining warning codes such as SC1090, use `C-c ! h` for
offline help, or hover/pause on the diagnostic. See
[offline ShellCheck help](shellcheck-offline-help.md). Flycheck's `C-c ! e`
also uses the local wiki; `M-x my/shellcheck-update-docs` updates the copy
explicitly when a network connection is available.

`sh-mode` edits shell scripts; `bash-ts-mode` edits Bash scripts using
tree-sitter. `shell-mode` is the interactive shell opened with `M-x shell`,
not the mode for editing a script. The indentation module and the Flycheck
ShellCheck checker apply to the script modes, not interactive `shell-mode`.

Flycheck's `sh-shellcheck` checker runs the external `shellcheck` executable
for both `sh-mode` and `bash-ts-mode` in the installed Flycheck version.
ShellCheck reports shell syntax and semantic issues such as unsafe unquoted
expansions; it does not format or indent the buffer.

Check the dependency on each machine:

```bash
if command -v shellcheck >/dev/null 2>&1; then
    shellcheck --version
else
    # Debian, Ubuntu, Pop!_OS, including Debian/Ubuntu under WSL:
    sudo apt update && sudo apt install shellcheck
fi
```

The checked Pop!_OS installation has `/usr/bin/shellcheck`, version 0.9.0.
In Emacs, `M-: (executable-find "shellcheck")` checks whether Emacs can find
it in its executable search path. No package installation is needed there.

For a script buffer, use `M-x flycheck-mode`, then
`M-x flycheck-select-checker RET sh-shellcheck RET`. Run
`M-x flycheck-verify-setup` to inspect availability and
`M-x flycheck-list-errors` for diagnostics. If ShellCheck is installed outside
Emacs's search path, customize `flycheck-sh-shellcheck-executable` to its
absolute path.

Flycheck is enabled automatically in programming modes, including `sh-mode`
and `bash-ts-mode`, by `my-flycheck-appearance.el`. Checker selection remains
automatic; select `sh-shellcheck` explicitly when you want to use it directly.
This configuration also starts Eglot with `bash-language-server` for shell
scripts; Eglot normally displays its diagnostics through Flymake. Eglot and
Flymake remain enabled. `helm-flycheck` provides a diagnostic chooser; it does
not enable checking itself. See [Flycheck appearance](flycheck-appearance.md)
for icons, highlighting and activation in already-open buffers.

## Why an if body could stay at column zero

In the installed Emacs 31.1.50, `bash-ts-mode` uses tree-sitter for parsing/fontification but still uses `smie-indent-line` for indentation. `dtrt-indent-global-mode` enables indentation detection in programming buffers. For SMIE modes, dtrt-indent delegates to `smie-config-guess`, which learns contextual rules from the file's current layout.

An inconsistently indented shell file can therefore teach SMIE that an if body belongs at column zero. `sh-basic-offset` can still show 4 while the learned rules override it. Changing only tab-width or the basic offset does not remove those rules.

The personal module prevents dtrt-indent from enabling in shell buffers, clears previously learned buffer-local SMIE rules and restores normal shell indentation. It detects tab/space style independently without learning the erroneous zero-column block rules. Other modes keep dtrt-indent behavior. Explicit mode-level SMIE customizations are retained. The module loads before the global dtrt-indent mode is enabled, and a targeted reload also repairs existing shell buffers without changing their text, restarting their mode or restarting Eglot.

## Apply to an existing buffer

Use `M-:`:

```elisp
(load-file "~/emacstools/my-shell-indentation.el")
```

Then indent with `TAB` on a line, or `C-x h` followed by `C-M-\` for the whole buffer. Save after reviewing the indentation changes. The load itself does not reindent or save files. Configure `my/shell-indent-offset`, `my/shell-indent-detect-width` and `my/shell-indent-tabs` through Customize or Lisp and reload/apply `my/shell-indent-apply` to update an existing shell buffer. Detection runs on mode setup and targeted reload/apply; it does not reformat text automatically.

These commands use Emacs indentation. `eglot-format` is a separate language-server formatting operation and may depend on an external formatter and its settings; this change does not claim to configure that operation.

## Validation

Eleven isolated ERT tests cover detected 2-, 3-, 4- and 8-column steps and emitted nested indentation, width fallback for ties/zero-column bodies/tab-only files, disabled detection, local width overrides, alignment/quoted-opener exclusion, and tab/space detection and emitted indentation in classic and tree-sitter Bash modes, ignored string/comment content, ties and explicit settings, unchanged interactive shell buffers, nested blocks, recovery after the real dtrt/SMIE guess, preservation of text/modified state during repair, and delegation for other modes. The reported file was also indented in memory with global dtrt-indent enabled: both affected lines received four spaces. No script was executed and the source file on disk was left untouched.
