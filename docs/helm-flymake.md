# Helm Flymake diagnostics

Run `M-x helm-flymake` for all errors, warnings and notes already reported in the current buffer. Use `C-u M-x helm-flymake` for open buffers belonging to the current project. This does not start servers, check unopened files, or trigger new checks. Reopen the chooser to refresh its snapshot.

- Type to filter by buffer, position, severity or message.
- Move selection to follow automatically (default).
- `C-c f`: toggle following for this Helm session.
- `C-z`: preview manually, including when following is off.
- `RET`: accept the selected location and close Helm.
- `C-g`: cancel and restore the original editing position and window layout.

Set `helm-flymake-follow` to `nil` to disable automatic following by default. Existing `helm-flycheck` remains available for Flycheck buffers. No global shortcut is replaced. Locations use markers, so edits before them track naturally; diagnostic messages are a snapshot. All severities remain separate, even when the gutter combines markers.

Load into a running session with `M-: (load-file "~/emacstools/my-helm-flymake.el")`. Helm loads only when the command is invoked. Requires the existing Helm package and built-in Flymake/project libraries.

Validation: isolated ERT covers severity collection, location ordering, narrowed buffers, follow setup, its toggle binding and cancellation after preview. Real Helm source/header construction is also tested with lexical preview closures (Emacs 31 compatibility). An explicit preview help header avoids Helm trying to interpret a compiled closure as a list. Interactive GUI appearance was not verified.
