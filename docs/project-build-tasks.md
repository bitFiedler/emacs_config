# Project build tasks (proof of concept)

`my-project-build.el` adds a Helm chooser on top of Emacs compilation mode. It supports native commands and commands in a matching Docker build container, without adding a new package dependency. Helm loads only when the chooser is opened; without Helm it uses ordinary completion. Eglot continues to provide language services independently.

## Commands and keys

| Key / command | Action |
| --- | --- |
| `C-c b b` / `M-x my/helm-project-build` | Choose and run a task |
| `C-c b p` / `C-u M-x my/helm-project-build` | Choose a task and preview its command without running it |
| `g` in a build buffer | Repeat that buffer's command |
| `g` in a build buffer | Repeat that buffer's task |
| `C-v` / `M-v` | Page down / up; CUA remaps these to its scrolling commands |
| `SPC` / Backspace | Additional compilation-mode page down / up shortcuts |
| `M-g n` / `M-g p` | Next / previous compiler diagnostic |
| `RET` on a diagnostic | Visit its source location |

Helm's action menu (`TAB`) also offers **Preview command**. Previews do not contact Docker. Before starting, Emacs offers to save modified files from that project. Builds use distinct buffers named with project, a short root hash and task name; different projects cannot accidentally reuse one another's output. Starting the same active task twice is refused. Repeat operates on the most recent build buffer in the current Emacs session; it is not persisted across restarts.

## Repeat the last selected build

Use `C-c b b` to select a task, then switch to its build buffer and press
`g` to repeat that exact command, flags and working directory. Selecting another
task changes the chosen command. Make decides what needs rebuilding. The
redundant `C-c b r` binding has been removed; `M-x my/project-build-repeat`
remains available explicitly from a source buffer if needed. A running task
cannot be started a second time through repeat.

Repeat history is per project while its last build buffer exists. The
chooser-to-repeat test selects a task through Helm callbacks, then invokes the
build buffer's actual `g` binding and checks the repeated command.

## Live output scrolling

Build windows follow new output by default, including output after compiler errors. Scrolling up into older output pauses following in that window; scrolling back until the live end is visible resumes it. `M->` jumps directly to the end and resumes following. Each window follows independently, so one split can show older output while another follows the same build.

The previous `first-error` setting stopped following at the first compiler error. Project build mode now uses live-end following with no automatic jump to the first error. Error navigation remains available through `RET` and `M-g n` / `M-g p`.

Reloading only the module upgrades already open/running build buffers without restarting their modes or processes:

```elisp
(load-file "~/emacstools/my-project-build.el")
```

The scrolling regression runs in a real isolated terminal Emacs after its first redisplay, because batch Emacs has no reliable rendered window geometry. It verifies independent windows, pause/resume, repeated pause, and rapid output bursts arriving before redisplay. Eight non-rendering ERT checks now run in batch; the scrolling check runs separately in a terminal. These include parent-root override, auto-start flag selection and the chooser-to-repeat regression.

## Per-project configuration

Merge a `nil` section into the project's existing `.dir-locals.el` (keep existing Eglot settings):

```elisp
((nil
  . ((my/project-build-tasks
      . (("Make: incremental" :command "make -j2")
         ("Make: capture compiler database"
          :command "CCACHE_DISABLE=1 bear --output compile_commands.json -- make -B -j2")
         ("CMake: configure"
          :command "cmake -S . -B build -DCMAKE_EXPORT_COMPILE_COMMANDS=ON")
         ("CMake: build" :command "cmake --build build -j2")
         ("CMake: test" :command "ctest --test-dir build --output-on-failure"))))))
```

Choose tasks appropriate to the project; this example shows alternatives. Each task is `(NAME :command SHELL-COMMAND ...)`, with an optional `:directory` relative to the project root. That directory must already exist. The project is located using built-in `project.el`; a Git checkout needs no additional project package. Task settings contain executable commands and are deliberately treated as risky local variables: review and accept Emacs's local-variable prompt. They are not globally marked safe.

For sources inside a Git submodule whose build scripts/Docker mount belong to a parent checkout, set `my/project-build-root` in the same `nil` directory-local section:

```elisp
(my/project-build-root . "/absolute/path/to/parent-checkout")
```

This optional existing absolute directory overrides only the build task root. It leaves Eglot and other `project.el` commands unchanged. The parent `.dir-locals.el` can then supply tasks inherited by source files inside the submodule. Review local-variable settings and adjust the path on another device. With nil, normal project-root discovery remains the default.

