# local-file-history: research, design and implementation status

**Status: initial implementation enabled in the configuration, 27 November 2026.**

Use the [runtime usage/recovery guide](local-file-history-usage.md) for the
commands and policies currently supported. The remainder records the original
research and broader design requirements; descriptions of proposed capabilities
are a roadmap, not a claim that all stages are complete.

Implemented: separate personal config, Python/SQLite/zstd worker, disk baselines
and save pre/post images, unsaved LFH1 drafts, periodic and pre-deletion captures,
Helm/built-in history selection, region mark/apply with strict safety checkpoints,
Ediff, labels, protected cleanup previews, backup verification and merge restore.
The former 30-second-idle-only default is supplemented by a **five-second
continuous-edit checkpoint** and pre-deletion captures after the reported C-k
crash. Ordinary backups, autosave and persistent undo remain enabled.

Differences from the full proposal are explicit in the runtime guide: bounded
rather than progressively paged scans, text-encoding/ambiguity restrictions on
selective recovery, backup merge rather than exact generation switching,
path-based identity rather than full rename/reuse tracking, and retained failed
staging/view evidence. Physical power-cut/Waypipe failure testing is not claimed.

## Findings in the current configuration

The active `.emacs` does more than the quoted numbered-backup settings:

| Existing mechanism | Current behavior |
| --- | --- |
| Numbered backups | Includes version-controlled files; copies to `~/.emacs.d/backups/`; keeps 10 newest and 2 oldest versions. |
| `my/force-backup-on-save` | Resets `buffer-backed-up` before saving existing files smaller than 20 MiB, requesting another backup on each save. Above that threshold it does not force an extra backup. |
| Auto-save | Uses `~/.emacs.d/auto-saves/`; configured character interval is 2000. The interval is not a complete description of Emacs's idle auto-save behavior. |
| Persistent undo | `undo-fu-session-global-mode`, stored in `~/.emacs.d/undo-fu-session/`, already using zstd (`zst`). |
| Undo navigation | Vundo is available through `C-c u`. |

