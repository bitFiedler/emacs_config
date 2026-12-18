# Native build and automatic prerequisites

Run from the emacs_config checkout (Python 3 and initialized submodules required):

```sh
git submodule update --init --recursive
python3 build-native.py --dry-run
python3 build-native.py
```

The script builds the latest Emacs 31 branch and pinned vterm/LSP booster sources. Normal invocation now
prepares missing system packages, bootstraps missing Cargo, builds both modules,
installs Emacs into a user-local versioned prefix, deploys activation/native paths through the recoverable installer, then ensures the bundled
font files are installed. It does not install all Emacs configuration files or
language servers. Do not run the whole script with sudo: apt requests sudo only
for its own operations; Rust, native deployment and fonts belong to your user.

## Latest Emacs 31 from Git

Normal `build-native.py` now builds Emacs from Savannah's latest **`emacs-31`**
branch before vterm/booster. No apt/Homebrew Emacs package is installed. It follows
[this upstream repository](https://git.savannah.gnu.org/git/emacs.git/) and the
repository's `INSTALL.REPO` instructions. Savannah's `emacs-31` ref was verified
on 2026-12-03; each normal run fetches its then-current tip rather than pinning
that observation forever.

External source discovery (first existing path): `~/sourcen/emacs`, `~/src/emacs`,
`~/emacs`. An existing folder must be a Git checkout with Savannah as `origin`
and the `emacs-31` branch checked out; an unrelated folder is never overwritten.
If none exists, clone to `~/sourcen/emacs`. New clones use `--depth 1` and
`--single-branch --branch emacs-31`, fetching only the branch-tip history needed
to build. Clone/fetch retries transient network/HTTP 500/502/503/504 failures up
to three attempts (one- and two-second pauses). Authentication/configuration
failures are not retried. A persistent HTTP 500 is a Savannah-side failure; retry
later rather than treating an incomplete clone as usable. The normal redirect to
`https.git.savannah.gnu.org` is accepted.

Clones are downloaded into an owned temporary sibling directory and moved to the
requested path only after success. Failed partial transfers are removed only
inside that owned temporary area; existing checkouts/files are never deleted.
An incomplete folder left by an older/manual clone is not automatically removed.
No alternate Git host is silently substituted. See [Git clone depth semantics](https://git-scm.com/docs/git-clone).

Override the external checkout with:

```sh
python3 build-native.py --emacs-source ~/other-checkouts/emacs
```

Tracked edits or local/divergent commits stop the update. Untracked files such as
`prepare.sh` are retained; Git will refuse an update if one would be overwritten.
Updates use fetch and fast-forward-only merge, never reset/clean/stash. A failed
fetch stops the build rather than silently treating old source as latest. The
separate source checkout remains outside emacs_config and is not a new submodule.

A detached build worktree under `~/.cache/emacs-config/emacs-31/worktrees/` avoids
changing the existing source checkout's configured/in-tree build. Compiler outputs
are under that cache's `build/` directory. Linux uses your prepare.sh profile:
GCC 14, PGTK, Xwidgets, tree-sitter, Mailutils, file notification and requested
image libraries, with `--disable-gc-mark-trace` and uncompressed installation.
Dynamic modules, SQLite, GnuTLS and native compilation are explicitly enabled.
Steps are `autogen.sh`, configure, `make -j N bootstrap`, then `make install`.
No old WebKit version-check patch is applied; configure failures are reported.

Linux apt setup additionally installs the Emacs development headers/tools listed
in `build-emacs.py`, including GCC 14/libgccjit 14, GTK3, WebKitGTK 4.1, tree-sitter,
Mailutils, Texinfo and Autoconf. Repositories must provide these packages; the
script does not add PPAs or change distribution repositories automatically.
macOS uses its separate Cocoa/NS profile, Clang and Homebrew libraries, not PGTK
or GCC-14-specific Linux options. NS self-containment is disabled so user-local
prefix installation is honored; no `/Applications` bundle is replaced.

Additional configure options:

```sh
python3 build-native.py --emacs-configure-arg=--without-imagemagick
```

`--prefix` is managed and cannot be overridden. Installation uses
`~/.local/opt/emacs-31/<commit>-<profile>/`, preserving old installed revisions.
The profile includes configure flags and compiler environment. A batch `-Q` check
verifies startup, major version 31, modules, SQLite, tree-sitter and native
compilation before recording a completed installation and before reusing one
for activation. A failed startup check stops deployment and reports the
executable path. Retain prefixes referenced by current or rollback links.
Do not run simultaneous builds sharing this checkout/cache.

`~/.local/bin/emacs` and `emacsclient` are activated together through the existing
backup/skip/cancel installer journal after the native dependencies build. If
`~/.local/bin` precedes `/usr/local/bin` in PATH, new shell launches use this Emacs.
Use `hash -r`, `command -v emacs` and `emacs --version` to check. Existing running
Emacs and `/usr/local` files are untouched; desktop launchers with absolute paths
continue using their configured binary. Restart Emacs explicitly when ready.

`--skip-emacs` restores the previous behavior of building only vterm/booster.
`--build-only` fetches/builds source but skips `make install`, activation links and
fonts. `--dry-run` prints the planned Git/compiler/install operations without
fetching, cloning, building, or writing. A placeholder commit in dry-run output
means the latest revision is deliberately not fetched until normal execution.

## System packages

On Debian/Ubuntu/Pop!_OS Linux, installed status is queried with `dpkg-query`.
Only missing packages are passed to `apt-get install -y` after an `apt-get update`:
`build-essential`, `cmake`, `libtool-bin`, `libvterm-dev`, `pkg-config`, `git`,
`curl`, `ca-certificates`, `fontconfig`. Root runs apt directly; other users use
sudo. An apt failure stops the build. Other Linux package managers are not yet
automated; prepare dependencies manually and use `--skip-deps` there.

On macOS, Homebrew must already exist. Missing formulae are installed with
`brew install`: `cmake`, `libtool`, `libvterm`, `pkg-config`, `git`, `curl`.
Installed `pkgconf` satisfies the `pkg-config` alias. The script checks Apple's
Command Line Tools through `xcrun --find clang`; if missing it requests
`xcode-select --install` and stops until installation is finished and the script
is rerun. Homebrew is not installed automatically. CMake receives Homebrew's
prefix automatically unless `--cmake-arg=-DCMAKE_PREFIX_PATH=...` was supplied.

These host package/toolchain changes are separate from recoverable configuration
deployment. `--home PATH` changes the deployment/font destination; it does not
redirect apt, Homebrew or rustup to another account. `--build-only` still prepares
build dependencies, but skips native deployment and font installation.

## Missing Cargo and Rust

The invoking user's `${CARGO_HOME:-~/.cargo}/bin` is added to the build process
PATH, without editing shell startup files. A working `cargo --version` means the
existing toolchain is reused when rustup is also available; normal builds do
not upgrade an already working setup automatically.

On Linux, if rustup is missing it is installed through apt (even when a separate
Cargo executable already exists):

```sh
sudo apt-get update
sudo apt-get install -y --no-remove rustup
rustup update stable
```

This implements `sudo apt install rustup` using apt-get's script interface. An apt
repository without a rustup candidate fails clearly; it does not fall back to curl.
`--no-remove` prevents silently removing a conflicting distro Rust installation.
Existing user-local rustup is recognized too; no apt duplicate is installed.

On macOS, if rustup is missing the official installer is downloaded with:

```sh
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs --output <temporary-script>
sh <temporary-script> -y --profile minimal --default-toolchain stable --no-modify-path
rustup update stable
```

This is the separate-download equivalent of the [official Rust installation
command](https://rust-lang.org/install). Download failure prevents execution;
the temporary script is cleaned up afterward. After bootstrap, that build uses
`RUSTUP_TOOLCHAIN=stable` and verifies Cargo. Rust setup is user-local and is not
part of the native-file rollback journal. `--skip-deps` prevents apt installation of missing rustup on Linux and reports
the manual setup command instead. It still allows an existing rustup to install
a missing stable toolchain; macOS bootstrap remains user-local.

## Bundled fonts

Normal successful deployment invokes the existing checksum-verifying
`fonts/install.py` for JetBrains Mono and Symbols Nerd Font Mono, licenses/notices
and the preview WOFF2 asset. Installed managed files are compared by checksum:
unchanged files are skipped, missing files installed, and changed destinations
backed up under `~/emacstools/backup/fonts/`. This ensures the exact bundled files
in the managed directory; it does not remove other system font installations.

- Linux: `${XDG_DATA_HOME:-~/.local/share}/fonts/emacs-config/` for the current home;
  another `--home` uses that home's `.local/share/fonts/emacs-config/`.
- macOS: `~/Library/Fonts/emacs-config/` (or the selected target home).
- Preview asset: `~/emacstools/assets/nerd-symbols.woff2`.

The installer refreshes Fontconfig if `fc-cache` is available. macOS uses the user
Fonts directory; restart graphical Emacs if new fonts do not appear immediately.
Font backups are separate from `install.py`'s native-path recovery journal.

## Options and recovery

```sh
# Show commands and read-only detection; no installs, downloads, writes or builds:
python3 build-native.py --dry-run
# Supply dependencies manually:
python3 build-native.py --skip-deps
# Build without installing native destinations or fonts:
python3 build-native.py --build-only
# Deploy native outputs but leave font files alone:
python3 build-native.py --skip-fonts
# Approve recoverable replacement of existing native destinations:
python3 build-native.py --backup
```

`--jobs N` controls compilation parallelism (existing default: at most eight).
`--dry-run` prints missing-package/rustup/font commands without executing them;
read-only package, compiler and Cargo version queries may run. It does not run
font installation even with `--dry-run` passed to that child command: the command
is only printed. Existing native destinations retain backup/skip/cancel handling.
Font replacements use the existing font installer's automatic verified backups.

Use `python3 install.py --list-backups` and `--restore ID` for native path/binary
recovery. Building an already linked vterm changes its module in the submodule
checkout; native rollback does not undo those build artifacts. Restart Emacs
before loading a rebuilt native module. Keep `~/.local/bin` in shell/Emacs paths.

## Validation and sources

The full Python suite passes (85 tests), including dependency command selection,
existing/missing Cargo, failed download rejection, dry-run/build-only behavior,
platform font destinations, repeated real font installation and replacement
backups in a temporary home. Package downloads, real native builds and macOS
execution were not run as part of this change.

Sources: [Rust installation](https://rust-lang.org/install),
[rustup installation](https://rust-lang.github.io/rustup/installation/index.html),
[Homebrew libvterm](https://formulae.brew.sh/formula/libvterm), and the pinned
[vterm CMake configuration](../emacstools/emacs-libvterm/CMakeLists.txt).

## Startup recovery: force a rebuild from .el sources

If Emacs stops during startup with undefined functions, incompatible bytecode or
package-loading errors—especially after changing Emacs builds—try a forced
rebuild of installed package bytecode from its `.el` sources:

```sh
~/.local/bin/emacs -Q --batch --eval \
  '(progn
     (setq load-suffixes (quote (".el")))
     (require (quote package))
     (package-initialize)
     (package-recompile-all))'
```

Run this with the same executable that fails during normal startup (replace the
path if needed), then restart Emacs. `-Q` skips personal configuration, and the
source-only load setting applies only to this repair process. The rebuild is
forced even when existing `.elc` timestamps appear current. Package source files,
settings and user documents are preserved; generated package `.elc` files are
replaced. This is package recompilation, not a C/Rust native-module rebuild.

Read any reported compilation errors: the built-in command can continue past a
failed package, so process exit status alone is not proof of success. This step
addresses stale compiled packages; if startup still fails, inspect the new
traceback for configuration errors or mixed Emacs/library paths. It does not
recompile personal modules outside package.el's installed-package directories.

## Helm/EIEIO bytecode mismatch after changing Emacs

If startup fails in `helm-source` with `void-function eieio--defgeneric-init-form`,
a compiled package is calling an obsolete EIEIO helper not loaded/provided by the
current runtime. A package `.elc` can survive a source-built Emacs upgrade or a
switch between different Emacs 31 builds. Do not define a dummy replacement for
this function or edit Helm's upstream files just to bypass the error.

Recompile package bytecode with the newly installed Emacs in a clean process:

```sh
~/.local/bin/emacs -Q --batch --eval \
  '(progn (setq load-suffixes (quote (".el"))) (require (quote package)) (package-initialize) (package-recompile-all))'
```

Use the actual affected executable if it differs from `~/.local/bin/emacs`.
`-Q` skips personal init; the temporary source-only load suffix avoids importing
stale compiled package dependencies while recompiling. `package-recompile-all`
regenerates installed package `.elc` files from their sources, leaving settings
and package source files intact. Inspect compilation errors (the built-in command
can report individual failures without a nonzero process status). Then restart
Emacs normally. Recompiling with the old executable and then launching the new
one can reproduce the mismatch. If it persists, record `emacs-version`,
`emacs-repository-version`, `(locate-library "eieio")` and
`(locate-library "helm-source")` from the affected executable to check for mixed
installations. This recovery was documented after inspecting both APIs; the
working packages on the development device were not rewritten.

## Very old packages after an Emacs upgrade

If recovery still fails and paths show versions such as `helm-20180430`,
`helm-core-20180423` or `use-package-20180314`, recompilation is not enough:
it changes bytecode, not the package's old source/API usage. Upgrade the affected
packages using a clean process with the current Emacs executable.

First preserve the old installed package tree, from a shell:

```sh
mkdir -p ~/emacstools/backup
tar -C ~/.emacs.d -czf ~/emacstools/backup/elpa-before-upgrade-$(date +%Y%m%d-%H%M%S).tar.gz elpa
```

Then update Helm and its core (network access required):

```sh
~/.local/bin/emacs -Q --batch --eval \
  '(progn
     (setq load-suffixes (quote (".el")))
     (require (quote package))
     (setq package-archives
           (quote (("gnu" . "https://elpa.gnu.org/packages/")
                   ("melpa" . "https://melpa.org/packages/"))))
     (package-initialize)
     (package-refresh-contents)
     (package-upgrade (quote helm-core))
     (package-upgrade (quote helm)))'
```

This targets the old-Helm case, so `Cannot upgrade` for an already-current package
should be investigated rather than taken as proof of the original failure.
Restart normally after upgrading. Other old packages may need upgrading too:
from a clean `emacs -Q`, initialize package.el/configure the archives as above and
run `M-x package-upgrade-all`. It asks before upgrading interactively. Keep the
package backup until the configuration starts successfully. Existing init files,
sessions and personal documents do not need to be removed.

`Missing lexical-binding cookie` warnings mean a source file does not explicitly
declare its Elisp dialect. Many old generated `*-autoloads.el` files lack this
header. These warnings do not by themselves mean the file failed to load; they
are separate from `Symbol's value as variable is void: helm--setup-source`.
Do not bulk-add `lexical-binding: t` to old package files: that can change dynamic
binding semantics. Upgrade packages/regenerate their autoloads through package.el
instead. The unknown-function native-compiler messages may describe optional
integrations or outdated APIs; they are not automatically fatal either. Diagnose
any messages remaining after the actual startup error has been fixed. This is
not a reason to suppress all compiler/file warnings globally.

The development device's installed Helm loads successfully; its working package
tree was not upgraded merely to reproduce another device's legacy-package state.