With no configured task list, a root `CMakeCache.txt` offers `cmake --build .`; otherwise a root `Makefile` offers `make -j2`. The proof of concept does not infer CMake build directories, cross-compilers, U-Boot board configurations or packaging scripts. Configure those explicitly.

Bear records compiler calls that actually occur; incremental cache hits or an up-to-date tree can produce incomplete/empty captures. The force-rebuild example avoids a no-op and disables ccache for that invocation. For an established script that captures internally, run the script directly, without nesting Bear. Keep build commands and compiler-database generation in the project; this chooser does not silently wrap all builds in Bear or reconnect Eglot.

## Docker tasks

Add both `:docker-image` and `:container-root`:

```elisp
((nil
  . ((my/project-build-tasks
      . (("Container: check tools"
          :command "command -v make && command -v bear && command -v clangd"
          :docker-image "my-build-image:latest"
          :container-root "/workspace")
         ("Container: incremental build"
          :command "make -j2"
          :docker-image "my-build-image:latest"
          :container-root "/workspace")
         ("Container: build subdirectory"
          :command "make -j2"
          :directory "tools"
          :docker-image "my-build-image:latest"
          :container-root "/workspace"))))))
```

The Python runner reuses `my-docker-clangd.py` discovery: match the exact configured image and an exact bind mount of the current project root to the configured container root. A matching running container is reused, including one started with the project's normal script. If none is running, the chooser now starts a background build container automatically. Multiple matches, Docker permission errors and daemon failures remain errors; they never trigger an additional container.

Automatic startup is enabled by `my/project-build-auto-start-docker` (default `t`). Set it to nil globally or use `:docker-auto-start nil` on a particular task when its environment must be started manually. `:docker-auto-start t` explicitly enables startup for a task. Command previews never start/restart containers; the runner's `--print-command` also refuses to start one, even with `--auto-start`.

The background container has a deterministic `emacs-build-...` name based on image, canonical host checkout, container mount and host UID. Repeated builds reuse it; a stopped container with that name is restarted only after validating its image and checkout mount. Docker's unique name prevents concurrent requests from creating duplicates. Unrelated stopped containers are left alone. Manual startup remains available for special environments.

Managed startup uses the existing local image (`--pull=never`), the checkout bind mount and work directory, host UID/GID, read-only `/etc/passwd`, and writable `HOME=/tmp`. A small `/bin/sh` wait loop keeps it alive without an interactive terminal. It does not run the interactive project startup script, copy SSH keys, mount the Docker socket, enable privileged mode, inject host proxy settings or add pretty-shell/history customization. Use a manually started matching container when those project-specific extras are needed. The local image must already contain the toolchain; missing images are reported rather than downloaded. Automatic mount creation currently rejects commas in mount paths.

These containers remain running after a build finishes or its buffer is killed, allowing subsequent builds and Eglot to reuse them. Stop a managed container explicitly with `docker stop NAME` when it is no longer needed; Eglot in that container will disconnect. Eglot itself still does not auto-start containers—run a build/tool-check task first or start one manually.

The command runs with `docker exec --workdir ... CONTAINER sh -c COMMAND`, with no TTY or interactive input. Shell commands are intentional, reviewed project configuration; the outer invocation quotes each argument. Docker's exit status appears in the compilation buffer. Paths under the configured container mount translate to the host checkout for error navigation, including relative diagnostics following Make's entering-directory messages. Output text itself stays unchanged. Translation is local to these build buffers and survives `g`/repeat. Headers outside the mount need additional mappings and are outside this proof of concept.

Requires Python 3, the Docker CLI, access to Docker, and a locally installed image containing `/bin/sh`, `sleep` and the build tools. `my/project-build-python` selects the Python executable. Install both Python helpers together; the repository installer includes them automatically. Native tasks do not need Python or Docker.

## Limits and validation

This is a chooser for existing commands, not a new build system. No automatic cleaning, signing, flashing or building on save occurs. A task that invokes a packaging script still performs every action that script contains. Interactive password prompts are not supported. Interrupting/killing a Docker client is not guaranteed to stop its container-side build; check the container before rerunning a canceled task.

