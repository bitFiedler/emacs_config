# local-file-history: recording and recovery

Implemented 27 November 2026. This is the **runtime guide**; the earlier
[research/design](local-file-history.md) remains the roadmap, not a statement
that every proposed capability is implemented.

## Enable now

The main init loads `~/emacstools/local-file-history-config.el`. The installer
links its three runtime files automatically. In an already running session,
use `M-:`:

```elisp
(load-file "~/emacstools/local-file-history-config.el")
```

This enrolls existing eligible file buffers too. It starts a worker lazily when
an eligible file is captured or history is requested. `python3` with standard
`sqlite3`, and `zstd`, must be installed; Helm and Nerd Icons are optional.
No package is downloaded automatically. No `real-backup` dependency is used.

`M-x local-file-history-manage` shows completed revision counts, private store
location, pending jobs, compressed/raw bytes, metadata/staging/view-cache usage
and failures. A checkpoint is **durable only after the worker acknowledges it**.
`C-c h s` reports that acknowledgement explicitly. An editor that has already
crashed cannot retroactively record its missing unsaved states: inspect existing
Emacs autosaves/backups/undo data for the earlier crash.

## Capture policy

All personal settings and shortcuts are in **`local-file-history-config.el`**.
The reusable Emacs integration is `local-file-history.el`; hashing, zstd,
SQLite, history queries, region comparisons and maintenance run in the separate
`local-file-history-worker.py` process.

| Setting / event | Personal default |
| --- | --- |
| Store | `~/.emacs.d/local-file-history/`, outside Git and ordinary backups |
| First file visit / enabling mode | Raw disk baseline when present, plus current buffer draft |
| Before save | Capture the existing disk bytes before overwrite |
| After successful save | Capture actual new disk bytes and buffer text |
| Idle checkpoint | After 30 seconds without edits |
| Continuous editing | Check every second; checkpoint dirty buffers after at most 5 seconds since capture; at most two buffers per poll |
| Before deletion | Preserve changed text before deleting, throttled to 2 seconds; deletions over 4096 characters request an immediate checkpoint |
| Buffer close | Capture modified file-backed text before ordinary buffer destruction |
| Manual checkpoint | `C-c h s`; prefix argument asks for a protected label |
| External writes | Best-effort notification watch on enrolled files only |
| Payload limit | 20 MiB per serialized draft/raw file |
| Queue limits | 256 ready jobs, 200 MiB staged data; overload is reported |
| Compression | zstd level 3, frame checksum, one serialized worker queue per Emacs; shared-store OS lock across instances |
| Retention policy | 30 active editing days, 200 revisions/file, 1 GiB compressed-object soft budget |
| Protected revisions | All labeled checkpoints and at least two newest valid revisions per path |
| Cleanup | Explicit preview/confirmation; policies do not silently delete history in the background |

A regular timer allows checkpoints during repeated `C-k`, instead of waiting
for a long idle pause. Timers cannot interrupt a single long-running Emacs
command; a pre-deletion capture also protects the state before a large deletion.
Consecutive changes are not promised as one revision per keystroke. The most
recent edits may still be pending, including a short edit burst before the
next checkpoint. Missing dependencies/full disk must not block ordinary saving.

Emacs must briefly freeze text/raw pre-save bytes synchronously. That copying
and staging I/O can take time for large files; compression/diff/DB operations
are outside Emacs. Staging is not a durable-history acknowledgement. Identical
payloads share one compressed object, and unchanged same-representation states
coalesce unless explicitly labeled. Baseline visits do not consume an active
editing day. Retention is based on each recorded local calendar date.

Only local, file-backed editing buffers are enrolled. Utility/minibuffer,
TRAMP, encrypted-file buffers, nonregular files and the history store itself
are excluded. The personal policy also excludes `.gpg`/`.age`/`.pgp`, private
`.ssh`/`.aws`/`.gnupg` paths and `.authinfo`/`.netrc`/`.npmrc`. These exclusions
are configurable; compression is **not encryption**. Serial logs containing
NUL/raw-byte characters are supported, subject to the size limit.