Ordinary Emacs backups preserve the previous on-disk contents when a backup
is made. Your extra hook requests that protection repeatedly; it still does
not create a searchable revision timeline or capture every unsaved editing
state. See [GNU Emacs saving and backup hooks](https://www.gnu.org/software/emacs/manual/html_node/elisp/Saving-Buffers.html).

On the inspected device, Emacs is **31.1.50**, SQLite support is available,
Ediff is installed with Emacs, and `/usr/bin/zstd` reports **1.5.5**. The other
device must be checked separately. No package installation was performed.

## What the CLion reference contributes

CLion's Local History records revisions independently of Git. It offers a
timestamped history, comparison against the current file, recovery of a whole
file or selected changes, deleted-file recovery, labels and content search.
Its documented default retention is five working days, meaning days on which
the file was modified. It can observe IDE and external changes, but retained
revisions are not permanent. These are reference behaviors, not promises about
an Emacs implementation. [JetBrains Local History documentation](https://www.jetbrains.com/help/clion/local-history.html)

The useful target here is an editor-owned history for tracked **and untracked**
local files, with a practical browser and recovery workflow, separate from Git
commits and separate from ordinary undo.

## Existing Emacs options reviewed

| Option | Useful coverage | Gap relative to the proposal |
| --- | --- | --- |
| Current numbered backups | Already requests save-by-save backups for smaller files. | No integrated timeline, labels, draft checkpoints or comparison/restore workflow. |
| `undo-fu-session` + Vundo | Already installed; persistent undo/redo with compression. | Undo data is tied to matching buffer contents; it is not an independent archive of file snapshots. |
| `real-backup` | Closest existing package: timestamped save copies, zstd support, candidate previews, diff viewing and restore commands. | Reviewed code centers on save-time copies and its own completion/diff workflow; the broader proposed draft, identity and project-event model needs additional work. |
| `backup-each-save` | Small package that copies each saved version into a timestamped directory tree. | Basic capture layer, not the complete proposed browser/storage model. |
| Magit WIP | Automatic recovery refs for tracked Git files around relevant actions. | Does not cover untracked/non-Git files; storage is Git objects rather than the requested zstd snapshot store. |

Sources: [undo-fu-session upstream mirror](https://github.com/emacsmirror/undo-fu-session),
[real-backup documentation](https://github.com/abougouffa/real-backup) and
[implementation](https://raw.githubusercontent.com/abougouffa/real-backup/main/real-backup.el),
[backup-each-save implementation](https://raw.githubusercontent.com/conornash/backup-each-save/master/backup-each-save.el),
[Magit WIP manual](https://docs.magit.vc/magit/Wip-Modes.html).

**Recommendation:** a `real-backup` adapter is the smaller option if only saved
versions plus a picker are wanted. For the broader target described below,
use a dedicated `local-file-history` module built on Emacs facilities and zstd.
That recommendation is a design judgment, not a claim that every available
package has been exhaustively surveyed. Do not vendor or rename an upstream
package's implementation merely to obtain the requested feature name.

For this proposal, **use the dedicated implementation**, not `real-backup` as
an active dependency. No `real-backup` submodule is needed at this stage. If
that decision changes, the owner's requirement is to add the upstream
`https://github.com/abougouffa/real-backup` as a pinned Git submodule at
`emacstools/real-backup`, rather than copying its implementation into the repo
or installing a second independent package copy. Document the adapter boundary
and prevent two capture systems from recording the same events accidentally.

## Separate configuration file

Keep **all personal settings for this feature** in the planned
`emacstools/local-file-history-config.el`, linked by the installer as
`~/emacstools/local-file-history-config.el`. This includes activation, storage
location, capture/exclusion policies, idle timing, compression, retention,
budgets, comparison/picker choices, icon/face overrides and feature-specific
bindings. The init should contain only the small integration/load entry.

The reusable Emacs integration belongs in `emacstools/local-file-history.el`;
the recommended storage/comparison engine is a separate
`emacstools/local-file-history-worker.py` process, as described below.
Declare public options and faces there with sensible package defaults; keep
the owner's chosen values in the separate config file. Do not move unrelated
Emacs configuration or existing backup settings as part of this feature.
Runtime databases, snapshots and worker state belong in the device-local
history directory, never in the config file or Git.

Reloading the configuration must update supported settings without duplicate
hooks, timers or workers. Changes needing a store reopen or worker restart
must be reported and handled deliberately. Customize remains an option browser;
the separate tracked config is the authoritative source for shared personal
values. Saving a Customize override into device-local `custom.el` must not
silently create a competing shared default.

These files and the init load entry now exist; see the runtime guide for activation.

## Nerd Icons presentation

Use the existing `nerd-icons` package for history lists, Helm change candidates,
previews and status displays. Prefer mode/file-specific icons for paths and
`nf-cod-file_code` when no specific icon is available. Suggested event icons
below are present in the installed Nerd Icons Codicon data:

| Meaning | Nerd icon name |
| --- | --- |
| History/revision browser | `nf-cod-history` |
| Saved snapshot | `nf-cod-save` |
| Unsaved draft | `nf-cod-edit` |
| Labeled/protected checkpoint | `nf-cod-tag` |
| Added / removed / modified text | `nf-cod-diff_added` / `nf-cod-diff_removed` / `nf-cod-diff_modified` |
| Marked change | `nf-cod-check` |
| Deleted file | `nf-cod-trash` |
| Failed capture, stale change or conflict | `nf-cod-warning` |

Keep labels and text summaries beside icons; color or glyph shape alone must
not carry essential meaning. Use aligned, compact columns and a stable mark
column so pressing `SPC` does not move the candidate text. Match the editor
background and use readable theme faces for additions, removals, selection and
warnings; avoid bright framing and low-contrast dark blue. Previews must keep
diff syntax readable without overriding source text unnecessarily.

Provide `local-file-history-use-icons` (default enabled when supported) and
customizable faces. In terminal Emacs use the user's Nerd Font when available;
allow a text-only fallback for missing fonts or unavailable `nerd-icons`.
Font availability detection is imperfect in terminals, so an explicit off
setting must always work. Loading history must not install packages or fonts.

## Workflow flowcharts

These diagrams describe the intended behavior, not running feature code.
They are ordinary SVG images so the flowcharts also display in Markdown
previews without Mermaid support. The numbered steps below remain usable in
text-only readers.

### Recording a revision

![Capture workflow: check eligibility, freeze a payload, compress and verify it, then publish a revision; report skips and failures.](images/local-file-history-capture-flow.svg)

1. A save, idle checkpoint or manual action requests capture.
2. Check eligibility, exclusions and size before staging content. Capture the
   pre-save disk state before overwrite; capture a successful save afterward.
3. Freeze the appropriate disk bytes or draft representation. If an identical
   valid object exists, reuse it and attach event metadata without recompressing.
4. Otherwise queue zstd compression, verify the result, then publish the object
   and its metadata. Until publication succeeds, show pending/failed status.
5. Make durable revisions available in the browser. A failure must not claim
   successful protection or silently stop ordinary saving.

### Recovering changes in a selected region

![Region workflow: select a region, browse historical changes, mark with Space, apply with a, validate and checkpoint before one undoable edit.](images/local-file-history-region-flow.svg)

1. Mark a region and invoke the history browser. Scan available revisions and
   show distinct historical replacements affecting that region.
2. Preview candidates; toggle marks with `SPC`. Press `a` for marked changes,
   or the current candidate if none are marked. `RET` opens comparison instead.
3. Validate the complete batch. Stale text or conflicting alternatives require
   a rescan/choice; a hunk extending outside the region requires approval.
4. Create a safety checkpoint. If protection fails, do not apply recovery edits.
5. Apply as one undoable operation, refresh the picker and clear marks. The
   current buffer stays modified until saved explicitly with `C-x C-s`.

## UI mockups

These static mockups show a possible Emacs layout with sample `config.cpp`
contents and invented revision times. They are not screenshots of an
implemented package. Match actual theme faces and window geometry at runtime;
the proposed UI must adapt to narrow splits rather than require these widths.

### Whole-file revision browser

![Revision browser mockup: source buffer above a Helm timeline, read-only snapshot preview alongside the selected saved revision.](images/local-file-history-revisions.svg)

The source stays visible above Helm. A candidate shows date/time, capture type
and optional label. Moving selection previews the saved text; `RET` opens
comparison and `TAB` exposes actions. In a narrow split, place preview below
the list or use a separate preview window instead of truncating both panes.

### Region changes, marking and application

![Helm change picker mockup: timeout and retry changes are marked; an alternative timeout remains unmarked. Space toggles marks and a applies selected changes.](images/local-file-history-region-changes.svg)

The example selects lines 41–42. Two non-overlapping changes are marked:
restore timeout `60` and retries `3`. A different historical timeout `15`
remains unmarked because it is an alternative for the same target. Pressing
`a` applies the two marked replacements, after validation and checkpointing.
The combined preview illustrates the marked batch; moving selection must also
allow inspection of a single candidate. Use a unified diff in narrow windows.

### Ediff inspection and recovery

![Ediff mockup: read-only historical revision A on the left, editable current buffer B on the right, and a control buffer with navigation and copy keys.](images/local-file-history-ediff.svg)

Keep A historical/read-only and B current/editable. In the Ediff control
buffer, `n`/`p` navigate differences, `a` copies A to B and `q` quits. A safety
checkpoint precedes the first copy. Actual Ediff highlighting follows its
configured faces; these colors illustrate differences only. For read-only
comparison of two historical revisions, neither side is writable.

The mockups use outlines from the bundled Symbols Nerd Font Mono for the
proposed Nerd Icons, so the SVGs display those icons without requiring a
browser font installation. See the [bundled font license](../fonts/SymbolsNerdFontMono/LICENSE).
This does not change the live Emacs font/icon configuration.

## Proposed public interface

The package and feature name should be **`local-file-history`**, without `my/`.
The future implementation file would be `local-file-history.el`.

| Proposed command | Purpose |
| --- | --- |
| `local-file-history-mode` | Enable/disable recording for the current eligible file buffer. |
| `global-local-file-history-mode` | Apply recording to eligible local editing buffers. |
| `local-file-history` | Browse the current file's revisions. |
| `local-file-history-project` | Browse known files/revisions in the project, including deleted paths. |
| `local-file-history-snapshot` | Create a manual checkpoint, optionally labeled. |
| `local-file-history-compare` | Compare a revision with the live buffer, or two revisions. |
| `local-file-history-restore` | Restore a selected revision into the live buffer. |
| `local-file-history-restore-file` | Recover a missing file to a chosen destination. |
| `local-file-history-status` | Show recording state, dependency failures, pending work and storage usage. |
| `local-file-history-prune` | Preview/run retention cleanup in this history store only. |
| `local-file-history-manage` | Open the history management interface: backup, verify, restore and cleanup. |
| `local-file-history-backup` | Export a consistent, self-contained history backup to another location. |
| `local-file-history-backup-verify` | Verify a selected exported backup, including metadata and referenced objects. |
| `local-file-history-backup-restore` | Validate and restore a history store backup; does not restore source files. |

Disabling recording must leave existing history browsable. Commands remain
available through `M-x`; the proposed personal shortcuts below are not active.

## Proposed keyboard access

Use **`C-c h` (lowercase h)** as a configurable personal history prefix.
The owner requested lowercase shortcuts to avoid Shift: Helm now uses the
explicit exception `C-c H`, builds use `C-c b`, buffer comparison uses `C-c c`,
Vundo retains `C-c u` and breadcrumbs retain `C-c .`. Which-Key is enabled in
the actual config to reveal prefix continuations. Do not create placeholder
history bindings until the feature commands exist.

The previous global Helm binding at `C-c h` has been freed; no history prefix
is active yet. Check actual major/minor-mode conflicts before enabling it.
Helm Find Files retains its own local `C-c h` file/directory history command;
that utility-buffer binding should not be replaced by the editing feature.
Keep all history prefix/map definitions in `local-file-history-config.el`.
Press `C-c`, release it, then `h`, release, then the final key. No Shift is needed.

| Proposed shortcut | Action / command |
| --- | --- |
| `C-c h h` | Current file history; with an active region, its change picker (`local-file-history`). |
| `C-c h p` | Project history, including known deleted files (`local-file-history-project`). |
| `C-c h s` | Manual checkpoint (`local-file-history-snapshot`). A prefix argument, `C-u C-c h s`, should prompt for a label. |
| `C-c h c` | Choose a revision and compare (`local-file-history-compare`). |
| `C-c h r` | Choose a revision to restore into the current buffer, with preview/confirmation (`local-file-history-restore`). |
| `C-c h m` | Management: backup, verification, restore and cleanup (`local-file-history-manage`). |
| `C-c h b` | Export a history backup (`local-file-history-backup`). |
| `C-c h v` | Verify an exported backup (`local-file-history-backup-verify`). |
| `C-c h i` | Restore a history-store backup, not source text (`local-file-history-backup-restore`). |
| `C-c h ?` | Show a concise discoverable prefix/action help buffer. |

Keep destructive cleanup in management (`c`/`f`) with its scope preview; there
is no global one-keystroke force-delete binding. `r` and `i` open selection and
validation workflows, never restore something immediately. Recording toggles
remain available via `M-x local-file-history-mode` and
`M-x global-local-file-history-mode` without consuming more default shortcuts.

The same entry prefix should work in graphical and terminal Emacs. The
management buffer's letter commands are local to that read-only buffer. In
Helm, use arrows or `C-n`/`C-p` for selection, `TAB` for the proposed action
menu, and `C-g` to leave. The region picker's requested `SPC` marking and `a`
application override normal input for those characters; provide quoted input
(`C-q SPC`, `C-q a`) to search for literal spaces or `a`. This alternate input
is an implementation requirement to test, not assumed existing Helm behavior.
Do not reserve ordinary letters in the whole-file search picker unnecessarily.

In Ediff's control buffer, retain its own `n`/`p` navigation, `a` copying and
`q` exit. Leave Vundo's keymap unchanged: its `a` has a different local meaning.
Optional shortcut customization must not change the underlying public command
names or remove `M-x` access.

## Timeline, comparison and restoration

The browser should display date **and time**, event type, label, path and size.
Use local time for display and UTC plus a unique sequence for storage ordering.
Support filtering by path, date, label and event; content search can decompress
candidate revisions on demand rather than storing a second plaintext index.

Use Helm when available, with a built-in tabulated/completion fallback.
Graphical and terminal Emacs should both work. Browsing previews are read-only
snapshot contents; selecting an explicit Compare action opens the configured
comparison tool. Do not launch an Ediff session on every movement in Helm.

**Ediff is the proposed default**, configurable through
`local-file-history-diff-function`. Alternatives may include ordinary Emacs
Diff or a user function. Compare against the **current buffer**, including
unsaved edits, unless the user selects an on-disk comparison. Preserve window
layout after quitting Ediff and keep snapshot buffers read-only and outside
history recording. Ediff provides the comparison/copying primitives; the
history module supplies revision selection and protects the pre-restore state.
Ediff's availability was verified in the installed Emacs distribution.

Whole-file restoration should first checkpoint the current buffer, then replace
its contents as one undoable edit and leave it modified. `C-x C-s` remains the
explicit disk-save step. Selected-change recovery should use Ediff to copy the
wanted changes into the live buffer. Recovering a deleted file must offer its
old path or another destination, checking for a newly existing file and normal
overwrite conflicts. Never recreate a deleted file merely by browsing history.

### Proposed browsing workflow

These commands, actions and picker bindings describe the intended interface;
they are not installed commands yet.

1. In the file being edited, run `M-x local-file-history`. Show its revisions,
   newest first, with date/time, saved/draft/manual event, optional label and
   size. Moving through the list shows read-only snapshot contents on demand;
   it does not change the source buffer or start Ediff repeatedly.
2. Select a revision and press `RET` for **Compare with current buffer**. In
   Helm, `TAB` should expose the action menu: compare with current buffer,
   compare with disk, compare two revisions, view, restore, label/unlabel.
   The built-in fallback must expose the same actions through its own menu.
3. For the default two-buffer Ediff session, **A is the historical snapshot**
   and **B is the current editable buffer**, including unsaved edits. Ediff
   highlights changed sections side by side. In its control buffer, `n`/`p`
   move between differences, `a` copies the selected difference from A into B,
   and `q` quits. These are existing two-buffer Ediff bindings, verified in
   the installed `ediff-util.el`; they are not new global shortcuts.
4. Before the first Ediff copy into B, preserve a safety checkpoint of its
   current contents. Integrating this protection with Ediff is required before
   advertising selected-change restoration. Historical A remains read-only.
   Quitting Ediff should restore the previous window layout; copied changes
   stay in B, undoable and unsaved until `C-x C-s`.

**Restore whole revision** is a separate explicit action, with a preview and
confirmation of the chosen revision. It checkpoints current text and replaces
the buffer as one undoable edit. Comparing or viewing alone never restores.
**Compare two revisions** asks for a second revision and opens two read-only
snapshots; it does not use or modify the working buffer. Custom comparison
functions must preserve these read-only and checkpoint guarantees or offer
view-only comparison when they cannot.

For a deleted file, use `M-x local-file-history-project`, choose its known path,
then a revision and **Recover file**. Offer the original or an alternate path.
This works only for files already recorded; browsing does not recreate them.

### Region history and selective application in Helm

When a region is active, `M-x local-file-history` should open a **change picker
scoped to that region**, rather than just the whole-file revision list. Without
an active region, keep the whole-file browser described above. Provide an
explicit action to switch between region changes and whole-file revisions.
This is a requested design requirement, not an implemented Helm command.

Compare each available revision directly with the frozen current-buffer text
at invocation, including unsaved edits. List every distinct differing hunk
whose current-buffer range intersects the selected region. This is a list of
historical alternatives relative to the working buffer, not a chronological
patch series that can safely be replayed in arbitrary order. Coalesce identical
replacements at the same target range across revisions, retaining their source
timestamps/labels so repeated saves do not flood the picker. Keep different
alternatives for the same range visible as separate candidates. Content
identical to the current text produces no change candidate.

Each candidate should show source date/time, label, current line range and a
short change summary. Preview the current text and proposed historical
replacement as a diff, highlighting added/removed lines. Narrow windows should
use a unified preview when side-by-side text would be unreadable. Load older
revisions progressively, show scan progress and allow cancellation; never
silently present a partial scan as the complete history.

| Key in this Helm change picker | Requested action |
| --- | --- |
| `SPC` | Toggle the mark on the current change. Show a visible selection indicator and count; do not apply yet. |
| `a` | Apply all marked changes; when nothing is marked, apply only the current change. |
| `RET` | Open an explicit comparison for the current candidate using the configured comparison tool. |
| `C-g` | Leave the picker without applying pending marks. Previously applied edits remain undoable. |

These bindings belong only to the change picker's Helm map. In particular,
`SPC` must toggle a mark even while Helm input has focus, rather than insert a
space or invoke its normal preview action. Text filtering must still support
queries containing spaces or `a` through the quoted-input path documented
above. The
built-in fallback should expose equivalent mark/apply actions. No global
`SPC` or `a` binding changes are proposed.

Application must follow these rules:

- Preserve a safety checkpoint before editing. Apply the exact historical
  replacement text to the corresponding current-buffer range, never the
  rendered diff or its `+`/`-` decorations.
- Validate all marked changes before modifying anything. Non-overlapping
  changes from different revisions may be combined. Overlapping alternatives,
  including competing insertions at the same position, must be reported for
  the user to choose between; do not guess an order or partially apply a batch.
- A diff hunk may extend beyond the region. Show its complete affected range
  and require explicit approval before applying an extension outside the
  selected region. Do not silently replace neighboring unselected text.
- Handle historical insertions/deletions and shifted line numbers through
  content-based diff mapping, not by reusing old line numbers. For zero-width
  target ranges, include insertion anchors inside the region, including its
  endpoints, and make their location clear in the preview. If matching is
  ambiguous, report it instead of choosing an unrelated repeated block.
- If the live buffer changes after the picker opens, invalidate its candidates
  and offer a rescan. Validate the expected text again immediately before
  applying. Reject a stale batch without any partial edits.
- Apply a validated batch as one undoable operation, using stable positions
  or descending target order so earlier replacements cannot shift later
  targets. Leave the buffer modified and unsaved; `C-x C-s` saves normally.
  After applying, refresh the picker against the new buffer state and clear
  its marks. Preserve the original selected scope using adjusted markers.

The whole-file browser can continue to use Ediff for normal inspection. This
region picker adds direct selective recovery with the requested `SPC`/`a`
workflow; safe batch application needs its own implementation and tests.

## Management interface: backup, restore and forced cleanup

Provide `M-x local-file-history-manage` as a dedicated read-only management
buffer, with Nerd Icons, clearly named actions and Helm selection of stores,
backup destinations, archives and cleanup scope. Use built-in selection when
Helm is unavailable. Keep management separate from the region-change picker;
its `SPC`/`a` editing workflow must remain unchanged.

Show the active store/device/generation, health, revision/file/protected counts,
compressed-object bytes, database/staging/quarantine usage, queued jobs and
last successfully verified backup. Report backup and cleanup progress with
cancel controls. Unknown or unverified states must be labeled as such rather
than displaying a reassuring success icon.

| Proposed key, in management buffer only | Action |
| --- | --- |
| `b` | Back up history to a chosen destination. |
| `v` | Verify an exported history backup. |
| `i` | Restore/import a history backup, with validation and activation preview. |
| `c` | Preview/run normal cleanup now, without waiting for its schedule. |
| `f` | Open advanced/forced cleanup choices and their impact preview. |
| `g` | Refresh status. |
| `q` | Quit the management buffer. |

### Exporting the complete history elsewhere

The default export should contain **all committed revisions in the selected
store**, including labels, file/path identities, coding metadata and every
referenced immutable object. This is different from the earlier metadata-only
recovery backups. Include a versioned manifest with store/schema identifiers,
backup ID, UTC creation time, object inventory and hashes. Do not export live
locks, SQLite journals, transient process state or incomplete staging as normal
history. Offer to drain pending captures first, or explicitly report that the
backup contains only revisions committed at its snapshot boundary.

Create a consistent metadata snapshot using SQLite's backup API, while holding
the store's mutation coordination long enough to establish its exact object
inventory and durable backup lease. Pin those objects against pruning until
copy/verification completes or the interrupted backup is reconciled. New
captures may then proceed while the background worker copies the pinned set.
SQLite's backup API covers the database, **not** the external objects; do not
assume an ordinary recursive copy of the live directory is a consistent export.
See the [SQLite backup API](https://www.sqlite.org/backup.html).

Use a new uniquely named backup directory at the chosen destination; never
overwrite an existing verified backup in place. Copy independent `.zst`
objects, a standalone metadata database and the manifest. Avoid hard links to
the live store: an independent backup must not share its only payload files.
Normalize transient worker/job/lease bookkeeping in the copied database only;
it must not revive stale runtime ownership when restored.
Already compressed objects do not need an additional outer compression pass.
Verify metadata integrity, reference completeness, decompressed content hashes
and byte sizes; sync the destination files/directories and publish a completion
marker last. The UI reports **verified complete** only after all steps succeed.

A cancelled, disconnected or disk-full export remains clearly partial and
must not be offered as a complete restore source. Reconcile its durable job
and object lease on restart, offering resume or removal of its own partial
directory. Never remove unrelated files at the destination. Verification and
completion markers are not substitutes for destination filesystem durability;
report when a destination cannot supply the required sync/rename semantics.

Allow another local directory, mounted external device or supported mounted
backup destination. An SSH transfer backend can be added separately; it must
verify at the receiver and distinguish partial transfer from a completed backup.
Do not place the destination inside the live store, and exclude exports from
automatic history enrollment. Backups remain unchanged if the live store is
later pruned. Export retention/deletion is a separate explicit policy; normal
history cleanup must not delete exported backups.

### Restoring history safely

**Restore history** restores the history database/objects, not the user's source
files. Recovering source content still requires selecting a file/revision and
applying the normal recovery workflow. Restoring an archive must never execute
configuration from it or silently alter Emacs settings.

1. Choose an export through Helm; show its device, timestamp, revision count,
   schema compatibility and verification result. Reject incomplete/incompatible
   or corrupt exports without touching the active history.
2. Import into a separate staging generation and verify the database, manifest
   and every referenced object. Validate paths and reject traversal, unexpected
   symlinks or references outside the selected archive/store. Validate required
   format migrations on this copy, never the original backup or active store.
3. Offer **open as read-only history** or **replace the active history**.
   Browsing an archive need not stop live recording. Cross-device/project path
   mapping must be previewed explicitly before any later source-file recovery.
   Store merging is future scope; do not silently combine conflicting identities.
4. Before replacement, stop admission of new jobs, drain or durably preserve
   pending captures, and coordinate every worker using the store. Invalidate old
   picker requests and preserve the old store as a rollback generation. Workers
   must revalidate the active generation before any subsequent operation.
5. Activate only the verified, fully synced generation through an atomic,
   durably synced generation-pointer update. Never overwrite an open SQLite
   database or delete the old store first. On interruption, startup must find
   either the old active generation or the new verified one, not a mixed store.
6. Reopen the active generation, run its health gate and report completion.
   Keep the previous generation available for an explicit rollback; show its
   space separately and remove it only through management cleanup.

Keeping internal generations is a storage-layout extension to implement and
test; restoring via an unsafe directory swap is not an acceptable shortcut.
Backup source/destination stores must not alias through symlinks or nested paths.

### Cleanup now and force options

Normal `c` cleanup runs existing retention immediately. Advanced `f` cleanup
should offer precise choices rather than treating "force" as "delete everything":

| Choice | Effect and boundaries |
| --- | --- |
| Reconcile pending/temporary data | Recover valid jobs, then remove confirmed abandoned partials. Never destroy a live worker's input or a sole recoverable capture. |
| Collect orphan objects now | Bypass the normal orphan grace period only after a complete reference/job/lease check. Never bypass those checks. |
| Prune revisions by file/project/date/count | Preview the chosen scope; optionally disregard age/budget policies, while keeping labels and newest-valid protection by default. |
| Include labeled/protected revisions | Separate explicit destructive choice, listing affected labels and surviving revisions; keep at least the newest valid revision per file. |
| Remove an old restore generation | Show which generation and size; refuse active/leased generations. Preserve the active history. |
| Clear history for selected files or the entire store | Separate destructive action that can remove the last revision, with an exact scope/count preview and explicit typed confirmation. Offer a verified export first; never imply ordinary Undo can recover deleted history. |

Every cleanup starts with a dry-run plan and estimated reclaimed compressed
bytes accounting for shared objects and leases. Revalidate under the store lock
before committing; if the plan has changed materially, present the new plan.
Run in the worker with progress/cancellation at safe transaction boundaries.
Keep database transactions bounded and make interrupted cleanup resumable.
Cancellation stops future batches; it does not undo already committed deletion.

Force options may relax retention policy, **never** integrity, active leases or
reference-before-object deletion ordering. Exports and ordinary Emacs backups,
auto-saves, persistent undo and source files remain outside this cleanup scope.
An explicit clear operation explains the user's deliberate exception to newest
revision protection; it is never an automatic response to quota pressure.

All destination preferences, export verification defaults, orphan grace period
and cleanup policy settings belong in `local-file-history-config.el`. Keep
destructive per-operation choices interactive rather than enabling them through
a sticky global force setting. No management commands are implemented yet.

## Interaction with Vundo and persistent undo

Keep the existing `C-c u` Vundo command and `undo-fu-session` configuration.
They complement the new history store; no replacement or automatic import of
one system's records into the other is proposed.

| System | Role |
| --- | --- |
| Native undo + Vundo | Fine-grained editing history and branch navigation for a buffer. Vundo visualizes native undo; it is not a separate snapshot archive. |
| `undo-fu-session` | Persists the native undo data between eligible sessions. Its stored buffer length/checksum must match before data is restored. |
| `local-file-history` | Independently retained complete snapshots, manual labels, draft checkpoints and recovery of known files, even when the old undo chain is unavailable. |

See the [Vundo documentation](https://raw.githubusercontent.com/casouri/vundo/master/README.txt)
and [`undo-fu-session` implementation](https://raw.githubusercontent.com/emacsmirror/undo-fu-session/master/undo-fu-session.el).
The installed sources were also checked: `undo-fu-session` validates buffer
size and SHA-1 before loading persisted undo data; Vundo uses `buffer-undo-list`
and exposes entry/exit hooks. The new archive must not depend on either
package's private serialized undo format.

### Applying a revision enters normal undo

After a durable safety checkpoint, a whole-buffer restore or one Helm batch
of marked hunks should be **one normal undo step**, with boundaries separating
it from adjacent typing. Preserve the existing undo list; never disable undo,
clear it or reload the file to apply a revision. A successful restore can then
be undone/redone through the normal commands or Vundo. If the user returns to
an earlier state and edits, ordinary undo branching behavior applies.

For example, current text C becomes R after restoring historical content:
`C → R`. Vundo can move back to C and forward to R while those undo records
remain available. This does not import every intermediate edit from the date
of the historical snapshot; the snapshot supplies content, not an old undo tree.
Ediff hunk copies are also ordinary edits, with sensible boundaries per copy.
Simply previewing history never changes the source buffer or its undo tree.

Atomic error rollback and one-step undo grouping are separate implementation
requirements: use supported change-group/undo-boundary facilities and test
both. Undo can still be trimmed by Emacs's configured limits; large restores
must report if undo is unavailable or would exceed supported capacity rather
than promising permanent undoability. The durable pre-restore checkpoint
remains independently available according to history retention.

### Avoid recording Vundo's temporary navigation

Moving between Vundo nodes temporarily changes the source buffer. With its
default rollback-on-quit policy, `RET` accepts the selected state, while `q`
or `C-g` returns to the entry state. Do not treat every traversed node as a
new draft checkpoint. Use the supported `vundo-pre-enter-hook` and
`vundo-post-exit-hook` to defer automatic idle checkpoints during navigation,
then resume normal scheduling for the final state. Honor the user's actual
`vundo-roll-back-on-quit` setting and clean up deferral if the Vundo/source
buffer is killed or an error interrupts navigation.

Explicit save/manual-checkpoint actions remain deliberate captures, even if
invoked while Vundo is open. Avoid broad after-change suppression that would
lose those actions. Ordinary undo/redo outside Vundo can settle into a new
idle checkpoint; identical content reuses its existing object. Optional
cross-links between a restore operation and its source revision may help
explain it, but are not needed for Vundo to recognize the normal undo step.

### Independent persistence, backup and cleanup

`undo-fu-session` can preserve the resulting undo history through its normal
lifecycle, subject to its eligibility/content checks. Do not promise its latest
undo data survives a killed session or every history-store restore. If a file
was changed externally or old undo data no longer matches, the archive can
still supply retained snapshots without forcing incompatible undo data to load.

History exports/cleanup cover the new store only. They do not bundle, import,
delete or reset `~/.emacs.d/undo-fu-session/` or native undo lists. Restoring a
history-store backup does not change the open source buffer or its undo tree.
Conversely, trimming undo data does not prune archive revisions. All guarantees
remain conditional on the corresponding history/undo records still being retained.

## Capture model: saved files and drafts are different

| Event | Proposed record |
| --- | --- |
| First enrollment | A baseline of the existing disk file, if present. |
| Before save | Preserve the disk preimage before it can be overwritten, including an external state not already captured. |
| Successful save | Record the new on-disk bytes after save-time formatters and transformations have run. |
| Idle after editing | Optional checkpoint of unsaved buffer contents; suggested debounce 30 seconds. |
| Manual checkpoint/label | Capture current buffer state immediately. |
| Before restore | Preserve current unsaved text and relevant disk state as a safety checkpoint. |
| Known rename/delete | Record path/event metadata; retain the existing snapshot contents. |

Identical payloads should reuse stored content rather than producing duplicate
compressed objects. Event/label metadata can still reference an existing object.
A new file saved for the first time should get its first disk revision after
that successful save. Saving through `write-file` must preserve the distinction
between Save As and moving a file.

Snapshots of saved files must preserve **raw bytes**, including coding systems,
CRLF/CR, NUL and undecodable bytes. Do not route snapshots through clipboard
sanitization or syslog display filters. An idle draft is a different record
type: it must preserve Emacs buffer text and raw-byte characters using a tested,
explicit serialization with coding metadata. It must not be advertised as an
exact copy of bytes already written to disk. Draft serialization remains an
implementation decision requiring round-trip tests.

Capture only files actually enrolled/visited by default. Ordinary source files,
Org documents and edited logs are eligible, subject to size/exclusion policy.
Do not assume a NUL makes a serial log disposable binary data. Minibuffers,
Helm, compilation buffers and history-preview buffers are excluded.
Remote/TRAMP files, decrypted encrypted-file buffers and sensitive paths should
be excluded initially, with deliberate configuration for broader coverage.

## zstd storage and metadata

Proposed device-local directory: **`~/.emacs.d/local-file-history/`**, configurable
with `local-file-history-directory`. It should contain a metadata database,
immutable compressed objects and a private staging area. Keep runtime history
outside the configuration Git repository and outside ordinary backup cleanup.

Store full snapshots as independent **`.zst` objects**, keyed by SHA-256 of their
payload and representation type. Full objects avoid a dependency on earlier
diffs: deleting an expired revision cannot break decoding of later ones. They
deduplicate identical contents, not unchanged chunks across different contents.
Storage savings for repeated edits must be measured; no compression ratio is
promised. Start without shared compression dictionaries or delta chains.

Proposed compression level: **3**, with a configurable zstd executable/level
and one worker job initially. Enable zstd frame integrity checking and verify
the payload hash on retrieval. Zstd does not preserve file paths or attributes,
so metadata must record them separately. [Official zstd CLI reference](https://raw.githubusercontent.com/facebook/zstd/dev/programs/zstd.1.md)

Use SQLite for indexed revision/path/label metadata through the Python worker.
Check Python's `sqlite3` availability separately; the earlier successful check
of Emacs's SQLite support does not verify the worker's Python environment.
Record a schema version, file identity, visited and canonical paths, event,
timestamp, content hash, representation/coding, byte sizes and relevant file
modes. A stable file identity must not depend only on inode numbers: atomic
saves can replace an inode. Preserve path aliases for symlinks and known
renames; do not infer that identical contents prove two files are one identity.

Write a staged object, finish and verify compression, atomically publish the
object, and then commit its metadata. An interrupted operation may leave an
orphan object, but must not expose a revision pointing to an incomplete object.
Startup repair should reconcile stale staging/orphans without deleting the
last known valid revision. Database transactions and object publication need
explicit multi-process locking/race tests; SQLite alone does not coordinate
the entire filesystem-plus-database operation.

Create history directories with private permissions and keep them local to
each device. Compression is not encryption. A snapshot may retain content after
it is deleted from its source. Do not sync databases between devices by copying
an open database or placing live SQLite storage on an arbitrary network share.

## Interruption integrity and recovery contract

**Required behavior:** after abrupt power loss, SSH/graphical-forwarding loss,
an Emacs crash, a killed worker or another interrupted session, every acknowledged completed
revision that has not deliberately been pruned remains discoverable and
restorable. An interrupted new revision may be absent or recoverable as pending
work; it must not damage earlier revisions or appear as a valid completed
entry pointing at missing/incomplete content. Preserve at least the configured
newest valid revisions during ordinary pruning. This is a requirement to prove
with tests, not a guarantee of an implementation that does not exist yet.

SQLite supports recovery of interrupted transactions, but its transaction does
not include external `.zst` files. The module must impose an explicit ordering
on object publication and metadata commit. See [SQLite atomic commit](https://www.sqlite.org/atomiccommit.html).

### SSH, graphical forwarding and process failures

The history store and worker live on the machine running Emacs. An SSH/X11
connection is a presentation/session connection, not the storage transport.
Losing that connection may leave Emacs running or may cause Emacs and its child
processes to exit, depending on the session setup. Correctness must cover both
outcomes; do not require a normal Emacs shutdown hook to commit or repair history.

| Interruption | Required behavior |
| --- | --- |
| SSH/forwarded display disconnect, Emacs remains alive | Keep committed history valid. Recording can continue while Emacs/worker remain alive; a hidden or disconnected UI must not hold a permanent store lock. |
| Emacs exits/crashes or the remote session kills its process group | Preserve committed history. Recover already-durable jobs on the next worker start; incomplete uncommitted input is never advertised as a valid revision. |
| Worker gets SIGHUP, SIGTERM or SIGKILL | Handle graceful signals where possible, but rely on durable ordering and SQLite recovery for uncatchable termination. No correctness dependency on a final cleanup handler. |
| UI pipe closes while the worker is committing | A lost reply is not a rollback request. A completed commit stays committed; retry/query by request ID resolves whether it finished. Handle broken-pipe errors without damaging storage. |
| Request times out or a result arrives after cancellation | Show unknown/pending status until reconciled; do not blindly repeat an operation with a new identity. Ignore stale UI results and keep committed snapshots intact. |
| Network home/store becomes unavailable | Report unsupported/unavailable storage and stop mutation; do not initialize an empty replacement or claim success. A local reliable store is the initial supported configuration. |

A worker without a live UI need not become an always-on daemon. On input EOF,
it may finish its current bounded publication operation or leave a durable job
for restart, then exit. If the entire process tree is killed immediately,
recovery must still work. Do not discard durable pending jobs just because the
client process has disappeared; distinguish active ownership from abandoned
work using OS locks and durable job state, not PID existence alone.

The worker must never edit a source file directly in response to a delayed
restore request. It supplies verified replacement data; Elisp validates the
still-live buffer and applies the edit. If Emacs has gone away, no restore or
save occurs in its absence. A broken connection is never permission to delete,
prune or reset history. Explicit pruning already in progress follows the same
crash-safe reference-before-object-deletion protocol as any other interruption.

**Stored-history integrity and latest-edit recovery are different promises.**
Unsaved text still only in Emacs memory, or not yet durably captured, can be
lost when Emacs dies. With a 30-second idle delay, continuous typing may defer
the checkpoint for longer than 30 seconds. Existing auto-save remains useful;
a manual checkpoint must show a durable-success acknowledgement when the user
needs certainty. Shorter idle timing or a later configurable maximum-interval
checkpoint can reduce exposure, but neither guarantees recovery of every
keystroke. No acknowledged revision may be sacrificed to recover that draft.

### Conservative database policy

Use **rollback journaling (`journal_mode=DELETE`) with `synchronous=EXTRA`** as
the initial durability policy. Enable foreign-key enforcement, use explicit
transactions and bounded busy handling, and verify effective settings on every
worker connection. Serialize store mutation/recovery across processes using an
OS-managed lock, with a consistent lock order around database transactions.
The lock is released on process death; a leftover lock-file pathname alone
must not block recovery forever. Readers and active comparisons need object
leases coordinated with pruning; do not hold a database transaction open for
the lifetime of Helm or Ediff.

SQLite documents EXTRA's additional directory sync for DELETE-journal commits;
WAL with FULL is another durable option, but is not needed for the initial
single-mutation-at-a-time design. Do not use OFF or NORMAL as a hidden speed
optimization. Any later journal-mode change requires separate recovery tests.
See [SQLite synchronous settings](https://www.sqlite.org/pragma.html#pragma_synchronous).

Keep the store on a supported local filesystem. On WSL, use its Linux-side
home filesystem as the initial target rather than assuming equivalent locking
and durability on a Windows-mounted or network path. Verify the actual SQLite
runtime, filesystem and sync behavior on each supported platform. Never promise
power-loss durability where the backend cannot supply the required operations.

### Durable publication sequence

1. Capture an immutable input with representation/coding metadata and a unique
   request ID. Jobs surviving a crash need a durable job manifest; an in-memory
   queue is not a recovery journal. Do not call a stage durable until its
   contents and directory entry have been synced successfully.
2. Write a uniquely named temporary compressed object in the store, on the
   same filesystem as its final destination. Finish compression and verify
   decompressed bytes/hash/size and the zstd checksum before publication.
3. Flush and `fsync` the completed object. Publish atomically under its content
   hash without replacing an existing object blindly; validate a reused object.
   Sync the destination directory and any newly created parent directories
   needed to make that path durable. File close or rename alone is insufficient.
   See the [Linux fsync contract](https://man7.org/linux/man-pages/man2/fsync.2.html).
4. Only after the object is durably present, commit the revision, path/event,
   label and object-reference metadata in one SQLite transaction. Check all
   return values and treat failed writes, syncs or commits as failures.
5. Only after successful commit send **completed/durable** to Emacs. Preserve
   idempotent request IDs: if power loss occurs after commit but before the
   acknowledgement, a retry must find the existing revision rather than add
   duplicates. A committed but unacknowledged revision may appear after recovery.
6. Remove obsolete staging/job records only after their revision is committed
   or their interrupted state is classified. Sync cleanup directory changes;
   a crash during cleanup may leave residue, never a broken committed entry.

Previously valid objects are immutable. A new capture never overwrites the
previous revision's payload. Hashes/checksums detect damaged content; they do
not themselves repair it or provide a second copy.

### Startup reconciliation and dangling state

Run store recovery in the worker before enabling mutation or destructive
cleanup. Emacs can show **recovering history** while this runs. First acquire
the recovery/store lock, open the database normally and let SQLite recover its
own journal. **Never delete SQLite journal, WAL or SHM files as temporary-file
cleanup.** Removing recovery files can cause data loss; see [SQLite corruption hazards](https://www.sqlite.org/howtocorrupt.html).

| State after interruption | Required recovery action |
| --- | --- |
| Incomplete temporary object | Never list as a revision. Remove only after confirming no live worker owns it and no recovery job needs it. |
| Complete staged payload with a valid job manifest | Verify and resume idempotently; otherwise quarantine and report the failure. Do not discard the sole recoverable captured input automatically. |
| Published object without a committed revision | Reconcile against jobs/requests. Reuse it if a verified pending job can complete; otherwise classify as an orphan and reclaim after a configured grace period and reference/lease checks. |
| Metadata transaction interrupted | Let SQLite recover to a committed transaction boundary; no hand-edited partial rows. |
| Committed revision with valid object | Keep and expose it, including commits whose acknowledgement was lost. |
| Committed reference missing its object, or failing checksum | Treat as an integrity fault, not routine dangling state. Disable that restore, retain evidence and other valid revisions, and report degraded status. |
| Pruning interrupted after reference removal | Keep surviving revisions intact; resume collection of unreferenced objects. |

A reference to a missing/corrupt object is not an expected outcome of a correctly
implemented power-loss sequence on supported storage. It warrants investigation,
not silently deleting its metadata and reporting success. Do not auto-assign
unknown objects to filenames based only on similar content.

Run `quick_check` and a separate foreign-key check as an initial database health
gate, with full `integrity_check` after suspicious failures or on request.
These checks do not validate compressed objects; verify objects on restore
and perform a resumable background scrub. Prioritize the newest protected
revisions, keeping unverified/recovering status visible. Checks and repair must
not impose a full synchronous scan during Emacs startup.

If database checks fail, stop recording/pruning into that store and enter
degraded recovery mode. Preserve the database and its recovery files, never
replace them automatically with an empty database. Maintain generation-based
metadata backups using SQLite's backup API rather than copying an open database
file. Metadata backups must be synced/published safely and reference existing
objects; coordinate their lifetime with object collection. Backup generations
are additional recovery aids, not proof that every newer revision's metadata
can be recovered from arbitrary corruption. Any repair/rebuild must operate on
a preserved copy and report recovered versus unavailable revisions explicitly.

Pruning must first durably commit removal of eligible revision references,
then unlink only objects with no surviving revision, pending job, active
comparison or retained metadata-backup reference. Sync deletion directories.
Never delete a payload first and remove its live metadata afterward. Recovery
and garbage collection must be idempotent if power is lost during recovery too.

### Failure boundaries and acceptance tests

The intended guarantee assumes a functioning filesystem/device that honors
locking and sync requests. Physical media failure, lying write caches or a
filesystem that loses acknowledged durable writes cannot be solved by SQLite
or checksums alone. An independent backup protects against loss of the history
device. [SQLite describes these storage assumptions](https://www.sqlite.org/atomiccommit.html#hardware_assumptions).

The default strict recovery action must refuse to modify the buffer if its
safety checkpoint cannot be committed. Ordinary editing/saving remains subject
to the separately documented best-effort policy: an unfinished capture is
clearly pending, not protected history. Waiting for durability can add latency;
run the work asynchronously and never weaken sync ordering to hide that cost.

Before calling this power-loss safe, test failure at every publication,
metadata, acknowledgement and pruning boundary. Include kill/restart tests,
disk-full and failed-fsync/commit injection, stale workers, concurrent instances,
corrupt/truncated objects and repeated interruption during recovery. A killed
process does not simulate power loss because OS caches survive: add VM or
filesystem fault tests that drop/reorder unflushed writes, including the WSL
target environment. After every recovery, assert database integrity and that
all surviving acknowledged revisions restore byte-for-byte; no committed
reference may point at an absent object. Verify dangling-state cleanup too.

Also test SSH/X11 disconnects with Emacs surviving and with process-group
termination, broken stdin/stdout pipes during commit/acknowledgement, worker
death with the UI alive, reconnect/retry after an unknown result, and repeated
interruption during reconciliation. Verify that no delayed result modifies
a new/dead buffer or writes its source file, and that abandoned jobs cannot
block future sessions indefinitely. Faults affecting history must not modify
the user's source files or existing backups/auto-saves.

## Implementation language and asynchronous boundaries

**Recommendation: an Elisp integration with a separate Python engine**, not
an all-Elisp implementation. This is an architecture recommendation, not code
already generated. Keep all personal settings in the separate config file;
send the worker an explicit validated set of relevant settings rather than
introducing another independently maintained configuration file.

| Responsibility | Proposed owner | Execution |
| --- | --- | --- |
| Modes, save hooks, idle scheduling, buffer/region identity and modification ticks | Elisp | Brief work in Emacs's event loop. |
| Helm, Nerd Icons, previews, Ediff setup and messages | Elisp | Incremental UI updates in Emacs. |
| Freeze buffer text/disk preimage before it changes | Elisp/capture boundary | Some synchronous copying/staging is unavoidable; enforce size limits and measure latency. |
| Hashing staged payloads, zstd, verification, metadata transactions | Python worker + zstd subprocess | Outside the Emacs process. |
| Revision queries, decompression, history-wide diff/region mapping, deduplication | Python worker | Paged/progressive results, with cancellation. |
| Retention, object garbage collection, staging repair | Python worker | Background work with store-wide coordination. |
| Validate live buffer and apply recovered changes, normal saving | Elisp | Short synchronous validation and one atomic undoable edit; ordinary save still performs disk I/O. |

An idle timer only delays Elisp work; when its callback runs, a long operation
can still delay editing. Emacs Lisp threads are mostly cooperative, so they
are not a sufficient responsiveness strategy for this workload. A subprocess
can run alongside Emacs; keep its process filters/callbacks bounded too.
See the [Emacs thread model](https://raw.githubusercontent.com/emacs-mirror/emacs/master/doc/lispref/threads.texi)
and [asynchronous process facilities](https://raw.githubusercontent.com/emacs-mirror/emacs/master/doc/lispref/processes.texi).

Python is a practical starting point for filesystem operations, hashing,
subprocess control and SQLite metadata without a native build step. Python's
[`sqlite3` module](https://docs.python.org/3/library/sqlite3.html) provides the
database interface, but its availability must be checked. Keep zstd as the
configured external compressor. A Rust engine could be considered later if
profiling demonstrates a bottleneck; it introduces native builds/binaries and
does not remove the need for brief Emacs-side capture and application steps.
An external batch Emacs could also isolate Elisp work, but adds Emacs startup
and runtime coupling without a clear advantage here. These are design tradeoffs,
not performance measurements.

Python's [`difflib`](https://docs.python.org/3/library/difflib.html) is a possible
comparison backend, not an unconditional performance choice. Its matching can
be quadratic in the worst case. Benchmark large/repetitive logs, bound each
request, and keep the engine replaceable if needed. Moving computation to a
worker makes the editor more responsive; it does not make that computation
instantaneous or automatically resolve ambiguous region mappings.

### Worker connection and lifecycle

- Start one persistent worker lazily for the Emacs instance through
  `make-process`, not a new Python interpreter for each save or candidate.
  Separate Emacs instances may have separate workers; coordinate writes,
  publication and pruning against the shared device-local store. One worker
  per Emacs does not by itself guarantee one writer per store.
- Use a versioned framed request/response protocol over private process pipes,
  with request IDs, progress, errors and cancellation. Reserve stdout for
  protocol messages and stderr for diagnostic logging. No public TCP service
  is needed. Cancel long scans between bounded units of work; interrupt an
  active comparison subprocess when required, rather than leaving obsolete
  scans running until completion.
- Pass immutable staged payloads, never an instruction to read the live file
  later. Preserve raw bytes/draft representation exactly across the boundary;
  do not assume JSON Unicode strings represent arbitrary Emacs raw-byte text.
  Bulk payloads should use private staging files or a tested binary transport.
- Send candidate summaries in bounded batches. Fetch preview contents only
  when needed, and discard responses for cancelled requests, changed regions
  or outdated buffer modification ticks. Neither serialization nor rendering
  of a huge response should block Emacs for an unbounded interval.
- Distinguish **captured/staged**, **queued** and **durably committed** status.
  A normal save may continue after its preimage is safely staged while
  compression completes later, under the documented best-effort policy.
  This is not the same as having committed durable history. Protecting against
  power loss also needs explicit filesystem durability handling and tests.
- Before recovery modifies a buffer, require successful protection of the
  current state. Show asynchronous checkpoint progress and keep the UI
  responsive; do not apply edits until success is acknowledged. If the user
  edits while waiting, invalidate/retry the operation. Failure leaves the
  buffer untouched. Final validation and application run together in Emacs.
- Bound queue size and staged bytes. Report overload or worker failure rather
  than silently dropping promised revisions. On worker exit, retain staged
  data for reconciliation and offer/retry restart without an infinite loop.
  On Emacs exit, offer a bounded drain/leave-pending policy; no hanging exit or
  implied recording while Emacs is closed. A standalone always-on daemon is
  outside the initial scope.

Thus the target is **background execution for expensive work, with small,
measured synchronous boundaries**, rather than a promise of zero blocking.
The language split does not change the capture/region-recovery flowcharts;
it assigns their steps to Emacs or the worker. The dedicated worker/protocol is now implemented; the earlier architectural discussion remains the design rationale.

## Performance, failures and external changes

Defer dependency probes and database opening until history is first used.
No recursive home-directory scan, process per keystroke or compression during
startup. One global idle scheduler can collect modified eligible buffers;
compression workers process immutable captured payloads. Never queue only a
filename and read it later: another save may already have replaced its contents.

Preserving a disk preimage before overwrite requires some synchronous staging
I/O. Asynchronous compression cannot eliminate that cost. Apply the size limit
before capture, coalesce redundant work and benchmark actual save latency on
both devices. Bound the job queue and show overload/failure in Status instead
of claiming a revision exists before it is durable.

If zstd/SQLite is missing, the disk is full or compression fails, keep ordinary
saving/backups working, report the history failure and retain recoverable staged
data where possible. Do not silently switch to another compression format.
There must be no claim of protected history after a failed capture. The exact
strict-versus-best-effort failure policy is configurable and should be tested.

External change/rename/delete tracking is an additional capability. Emacs file
notifications are useful, but directory watches are not recursive and delivery
depends on the filesystem/backend. They cannot recreate an overwritten state
that was never captured. Observe already-enrolled files/limited directories;
fall back to checks on visit/save/revert when needed. [Emacs file-notification implementation](https://raw.githubusercontent.com/emacs-mirror/emacs/master/lisp/filenotify.el)

No editor-only solution can promise every intermediate external revision,
capture while Emacs is closed, or recovery of never-recorded deleted files.
Project-wide background monitoring would need a separately scoped design.

## Proposed defaults for discussion

These values are suggestions, not activated settings:

| Policy | Suggested starting value |
| --- | --- |
| Capture size limit | 20 MiB per file/draft, matching the current forced-backup cutoff. |
| Draft checkpointing | Enabled after 30 idle seconds; coalesce unchanged content. |
| Comparison | Ediff; configurable function. |
| Picker | Helm when available, built-in fallback. |
| Compression | zstd level 3, frame checksum, one queued worker. |
| Retention | 30 active editing days; configurable calendar-day alternative. |
| Per-file revision budget | 200 unpinned revisions. |
| Total compressed-object budget | 1 GiB soft cap; staging/database overhead accounted separately. |
| Protected revisions | Labeled checkpoints and at least the two newest valid revisions per file. |
| Remote/encrypted-buffer capture | Off initially. |
| External monitoring | Enrolled files only, with best-effort notifications. |

### Planned customization interface

**All policies in the table are intended to be configurable.** The future
interface should be `M-x customize-group RET local-file-history RET`, with
personal settings stored in `local-file-history-config.el`. The names below are proposed API
names, not variables that already exist. Changing a capture option should
affect future captures; changing retention must offer a cleanup preview before
any newly eligible history is deleted.

| Proposed option | Type and starting value |
| --- | --- |
| `local-file-history-directory` | Directory; `~/.emacs.d/local-file-history/`. |
| `local-file-history-max-file-size` | Bytes; 20 MiB, with an explicit unlimited choice. Applies to files and serialized drafts. |
| `local-file-history-draft-checkpoints` | Boolean; enabled once draft serialization is implemented and verified. |
| `local-file-history-idle-delay` | Seconds; 30. Unchanged payloads are always coalesced. |
| `local-file-history-diff-function` | Comparison adapter; Ediff by default, ordinary Diff or a user function as alternatives. |
| `local-file-history-picker` | `auto`, `helm` or `builtin`; `auto` prefers Helm when available. |
| `local-file-history-zstd-program` | Executable path/name; `zstd`. |
| `local-file-history-compression-level` | Valid zstd level; 3. |
| `local-file-history-compression-checksum` | Boolean; enabled. Disabling the frame checksum must not disable payload-hash validation. |
| `local-file-history-compression-workers` | Positive integer; 1 queued job worker. Compressor thread count is a separate implementation concern. |
| `local-file-history-retention-days` | Positive integer; 30. |
| `local-file-history-retention-basis` | `active-editing-days` or `calendar-days`; active editing days by default. |
| `local-file-history-max-revisions` | Per-file unpinned revision limit; 200. |
| `local-file-history-max-storage-bytes` | Compressed-object soft budget; 1 GiB. Report staging/database usage separately. |
| `local-file-history-protect-labeled-revisions` | Boolean; enabled. Disabling protection requires a cleanup preview; removing a label must not itself delete content. |
| `local-file-history-keep-newest` | Protected newest valid revisions per file; 2, with at least 1 required during ordinary pruning. |
| `local-file-history-remote-capture` | Disabled initially; enabling must remain unavailable until a remote backend is implemented and tested. |
| `local-file-history-encrypted-capture` | Disabled initially; a future supported policy must avoid silently storing decrypted plaintext. |
| `local-file-history-external-monitoring` | `enrolled-files` or `off`; enrolled files by default, with best-effort notifications. Broader project monitoring is future scope. |

Configuration cannot enable a backend that has not been implemented. The
initial saved-file milestone may expose only its supported subset. Never
publishing incomplete snapshots and never pruning the last valid revision
through ordinary cleanup are correctness guarantees, not optional switches.

An active editing day should mean a local calendar date on which that file
records distinct edited content, rather than merely being visited. A weekend
without edits therefore does not consume active-day retention. The exact date
accounting must be tested across time-zone changes. A per-file or global capacity limit can shorten effective
retention: show that explicitly. Do not prune labeled/protected revisions to
silently meet the quota. If protected content alone exceeds the cap, report it
and let the user adjust limits or explicitly remove labels/history.

Cleanup should first remove eligible revision references, then garbage-collect
objects only when no revision or active comparison references them. Provide a
dry-run listing. Automatic cleanup must be limited to this new store; it must
never remove `~/.emacs.d/backups/`, auto-saves, undo data or installer backups.

## Migration and implementation stages

1. **Saved-file history:** baseline/pre-save/post-save snapshots, byte-exact zstd
   storage, metadata, current-file browser, Ediff, labels and safe restoration.
   Include size limits, corruption handling and retention from the beginning.
2. **Editing history:** idle draft checkpoints, current-buffer comparisons,
   multi-instance behavior and known rename/delete events; project/deleted-path
   browsing and recovery. Verify draft serialization before enabling it.
3. **Optional integrations:** broader external-change monitoring, project labels
   around builds/refactoring, content search, legacy backup import and richer
   selected-change workflows. They are not prerequisites for reliable snapshots.

Keep numbered backups, auto-save and persistent undo enabled during the trial.
That temporarily duplicates some storage. Only after the replacement is tested
should the force-every-save hook be retired or restricted; normal backups and
crash recovery still serve useful roles. No existing files should be moved or
deleted automatically. Any later legacy-backup import should copy originals,
mark inferred timestamps and preserve the original backup set.

## Required verification before use

- Keyboard access: audit effective `C-c h` in real GUI/terminal editing modes,
  preserve Helm/Vundo/build/breadcrumb shortcuts, check prefix help and labeled
  snapshot prefix arguments. Verify region-picker reserved keys and literal
  `C-q SPC`/`C-q a` search input, action-menu access and unchanged global keys.

- Vundo/native undo: whole restore and marked-hunk batches undo/redo in one
  step, preserve earlier edits/branches, roll back failed applications and
  handle undo-disabled/over-limit buffers. Verify Vundo accept/rollback/changed
  quit policy, no capture of temporary navigation, explicit saves while open,
  interrupted entry/exit and recorder resumption. Test persistent-undo reload
  with matching contents and safe rejection of mismatched old data. Confirm
  archive cleanup/store restore leaves native/persistent undo untouched.

- Management: export while saves/pruning occur, pending-job inclusion boundary,
  independently usable backups, destination removal/full disk/disconnect during
  transfer, failed verification, resume/cancel and lost completion replies.
  Restore corrupted/incomplete/incompatible exports without changing the live
  store; exercise generation activation/rollback with concurrent Emacs workers
  and interruption at every boundary. Verify cleanup previews, shared-object
  accounting, protected-revision choices, active leases, explicit clear scope
  and untouched source files/ordinary backups/exported backups.

- Region picker: unsaved current text, identical-hunk coalescing, distinct
  alternatives, empty/no-match history, region-boundary insertions, historical
  deletions, shifted/repeated blocks and hunks extending beyond the selection.
  Verify `SPC` marking, `a` with/without marks, atomic non-overlapping batches,
  overlap/stale-buffer rejection, one-step undo, cancellation, refresh after
  application, narrow-window previews and graphical/terminal Helm input.

- Byte-exact saved-file round trips: UTF-8, Latin-1/raw-text, invalid UTF-8,
  CRLF, standalone CR, NUL, empty files and files without a final newline.
- Separate draft round trips with unsaved Unicode/raw-byte text and coding data.
- Correct baselines, before/after-save ordering, failed saves, formatter changes,
  rapid consecutive saves and deduplication without losing labeled events.
- Symlinked configuration files, Save As, known renames, deletion and a later
  unrelated file reusing the same path.
- Ediff comparison against unsaved text, selected-change recovery, one-step undo
  for whole-buffer restore and preservation of window layout.
- Interrupted writes, corrupt objects/database, missing zstd/SQLite, read-only
  store, full disk, queue overload and concurrent Emacs instances.
- Retention around weekends/time zones, protected labels, shared objects and
  proving ordinary backups/undo/auto-saves are untouched.
- Startup, typing and save latency on Linux and WSL; bounded behavior for large
  logs and no accidental capture of utility/history buffers.

The initial implementation and targeted interruption/recovery tests are described in the runtime guide. The complete acceptance checklist above remains a roadmap: a full startup/performance benchmark, real power-cut and live Waypipe disconnect tests have not been performed.
