# emacs-lsp-booster Unicode string patch

The local branch `bugfix/Issue/43` in the
`emacstools/emacs-lsp-booster` submodule contains commit
`4e56b719913d872ea922bab4a2484d0dca4068b6`, based on upstream
`004bb508c9a2d2877b9145fcccd5437f23a0b669`.
The portable mail patch is [emacs-lsp-booster-unicode.patch](patches/emacs-lsp-booster-unicode.patch).
Nothing has been pushed and no pull request has been opened.

## Upstream issue and proposed submission

This patch targets [issue #43: Emacs 30.2 libjansson UTF-8 decoding](https://github.com/blahgeek/emacs-lsp-booster/issues/43),
which reports raw UTF-8 bytes in ElDoc buffers. The commit includes `Fixes #43`.
The Git branch is `bugfix/Issue/43`; Git does not allow a leading slash.

**AI disclosure:** OpenAI Codex developed the fix and regression tests at the
owner's request and ran the automated validation. No independent human code
review is claimed. This disclosure is included in the patch commit too.

Suggested pull-request title: **Fix Unicode string constants read from binary JSONRPC buffers**.
Suggested pull-request description:

> Fixes #43. Eglot/jsonrpc reads generated Lisp forms from an unibyte process
> buffer, so literal UTF-8 string constants become raw bytes. Emit non-ASCII
> string characters as fixed-width Lisp Unicode escapes, preserving ASCII and
> unibyte instruction strings. Add binary-buffer reader regression coverage
> for plist, alist and hash-table output, including BMP and supplementary
> characters. All Rust tests and the release build passed; a framed LSP probe
> confirmed correct Unicode with the unchanged reader. Unicode symbol names
> used as keys are outside this patch's scope.
>
> AI disclosure: This fix and its regression tests were developed by OpenAI
> Codex at my request. Automated validation was run by the AI assistant;
> independent human review has not yet been performed.

The proposal is prepared locally; no issue comment or pull request has been posted.

## Problem and fix

Eglot/jsonrpc receives LSP output in a **binary/unibyte** buffer. The booster
writes literal UTF-8 in generated Lisp string constants, then its existing
Emacs adapter calls `read` directly on that binary buffer. Non-ASCII constants
are read as UTF-8 bytes rather than Unicode characters. For example, clangd's
return-type arrow **→** (U+2192) becomes the three bytes **E2 86 92**, displayed
as `\342\206\222` or replacement glyphs. These are not terminal control
commands. German, Chinese and supplementary-plane characters are affected too.

The Rust patch emits non-ASCII **string constants** using fixed-width Lisp
Unicode escapes: `\u2192`, `\u00fc`, `\U0001f680`, etc. ASCII strings retain
the previous representation. Bytecode instruction strings remain explicitly
unibyte and retain their existing byte escapes. No JSONRPC transport coding,
LSP byte lengths or Elisp adapter are changed. This patch addresses string
constants, not arbitrary Unicode symbol names used as plist/alist keys.

The old tests read bytecode from decoded files/strings, which hid this issue.
The test template now also encodes the generated form as UTF-8, inserts it in
an unibyte Emacs buffer and runs the real `read`/bytecode execution path. The
comparison covers plist, alist and hash-table representations, Latin-1, BMP,
supplementary-plane Unicode, control characters, quotes/backslashes and digits
following Unicode escapes.

## Validation

```sh
cd emacstools/emacs-lsp-booster
cargo test --locked
cargo build --release --locked
```

All Rust tests passed (five library tests, one CLI test and two integration
tests), including the existing completion/diagnostic fixtures and 100,000-item
array/map cases. A separate framed-LSP subprocess test reproduced corruption
with the installed `/usr/bin/emacs-lsp-booster` and read correct Unicode from
the patched release binary using the unchanged binary-buffer Lisp reader.
There is an existing unrelated unused `CommandFactory` import warning.

For an upstream submission, the commit/patch contains only the Rust string
serialization change and regression tests, not the personal Emacs type-summary
feature. Start a clean branch at the patch's parent, or rebase it against the
upstream revision being reviewed, and apply with:

```sh
git am /absolute/path/to/emacs-lsp-booster-unicode.patch
cargo test --locked
```

The configuration repo pins this **local, unpublished** submodule commit.
Before publishing that parent repo update for other devices, publish the
submodule branch to an accessible fork/upstream or supply the commit through
an explicit local transfer. A fresh `git submodule update` cannot fetch a
commit that exists only in this checkout. The mail patch is included for
review and manual application; applying it elsewhere can produce a different
commit hash because committer metadata differs.

## Local installation and use

The patched release executable is installed at
`~/.local/bin/emacs-lsp-booster`. The packaged `/usr/bin` executable is
untouched. On the inspected device `~/.local/bin` precedes `/usr/bin` in PATH.
Verify in the running Emacs:

```elisp
(executable-find "emacs-lsp-booster")
```

It should return the user-local path. Restart a currently connected server
with `M-x eglot-reconnect`; an already running booster process continues using
the old binary until reconnected. Then move point to request a fresh hover.
No temporary Unicode-decoding advice is installed in `my-eglot-eldoc.el`.
Future native builds use the patched submodule source through `build-native.py`.