## Shortcuts

The lowercase prefix is **`C-c h`**. Helm remains **`C-c H`**; builds,
breadcrumbs, Vundo and ordinary editing shortcuts are unchanged. Local modes
such as Helm Find Files may already use their own `C-c h` binding; use `M-x`
for history commands there. Which-Key sees descriptive labels.

| Key | Command / action |
| --- | --- |
| `C-c h h` | File history; active region selects region-change history |
| `C-c h p` | Project history, including captured paths that no longer exist |
| `C-c h s` | Current-buffer checkpoint; `C-u` prompts for label |
| `C-c h c` | Compare chosen revision against unsaved current text |
| `C-c h r` | Restore chosen revision into buffer, leaving it unsaved |
| `C-c h m` | Management/status |
| `C-c h b` | Export independent history backup to a new directory |
| `C-c h v` | Verify an exported backup |
| `C-c h i` | Verify and merge/restore a history backup |
| `C-c h q` | Cancel a pending region UI result |
| `C-c h ?` | History key/action help |

Without Helm, whole-file selection uses `completing-read`; region application
uses `completing-read-multiple`. Explicit compare/restore commands are available
with either backend. History views and management buffers are read-only. Nerd
Font icons have text labels, so missing font coverage does not hide meaning.

## Recover deleted lines / region changes

1. Mark the area to inspect and press `C-c h h`. The current **unsaved** text
   is frozen for comparison, then available historical revisions are scanned.
2. Candidates show current line ranges, source time/label and replacement text.
   Identical alternatives coalesce. The worker compares against the frozen
   current buffer, rather than blindly reusing historical line numbers.
3. In the region Helm source, **`SPC` toggles marks**. **`a` applies marked
   changes**, or the current change if none are marked. These bindings do not
   change Helm globally. `C-q SPC` / `C-q a` enter literal search characters.
4. **`RET` compares** the current candidate using the configured comparison
   function (Ediff by default). `C-z` shows a unified diff preview.
5. A durable safety checkpoint must succeed before anything is edited. Stale,
   overlapping, competing insertion and ambiguous repeated-text alternatives
   are rejected. An extension outside the selected region requires approval.
6. Application is one atomic undo group, remains unsaved, and refreshes the
   picker against the new text with the original scope adjusted by markers.
   `C-g` closes the picker; already applied changes remain undoable with `C-/`.

`C-g` before the picker opens or `C-c h q` invalidates a pending region result.
It does not kill a worker that may be committing snapshots. A comparison child
has a two-second timeout per revision; a scan has an eight-second target budget
and checks cancellation/limits between comparisons through its UI token.

The initial scan uses the newest **500 revisions** (`local-file-history-query-limit`,
maximum 5000 per request). Region comparisons are limited to 1 MiB / 20000 lines
per side, 1000 distinct alternatives and a 2 MiB replacement/expected-text
budget. A timed-out/skipped/truncated scan is labeled partial; it is not the
entire history. Increase the query limit or use the whole-file browser/Ediff.
Raw-byte draft comparisons and saved-file encodings other than supported
UTF-8/ASCII forms require whole-file recovery; their snapshots still round-trip.

Whole-file restoration likewise requires a durable safety checkpoint and a
fresh buffer modification tick. It refuses read-only/undo-disabled buffers and
restores beyond `undo-outer-limit`; adjust that limit before a large recovery.
The history safety revision survives independently of later undo trimming.
Project actions open the selected recorded path (an unsaved new buffer for a
deleted path), rather than replacing an unrelated current file.

## Comparison and Vundo

`local-file-history-diff-function` defaults to `local-file-history-ediff` and
accepts two temporary snapshot buffers. Ediff cleanup kills the comparison
copies and restores the previous window configuration. The source remains
unchanged unless a recovery action is explicitly chosen. A custom function can
use ordinary Diff or another comparison UI and owns cleanup of those copies.