Tests cover native/Docker shell quoting, directory validation, nonexecuting previews, duplicate-build rejection, compiler failure status, actual navigation to both relative and absolute simulated Docker diagnostics, and repeat/path-map persistence. Python tests cover shared container discovery handoff and non-TTY execution. A real Docker tool check can verify connectivity without compiling firmware. Full firmware builds, image builds and GUI layout are separate manual checks.

Validation on 17 November 2026: 24 Python tests and five isolated ERT tests passed. The actual Helm picker was exercised in an isolated terminal Emacs with the preview action; no build was started. A live tool-check command selected the intended running container and found Make, Bear, clangd and the compiler. The current Emacs server socket was unavailable, so activation in an existing session uses the targeted load below rather than a full configuration reload.

```elisp
;; M-: in a project file buffer; then review any directory-variable prompt.
(progn (load-file "~/emacstools/my-project-build.el")
       (hack-local-variables))
```

Automatic startup validation: 32 Python tests passed, including reuse, missing-container creation, matching stopped-container restart, conflict recovery, startup-error preservation and no startup on ambiguity/permission/daemon failures or previews. Seven non-rendering ERT tests passed; the existing rendering test is run separately in a terminal. A live isolated Docker test verified creation, repeat reuse, host UID, tool availability and restart of the same stopped container. Its temporary container was removed; user project containers were not stopped or altered. No firmware build was run. Reload the module and select a task afresh after upgrading; an old build buffer's `g` repeats its original saved command.

## Background startup defaults and named environment forwarding

The Python runner now starts a background container by default when no
running exact image/checkout-mount match exists. It reuses a running match,
or restarts its own stopped managed container after validation. This also
covers older saved compilation commands which omit `--auto-start`.
`--no-auto-start` is the explicit command-line opt-out. The Emacs
`my/project-build-auto-start-docker` option defaults to `t`; a deliberate
`:docker-auto-start nil` now emits `--no-auto-start`. Old project opt-outs
must be removed or changed to `t` to enable the default in freshly selected
tasks. Images must be installed locally; previews do not start containers.

For builds needing a credential or other environment value, use mappings
of variable names in the task:

```elisp
("Build in Docker"
 :command "make -j2"
 :docker-image "registry.example/project:latest"
 :container-root "/project"
 :docker-auto-start t
 :docker-environment ("DOWNLOAD_TOKEN=DOWNLOAD_TOKEN"
                      "DOWNLOAD_TOKEN=CI_DOWNLOAD_TOKEN"))
```

The first nonempty host source available for each target wins. Only target
names appear in Docker command arguments (`--env DOWNLOAD_TOKEN`); Docker
reads their values from the runner's environment. Values are passed during
container creation and each build execution, including reuse of existing
containers. Missing host sources leave existing container values alone.
No credential literals are saved in task configuration, build command
headers or previews. Emacs must inherit the named source variables from
its launch environment. The environment mappings are general project-build
support, not tied to one registry or project.

Reload the module and project settings, then choose a task afresh to capture
its environment mappings:

```elisp
(progn (load-file "~/emacstools/my-project-build.el")
       (hack-local-variables))
```

Use `C-c b b`, then `g` in the build buffer for repeats. Older build buffers keep their
saved arguments. The background container stays running after the build or
build-buffer closure. Native tasks are unchanged. The generic startup is a
minimal unprivileged environment; specialized device, KVM and signing setups
remain the responsibility of the project environment. A manually started
matching project container is reused.

Validation: 16 runner Python tests and nine batch ERT checks passed; the
existing scrolling-rendering test is skipped in batch. Checks cover defaults,
explicit opt-out, preview behavior, named environment aliases/fallbacks,
argument/output secrecy and reuse/restart/conflict handling. A live internal
project tool check started a background container, found all required build
tools and confirmed credential presence without printing its value. No
actual project build or cleanup was performed.

## Restoring a missing .dir-locals.el

If a project buffer was opened while `.dir-locals.el` was missing, restoring
the file does not automatically apply its settings to that existing buffer.
After restoring the file, switch to an affected source buffer and press
`M-:` to evaluate:

```elisp
(hack-local-variables)
```

Accept the project settings if prompted, then use `C-c b b` to select a build.
Repeat in other already-open buffers that need the restored settings. Newly
opened files normally load the settings automatically; no Emacs restart is
needed.

