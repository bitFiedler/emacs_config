# local-file-history: research and proposed design

**Status: proposal, not implemented. Reviewed 26 November 2026.**

This document records findings and a proposed design before implementation.
Commands, options, defaults and storage layouts below are proposals, not
currently installed functionality. No history recorder has been enabled and
the existing backups, auto-saves and undo configuration remain unchanged.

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

These filenames and integration steps are design requirements only; no Lisp
files or load entry have been created yet.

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

Disabling recording must leave existing history browsable. No global shortcut
should be allocated until checked against current bindings. Initial access
through `M-x` avoids conflicting with the existing build/breadcrumb prefixes.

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
queries containing spaces through a documented alternate input path. The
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
it assigns their steps to Emacs or the worker. No worker, protocol or extra
dependency has been installed by documenting this recommendation.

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

Research checks completed so far: current configuration inspected, local zstd,
SQLite and Ediff availability checked, and a zstd binary round trip verified
for control bytes, incomplete UTF-8 and Unicode. No implementation, full startup
test or performance benchmark has been performed for this feature.
