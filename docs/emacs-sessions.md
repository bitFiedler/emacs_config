# Emacs sessions and split layouts

`emacstools/my-emacs-sessions.el` saves independent Desktop sessions on normal
exit when file buffers are open. `my/session-max-count` defaults to 10;
`my/session-save-on-exit` defaults to `t`. `my/helm-sessions` restores a selected
session; `my/restore-last-session` restores the most recently saved one.
Command-line chooser requests wait for initial window setup.

## Layout and active buffers

The selected frame's split layout is now saved separately as `windows.el` in
its session directory. It records the displayed buffers, selected pane,
per-window point, scroll positions and relative split sizes using Emacs
`window-state-get` / `window-state-put`. `my/session-restore-window-layout`
defaults to `t` and controls saving/restoring this state. The outer frame
position/size and other frames remain independent. Files are opened before
applying the layout, including older Desktop entries queued for lazy loading.
The selected pane becomes the active buffer again.

Older sessions whose `desktop-saved-frameset` is nil and which lack `windows.el`
contain no recorded split layout; their files still restore normally. Recreate
the desired split once and save a new session. Invalid window data produces a
warning without preventing file restoration. Session snapshot/lock preservation
and the Elpy restoration guard remain in effect.

Reload with `M-: (load-file "~/emacstools/my-emacs-sessions.el")`. Arrange the
panes, then run `M-x my/save-current-session` to save immediately, or exit
normally to use automatic saving. Restore through `M-x my/helm-sessions`.

## Scope and recovery

The window state is data read with `read`, not evaluated as Lisp code. It is
written atomically beside `.emacs.desktop` and `files.txt`. This restores the
selected frame, not a multi-frame desktop or a running terminal/utility process.
Only buffers actually restored by Desktop can recover their original contents;
missing files or transient buffers may prevent their original pane from returning.
Window sizes adapt to the current frame and its minimum window sizes.

Normal Desktop file restoration loads a temporary snapshot, leaves the source
session and its lock untouched, opens pending buffers and then restores the window
state. An old `elpy-mode` flag is skipped unless Elpy is already globally enabled;
restoring a session does not call `elpy-enable`.

## Validation

Ten isolated ERT checks cover locked-desktop snapshots, cleanup on refusal/quit,
startup chooser scheduling, old Elpy flags, explicit Elpy activation, split and
active-buffer restoration, per-window point, unchanged frame dimensions,
old file-only sessions and invalid layout data. The split test closes both
file buffers before restoring, and exercises explicit lazy Desktop entries.
Run `emacs -Q --batch -l emacstools/my-emacs-sessions-tests.el`.

The same ten checks also passed in an isolated `emacs -Q -nw` terminal frame
using the batch ERT runner, without loading the live init.
