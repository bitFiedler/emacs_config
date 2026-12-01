# ShellCheck source resolution for target filesystem paths

Shell scripts built into an image often source `/bin/helpers.sh`, while the
checkout stores it under an overlay directory. Configure **analysis roots**
instead of changing scripts or executing helpers in the editor.

ShellCheck's `source-path` also roots absolute paths: `/bin/helpers.sh` can
resolve as `<overlay-root>/bin/helpers.sh`. Use the overlay root, not its `bin`
subdirectory. ShellCheck parses sourced files; it does not run shell commands.

A project `.shellcheckrc` can contain:

```text
external-sources=true
source-path=SCRIPTDIR/../../shared_overlay
source-path=SCRIPTDIR
```

This example assumes scripts under `images/<overlay>/bin` and a shared root at
`images/shared_overlay`. Adjust for actual directory depth. Do not select the
first same-named file anywhere in the repository: several target overlays can
contain different files with that name. Explicit roots make the choice clear.

## Emacs: Eglot and standalone Flycheck

Some clients pass their own `--source-path` arguments, which override rc search
paths. Also, stdin checking does not identify the original filename to ShellCheck.
Set an explicit analysis root for both clients in project directory locals:

```elisp
((sh-mode
  . ((flycheck-shellcheck-follow-sources . t)
     (flycheck-shellcheck-args
      . ("--source-path=/path/to/project/images/shared_overlay:/path/to/project"))
     (eglot-workspace-configuration
      . (:bashIde (:shellcheckExternalSources t
                   :shellcheckArguments ["--source-path=/path/to/project/images/shared_overlay:/path/to/project"])))))
 (bash-ts-mode
  . ((flycheck-shellcheck-follow-sources . t)
     (flycheck-shellcheck-args
      . ("--source-path=/path/to/project/images/shared_overlay:/path/to/project"))
     (eglot-workspace-configuration
      . (:bashIde (:shellcheckExternalSources t
                   :shellcheckArguments ["--source-path=/path/to/project/images/shared_overlay:/path/to/project"])))))
)
```

Merge these sections with existing settings rather than replacing an entire
`.dir-locals.el`. Add both mode entries because these major modes do not share
a shell-script-specific parent for directory-local inheritance. Preserve other
`:bashIde` options already in use, and adjust absolute paths per checkout.
Bash-language-server settings depend on its installed version; the tested
version accepts `shellcheckArguments` and `shellcheckExternalSources`.

After restoring/changing directory locals, apply in each open shell buffer:

```elisp
(progn
  (hack-local-variables)
  (when (and (fboundp 'eglot-managed-p) (eglot-managed-p))
    (eglot-signal-didChangeConfiguration (eglot-current-server))))
```

Then use `M-x flycheck-buffer` for standalone Flycheck. Reconnect Eglot if the
running server does not pick up settings. The current diagnostic policy uses
Flymake while Eglot manages a buffer and Flycheck otherwise.

## Limits and checks

- Following sources improves cross-file variable/function analysis; it does not
  add general undefined-function checking. An unknown shell command could be an
  external executable supplied by the target image.
- The language server's source navigation/completion resolver is separate from
  its ShellCheck source paths. Correct linting does not prove navigation mapping.
- Validate from outside the checkout and through stdin/client invocation. Ensure
  SC1091 disappears without disabling the warning, and retain other diagnostics.
- Scripts and helpers must remain unexecuted during validation. Never run or source
  a deployment/rescue script merely to inspect its function names.

Sources: [ShellCheck manual](https://github.com/koalaman/shellcheck/blob/master/shellcheck.1.md),
[SC1091](https://www.shellcheck.net/wiki/SC1091),
[Bash language server](https://github.com/bash-lsp/bash-language-server).