`hack-local-variables` is built into Emacs (`files.el`). It rereads directory
and file-local variables and runs the associated local-variable hooks. It
does not reload file contents, discard edits or start a build, and it does
not automatically restart an existing Eglot server. Help is available through
`C-h f hack-local-variables RET`.

## Choosing between duplicate build containers

When `C-c b b` finds multiple **running** containers with the exact configured
image and checkout bind mount, it shows their names and full IDs. Check which
container is in use, select it, then choose:

- **Reuse / connect** (default): execute the build in the selected container.
- **Restart selected container**: request confirmation, restart only that
  container, then build. Restarting interrupts its existing processes.
- **Cancel**, or `C-g`: leave containers untouched and cancel the build.

Other matching containers stay running. One running match is selected without a
prompt; no running match follows the existing auto-start policy. Docker errors
are reported rather than treated as missing containers. The selected container is shared with future Eglot connections; existing language
servers keep their connection until reconnected.

The resulting compilation command contains `--container ID`. `g` in the build buffer
reuses that ID, without repeating the restart action. Each invocation revalidates
the image and exact bind mount. If that selected container is stopped,
auto-start starts that same validated container; if it was deleted, choose the
task again with `C-c b b`. Choosing a task afresh also lets you change the
container. Existing build buffers retain their previous saved commands until
you select a task afresh. Previews do not query Docker or prompt for a container.

The runner exposes `--list-containers` for sanitized JSON metadata, `--container
ID` for a pinned build and `--container ID --restart-container` for an explicit
one-time restart without a build. Metadata contains only ID, name and running
state; environment values are not returned.

Reload with `M-: (load-file "~/emacstools/my-project-build.el")`, then use
`C-c b b` (build) or `C-c b c` (choose without building). Automated checks use mocked Docker calls; no live container restart
or project compilation is needed to validate the chooser.

### Shared Eglot selection

`C-c b c` chooses the container without starting a build. If tasks use several
image/mount contexts, select the context first. Then use `M-x eglot` in the source
buffer, or `M-x eglot-reconnect` for an existing connection. Duplicate matches
without a valid saved choice produce an error telling you to use `C-c b c`.

The selection is device-local runtime data in
`${XDG_CACHE_HOME:-~/.cache}/emacs/project-containers/`, keyed by exact image,
canonical host checkout and container mount. It contains only the selected ID.
It is never committed or added to `.dir-locals.el`. Eglot checks that the saved
container is still running and has the right image/mount. A stale choice falls
back to ordinary discovery, which still refuses unresolved duplicates. The
`--remember-container` runner action validates and saves a choice without building.

Validation: 21 runner tests, eight clangd launcher tests and 13 batch ERT tests
pass; the unrelated scrolling rendering check is skipped in batch. The tests
cover reuse, explicit restart/cancel, shared selection, stale/wrong-mount
preferences, JSON transport, no-build selection and pinned rebuilds.

### Docker choice directly from Eglot

Eglot now checks personal `my-docker-clangd.py` contacts before starting the
launcher, including reconnects. When multiple running containers match and no
valid preference exists, it opens the same container/action chooser used by
project builds. A valid saved choice is reused without prompting. Cancellation,
missing-container and Docker-access errors stop before creating a failing LSP
process; clangd arguments and other launchers remain unchanged. This also works
when only Eglot settings are configured, without project build tasks. `C-c b c`
remains available for explicitly changing the shared selection.

Reload `(load-file "~/emacstools/my-project-build.el")`, then use `M-x eglot`.
If the retry limit has already been reached, run `M-x my/eglot-reset-retries`
first. The `No Xref backend` message follows from Eglot not having connected.
Validation: 21 runner and eight clangd Python tests pass; 15 batch ERT tests
pass, including direct Eglot preflight and saved-choice reuse. The existing
scroll-rendering check is skipped in batch.

ShellCheck build output recognizes `error`, `warning`, `info` and `style` severities. Style findings (for example SC2236) use the configurable purple face `my/project-build-shellcheck-style` and informational navigation priority; they are not counted as compiler errors. Existing open project build buffers are refreshed when the module is reloaded.

APT `pmstatus:` and `dlstatus:` progress records remain visible but are excluded
from compilation diagnostic counts and navigation. This applies to normal
compilation buffers and Project-Build buffers. Reloading `my-project-build.el`
also invalidates existing compilation parsing so visible output is recounted;
it does not restart the build. Genuine GNU compiler errors/warnings and
ShellCheck severity handling remain enabled.