Automatic pre-deletion/draft capture pauses for each source while its Vundo
view is open; manual checkpoints and explicit saves still record deliberately.
On Vundo exit, scheduling resumes for the resulting text. Interrupted/deleted
Vundo views are detected by the scheduler so they do not suspend history forever.
History restores use native undo, visible through Vundo, without importing an
old undo tree. Persistent undo, numbered backups and autosave stay independent.

## Management, backup and cleanup

Management keys:

| Key | Action |
| --- | --- |
| `g` | Refresh status |
| `b` | Export complete committed history |
| `v` | Verify live SQLite and all referenced objects |
| `i` | Verify/merge an exported backup |
| `c` | Preview normal retention/count/budget cleanup |
| `f` / `C-u c` | Preview forced age/count cleanup; labels/two newest valid remain protected |
| `r` | Restart worker deliberately and retry ready captures |
| `q` | Quit management buffer |

Cleanup displays affected paths/revisions and requires confirmation. Its token
also includes current revision/label state: if another worker changes history
after preview, cleanup refuses the stale plan. References are committed away
before unreferenced objects are removed. Corrupt snapshots remain protected as
evidence, and protected content can exceed the soft budget. Ordinary backups,
autosaves, source files, undo archives and exported backups are never pruned.
Compression `.part` files are discarded under the store lock on worker startup;
ready jobs are retried. Failed/unready capture evidence is retained for diagnosis,
not silently deleted to meet a quota. View-cache files from a lost checkout
reply can remain and are reported separately.

Export takes a SQLite backup plus every referenced compressed object while
holding the store lock. It verifies objects, hashes exported files, writes a
manifest and `COMPLETE` marker, flushes them, then publishes the final directory.
The destination must be new and outside the live store. Incomplete exports keep
a `.partial-*` name. Pending jobs are retried first; any failures excluded from
the committed export are counted. Keep an export on a different device for
protection from loss of the history disk itself.

**Backup restore currently merges**, rather than replacing the live store or
activating generation pointers: verify the complete export first, then add its
objects/revisions transactionally, retaining existing history. Conflicting IDs
are refused. For corrupt live metadata, preserve the original directory, set
`local-file-history-directory` in the personal config to a **new local directory**,
reload, and merge a verified backup there. No corrupt store is replaced with an
empty database. Exact generation replacement/rollback, export resume and explicit
purging of all protected revisions remain future work from the design.

## Durability and failures

The worker uses **SQLite DELETE journaling, synchronous EXTRA, foreign keys,
quick-check on opening**, a store-wide OS lock and immutable full zstd objects.
Each compression frame is checked, decompressed and compared before publication.
Files and directories are fsynced before revision metadata commits. An incomplete
publication may leave an orphan object, but should not create a committed
reference to a partial object. Every retrieval verifies the payload SHA-256.

Requests have stable IDs and completed-ingest mappings: retry after a lost reply
is idempotent. A manifest-ready capture can be reconciled after the Emacs pipe
closes. No stale asynchronous result edits a dead/changed buffer. Worker failures
are reported and automatic restart loops are avoided; use management `r` to
retry. Restarting a configured store/worker explicitly invalidates UI callbacks;
staged captures remain in the directory where they were made.

These are durability mechanisms, **not a certification against every power-loss
or filesystem fault**. Kill/restart, sync failure, SQL failure, corruption and
concurrent-writer tests pass; physical power interruption/reordered device writes
and a live Waypipe network failure were not simulated. A functioning local
filesystem/device must honor fsync and locking. Recent unacknowledged edits,
unnamed buffers and unvisited external intermediate versions cannot be promised.

A watcher does not scan your home or projects recursively and cannot reconstruct
external content already overwritten before enrollment. Cross-path rename identity
and distinguishing unrelated files reusing the same pathname are not implemented;
project browsing is based on recorded canonical paths and visited aliases.

## Validation and rollout

