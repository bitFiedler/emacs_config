# Unresolved shell calls: opt-in Flymake proof of concept

`my-shell-call-check.el` adds an asynchronous Flymake backend, alongside Eglot's
backend or standalone Flycheck. `my-shell-call-check-worker.el` runs under a
separate `emacs -Q --batch` process and parses Bash with the installed tree-sitter
grammar. Neither source scripts nor helpers are executed. This is a conservative
resolution check, not a replacement for ShellCheck or a proof of runtime safety.

## Enable and try

The main init loads the module; automatic activation requires a
`.shell-call-check.json` in the script directory or a parent. It applies only to
local `sh-mode`/`bash-ts-mode` buffers. No project configuration means no worker.

Example project configuration (paths relative to this JSON file):

```json
{
  "version": 1,
  "source_roots": ["images/shared_overlay", "."],
  "command_roots": ["build/target", "images/shared_overlay", "images/rescue_overlay"],
  "external_commands": ["architecture_specific_tool"]
}
```

- `source_roots`: allowed source search roots. Absolute shell source paths are
  rooted under each directory: `/bin/helpers.sh` maps to
  `images/shared_overlay/bin/helpers.sh`. Relative paths first try the sourcing
  file's directory. Existing sources must resolve inside a configured root;
  symlink escapes are rejected. Cycles are read once.
- `command_roots`: directories representing target filesystems or overlays.
  Bare commands are checked under `bin`, `sbin`, `usr/bin` and `usr/sbin`.
  Absolute command paths are rooted directly under these roots. A regular file
  counts as a provided command; install-time executable bits are not validated.
- `external_commands`: explicit names supplied by packages, generators or other
  architecture branches absent from the current target tree. Keep this list
  narrow: an entry intentionally suppresses unresolved-call warnings.
- Optional `command_inventory`: path to a text file with one known command name
  per line, relative to the JSON file or absolute. Useful for a cached target
  container inventory when no target tree is available. The checker never runs
  Docker or refreshes it automatically; stale inventories can hide removals.
  Prefer actual runtime target commands, not the developer workstation/build
  container's tools. Absolute calls also accept inventory basenames; inventory
  membership therefore does not prove installation at that exact absolute path.

To activate in an already-open script, evaluate with `M-:`:

```elisp
(load-file "~/emacstools/my-shell-call-check.el")
```

The reload finds matching open buffers and starts their check. Alternatively
run `M-x my/shell-call-check-mode`. Use `M-x flymake-show-buffer-diagnostics` to
list findings. The current gutter, hover, severity colours and multi-finding
inversion also apply to these Flymake diagnostics. No new keybindings are added.
Toggle the minor mode off to stop it for that buffer and clear its diagnostics;
existing Eglot/Flycheck backends are retained. Reopening/reloading the project
configuration opts the buffer in again. Remove/rename the JSON to stop automatic
activation for the project, and disable the mode in already-open buffers.

Dependencies: Emacs with tree-sitter and a Bash grammar visible to its `-Q`
worker (normally under `~/.emacs.d/tree-sitter`). No Python/npm dependency.
Custom grammar directories available only through the interactive init are not
currently forwarded to the isolated worker; install in a normal grammar search
location for this prototype. The backend shows an availability note if the
worker cannot load the grammar.

## What it checks

The worker builds a function-name set from the current **unsaved main buffer**
and recursively sourced files on disk. It collects literal command calls,
including calls inside functions and command substitutions, and resolves them
against that set, Bash builtins, target command roots and configured external
commands. Helper buffers with unsaved edits must be saved before those edits
are included. It reads JSON data only; it never evaluates configuration Lisp.
It does not change any shell scripts or source-path settings used by ShellCheck.

| Diagnostic | Meaning |
| --- | --- |
| `SHCALL001` warning | Unresolved command/function with a complete static source graph |
| `SHCALL001` note | Unresolved call, but missing sources/parse errors make analysis incomplete |
| `SHCALL002` note | Dynamic/unresolved source path; contains or inherits the main source-site location |
| `SHCALL003` note | Parse error in the main script/helper; analysis is incomplete |
| `SHCALL004` note | Output capped at 300 findings |
| `SHCALL000` note | Checker unavailable: configuration, grammar, worker failure, timeout or resource limit |

“Unresolved” means not found in the **configured analysis context**. It does not
assert that a function must be defined: a target package may provide a command
with that name. Add verified target roots/names rather than suppressing findings
blindly. The checker does not use the desktop `PATH` automatically.

## Bounds and asynchronous behaviour

- One isolated worker per buffer, canceled when a newer check begins or the
  buffer/mode closes. Several buffers can each have a worker.
- Default wall timeout: 8 seconds (`my/shell-call-check-timeout`). Timeout/failure
  reports a note instead of treating the file as checked successfully.
- Modified-tick/generation checks reject stale worker results. Narrowed buffers
  are checked against the widened unsaved text, with absolute character positions.
- Main/helper limit: 2 MiB each; total source text 8 MiB; at most 64 helper files;
  JSON config 64 KiB; optional inventory 2 MiB; at most 300 findings plus a note.
- The UI copies the bounded main text and launches the process; parsing and
  source/target filesystem lookups happen in the worker. Config discovery is a
  local parent-directory lookup. This is not a global worker queue.
- Flymake scheduling/idle behaviour is retained. The module does not poll Docker,
  install dependencies, run project scripts, or start a language server.

## Deliberate limitations

- All static definitions count regardless of branch or execution order. This can
  miss use-before-definition and conditional definitions that do not execute.
- Dynamic names (`"$command"`), `eval`, aliases and functions imported from the
  environment are not resolved. Dynamic command names are skipped; no fake
  definite error is generated.
- ShellCheck `source=` directives and source paths involving variable expansion
  are not interpreted by this prototype. It has its own JSON mapping; unresolved
  source paths generate an incomplete-analysis note.
- Calls behind wrappers (`sudo`, `env`, `command`, `exec`, `xargs`), strings sent
  to another shell, remote commands and traps stored as strings are not followed.
- Only calls in the main script are diagnosed. Helpers contribute definitions
  and nested source dependencies; their own unresolved calls require opening
  them as the main buffer.
- Command roots/inventories are context-dependent. Missing/generated target trees,
  architecture differences and package availability can produce false positives.
  Merely finding a command name cannot prove that the correct function is used.
- This check is not control-flow analysis, does not prove command arguments are
  valid, and does not replace tests in a disposable target environment.

## Validation

Thirteen isolated ERT tests cover helper/target resolution, literal definitions,
command substitutions, no execution, incomplete analysis, source cycles/symlink
escapes, size/config errors, missing grammar, narrowed positions, real async
Flymake publication, preservation of other backends, cancellation/stale replies,
disabling and timeout cleanup. Both runtime files byte-compile with warnings
as errors. No real SSH/GUI session was controlled.

Run:

```sh
emacs -Q --batch -l emacstools/my-shell-call-check-tests.el
```
