# Native build and automatic prerequisites

Run from the emacs_config checkout (Python 3 and initialized submodules required):

```sh
git submodule update --init --recursive
python3 build-native.py --dry-run
python3 build-native.py
```

The script builds the pinned vterm and LSP booster sources. Normal invocation now
prepares missing system packages, bootstraps missing Cargo, builds both modules,
deploys native paths through the recoverable installer, then ensures the bundled
font files are installed. It does not install all Emacs configuration files or
language servers. Do not run the whole script with sudo: apt requests sudo only
for its own operations; Rust, native deployment and fonts belong to your user.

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

The full Python suite passes (70 tests), including dependency command selection,
existing/missing Cargo, failed download rejection, dry-run/build-only behavior,
platform font destinations, repeated real font installation and replacement
backups in a temporary home. Package downloads, real native builds and macOS
execution were not run as part of this change.

Sources: [Rust installation](https://rust-lang.org/install),
[rustup installation](https://rust-lang.github.io/rustup/installation/index.html),
[Homebrew libvterm](https://formulae.brew.sh/formula/libvterm), and the pinned
[vterm CMake configuration](../emacstools/emacs-libvterm/CMakeLists.txt).