Python tests exercise byte-exact disk/Unicode content, dedup/labels, lost replies,
a worker killed between publication and metadata, fsync/SQL failures, concurrent
instances, corrupt/missing objects, corrupt SQLite, cleanup protection/staleness,
active editing days, independent export/merge verification, region alternatives,
raw-byte fallback and staging path validation. ERT covers LFH1 serialization,
actual asynchronous worker/checkout, repeated C-k, ready-job reconciliation,
unibyte buffers, strict safety checkpoints, one-step undo, stale/overlap rejection,
private Helm bindings, eligibility, lazy config and reload-safe hooks/timers.

An isolated real `emacs -Q -nw` session with a temporary store verified the file
picker, region selection, **SPC marking / a application**, picker refresh,
quoted input, cancellation and undo. Graphical Ediff layout and live Waypipe
failure behavior still need device testing. Loading the full personal init was
not used for automated tests. Old backups/autosaves remain enabled throughout
this rollout; retirement is a separate decision after practical use.

### Staging-size warning recovery

The recorder tolerates staging files disappearing when the worker consumes a
completed job. This avoids `Wrong type argument: number-or-marker-p, nil` during
concurrent recording. If the source file itself disappears, capture reports that
explicitly. Existing committed revisions are retained.

After updating an already running session, evaluate with `M-:`:

```elisp
(progn
  (load-file "~/emacstools/local-file-history.el")
  (local-file-history-restart))
```

Restart retries retained ready captures and clears the previous worker error.

### Syntax highlighting in comparisons

`local-file-history-syntax-highlighting` defaults to t and is explicitly enabled
in `local-file-history-config.el`. Whole-file Ediff comparisons and region hunk
comparisons now fontify both temporary copies using the live source buffer's
major mode. Viewing a stored revision infers the mode from its recorded filename.
The source file is not visited or modified for highlighting; file/directory
locals are not loaded and major-mode hooks are suppressed, so these views do not
start Eglot/Flycheck through those hooks. Copies remain read-only, with `q` to
quit a revision view. Mode/grammar unavailability falls back to an unhighlighted
view with a message; captured data is unchanged.

The Helm `C-z` unified preview enables Diff mode's `hunk-only` source syntax
highlighting over its addition/removal colours. Preview-only headers use the
source filename to identify the language. Diff mode does not fetch Git revisions
or read the live source file for this hunk highlighting. Truncated code fragments
may lack the context for perfect multiline-string/comment colours. Ediff's
change-region faces can also overlay parts of ordinary syntax colours.

Set the option to nil to disable source syntax highlighting (Diff mode's own
addition/removal colouring remains). Apply to newly opened comparisons with:

```elisp
(load-file "~/emacstools/local-file-history.el")
```

Close/reopen existing comparisons to pick up their new modes. Nineteen isolated
history tests pass, including string/keyword faces in snapshots and hunk copies,
source syntax overlays in unified previews, read-only views and suppressed mode
hooks. No storage format or worker change is involved.

Ineligible capture warnings include the buffer name, file path (or nil), capture
event and exclusion reason. They are retained in `*Warnings*` and `*Messages*`;
ordinary excluded buffers are still skipped silently by automatic recording.

Image files are excluded from local history: common image extensions (case
insensitive, including PNG, JPEG, GIF, SVG, WebP and TIFF) and image-mode buffers.
Automatic captures skip them silently, including previously enrolled buffers
after reloading. Existing image revisions are retained; this does not delete
previous history. Explicit checkpoint attempts report that images are unsupported.

Staging-limit warnings identify the rejected file, buffer, event and disk/draft
representation, queued job count and limit, staged bytes, incoming payload bytes,
byte limit and history-store path. See `*Warnings*` or `*Messages*`. Existing
staged captures are retained; the rejected new capture has not been staged.
The named file triggered the limit check; it need not be the file responsible
for filling the queue. Use history management to inspect the worker and backlog.

`local-file-history-capture-read-only` controls recording read-only buffers
and existing files Emacs cannot write. The reusable module defaults to t;
your personal configuration sets nil. This also skips external-change captures
for already enrolled buffers while they are read-only, without warnings.
Existing revisions and staged jobs are retained. Reload
`local-file-history-config.el` to apply the policy in an active session.
