#!/usr/bin/env python3
"""Build Savannah Emacs 31 plus pinned vterm/booster and install for the current user."""
import argparse
import importlib.util
import os
from pathlib import Path
import platform
import shlex
import shutil
import subprocess
import sys
import tempfile

REPO = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location('config_installer', REPO / 'install.py')
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)

emacs_spec = importlib.util.spec_from_file_location('emacs_source_builder', REPO / 'build-emacs.py')
emacs_builder = importlib.util.module_from_spec(emacs_spec)
emacs_spec.loader.exec_module(emacs_builder)


APT_PACKAGES = ('build-essential', 'cmake', 'libtool-bin', 'libvterm-dev',
                'pkg-config', 'git', 'curl', 'ca-certificates', 'fontconfig')
BREW_PACKAGES = ('cmake', 'libtool', 'libvterm', 'pkg-config', 'git', 'curl')


def run(command, dry_run=False, **kwargs):
    """Print one argv-safe operation and execute unless this is a dry run."""
    print('+ ' + shlex.join(str(arg) for arg in command), flush=True)
    if not dry_run:
        return subprocess.run(command, check=True, **kwargs)


def missing_packages(system, with_emacs=True):
    """Query installed packages without updating indexes or modifying the host."""
    if system == 'Linux':
        if not (shutil.which('apt-get') and shutil.which('dpkg-query')):
            raise installer.InstallError('Automatic Linux setup requires apt-get/dpkg-query; install dependencies manually and use --skip-deps.')
        result = subprocess.run(['dpkg-query', '-W', '-f=${Package}\t${db:Status-Status}\n',
                                 *(APT_PACKAGES + emacs_builder.APT_PACKAGES if with_emacs else APT_PACKAGES)], capture_output=True, text=True)
        if result.returncode not in (0, 1):
            raise installer.InstallError('Cannot query Debian packages: ' + result.stderr.strip())
        installed = {line.split('\t')[0] for line in result.stdout.splitlines()
                     if line.endswith('\tinstalled')}
        return [name for name in (APT_PACKAGES + emacs_builder.APT_PACKAGES if with_emacs else APT_PACKAGES) if name not in installed]
    if not shutil.which('brew'):
        raise installer.InstallError('Homebrew is missing; install Homebrew first, then rerun (or use --skip-deps).')
    result = subprocess.run(['brew', 'list', '--formula', '--versions'],
                            capture_output=True, text=True, check=True)
    installed = {line.split()[0] for line in result.stdout.splitlines() if line.strip()}
    # pkg-config is an alias of the pkgconf formula in current Homebrew.
    if 'pkgconf' in installed:
        installed.add('pkg-config')
    return [name for name in (BREW_PACKAGES + emacs_builder.BREW_PACKAGES if with_emacs else BREW_PACKAGES) if name not in installed]


def prepare_dependencies(system, dry_run=False, with_emacs=True):
    """Install only missing system packages using the native package manager."""
    missing = missing_packages(system, with_emacs)
    if missing:
        if system == 'Linux':
            prefix = [] if os.geteuid() == 0 else ['sudo']
            if prefix and not shutil.which('sudo'):
                raise installer.InstallError('sudo is required to install missing apt packages: ' + ', '.join(missing))
            run(prefix + ['apt-get', 'update'], dry_run)
            run(prefix + ['apt-get', 'install', '-y', *missing], dry_run)
        else:
            run(['brew', 'install', *missing], dry_run)
    else:
        print('System build packages are already installed.')
    if system == 'Darwin':
        result = (subprocess.run(['xcrun', '--find', 'clang'], capture_output=True, text=True)
                  if shutil.which('xcrun') else None)
        if result is None or result.returncode:
            run(['xcode-select', '--install'], dry_run)
            if not dry_run:
                raise installer.InstallError('Finish Apple Command Line Tools installation, then rerun build-native.py.')


def prepare_rust(dry_run=False, system=None, install_packages=True):
    """Find Cargo, or bootstrap stable Rust for the invoking user via rustup.
    Return a build environment without changing the caller's shell profiles.
    """
    env = os.environ.copy()
    cargo_home = Path(env.get('CARGO_HOME', Path.home() / '.cargo')).expanduser()
    env['PATH'] = str(cargo_home / 'bin') + os.pathsep + env.get('PATH', '')
    system = system or platform.system()
    rustup = shutil.which('rustup', path=env['PATH'])
    bootstrapped = False
    if not rustup and system == 'Linux':
        if not install_packages:
            raise installer.InstallError('rustup is missing; install it with sudo apt install rustup, or rerun without --skip-deps.')
        if not shutil.which('apt-get'):
            raise installer.InstallError('apt-get is required to install rustup on Linux; install rustup manually first.')
        prefix = [] if os.geteuid() == 0 else ['sudo']
        if prefix and not shutil.which('sudo'):
            raise installer.InstallError('sudo is required to install rustup.')
        run(prefix + ['apt-get', 'update'], dry_run)
        run(prefix + ['apt-get', 'install', '-y', '--no-remove', 'rustup'], dry_run)
        rustup = shutil.which('rustup', path=env['PATH']) or ('rustup' if dry_run else None)
        if not rustup:
            raise installer.InstallError('apt finished without an available rustup executable.')
        bootstrapped = True
    cargo = shutil.which('cargo', path=env['PATH'])
    if cargo and not bootstrapped and rustup:
        result = subprocess.run([cargo, '--version'], env=env, capture_output=True, text=True)
        if result.returncode == 0:
            print('Cargo is available: ' + result.stdout.strip())
            return env
    if not rustup:
        download = ['curl', '--proto', '=https', '--tlsv1.2', '-sSf',
                    'https://sh.rustup.rs']
        install_args = ['-y', '--profile', 'minimal', '--default-toolchain', 'stable', '--no-modify-path']
        if dry_run:
            run(download + ['--output', '<temporary rustup-init.sh>'], True)
            run(['sh', '<temporary rustup-init.sh>', *install_args], True)
            rustup = str(cargo_home / 'bin/rustup')
        else:
            if not shutil.which('curl'):
                raise installer.InstallError('curl is required for rustup; install it or enable dependency setup.')
            with tempfile.TemporaryDirectory(prefix='emacs-rustup-') as directory:
                script = Path(directory) / 'rustup-init.sh'
                # Separate download and execution: failed curl can never execute a partial script.
                run(download + ['--output', str(script)], env=env)
                run(['sh', str(script), *install_args], env=env)
            rustup = shutil.which('rustup', path=env['PATH'])
            if not rustup:
                raise installer.InstallError('rustup installation finished without an executable in CARGO_HOME/bin.')
    run([rustup, 'update', 'stable'], dry_run, env=env)
    env['RUSTUP_TOOLCHAIN'] = 'stable'
    if not dry_run:
        cargo = shutil.which('cargo', path=env['PATH'])
        if not cargo:
            raise installer.InstallError('Cargo is still unavailable after rustup setup.')
        subprocess.run([cargo, '--version'], env=env, check=True)
    return env


def font_command(repo, home, system):
    """Reuse the verified, repeatable bundled-font installer for this target home."""
    if system == 'Darwin':
        directory = home / 'Library/Fonts/emacs-config'
    else:
        data = Path(os.environ.get('XDG_DATA_HOME', home / '.local/share')) if home == Path.home().resolve() else home / '.local/share'
        directory = data / 'fonts/emacs-config'
    return [sys.executable, str(repo / 'fonts/install.py'), '--font-dir', str(directory),
            '--asset-dir', str(home / 'emacstools/assets'),
            '--backup-dir', str(home / 'emacstools/backup/fonts')]


def commands(repo, jobs, cmake_args=()):
    vterm = repo / 'emacstools/emacs-libvterm'
    booster = repo / 'emacstools/emacs-lsp-booster'
    return [
        ['cmake', '-S', str(vterm), '-B', str(vterm / 'build'), *cmake_args],
        ['cmake', '--build', str(vterm / 'build'), '--parallel', str(jobs)],
        ['cargo', 'build', '--release', '--locked', '--manifest-path', str(booster / 'Cargo.toml'),
         '--target-dir', str(booster / 'target'), '--jobs', str(jobs)],
    ]


def deployment(repo, home, binary, emacs_links=()):
    plan = []
    for source in installer.submodule_sources(repo):
        target = home / source.relative_to(repo)
        installer.check_parents(home, target)
        if target.is_symlink() and target.resolve() == source.resolve():
            continue
        plan.append({'target': str(source.relative_to(repo)), 'kind': 'link', 'source': str(source),
                     'original': installer.fingerprint(target),
                     'expected': {'type': 'link', 'target': str(source)}})
    target = home / '.local/bin/emacs-lsp-booster'
    installer.check_parents(home, target)
    expected = installer.fingerprint(binary)
    if installer.fingerprint(target) != expected or not os.access(target, os.X_OK):
        plan.append({'target': str(target.relative_to(home)), 'kind': 'copy', 'source': str(binary),
                     'original': installer.fingerprint(target), 'expected': expected})
    for source, target in emacs_links:
        installer.check_parents(home, target)
        expected = {'type': 'link', 'target': str(source)}
        if installer.fingerprint(target) != expected:
            plan.append({'target': str(target.relative_to(home)), 'kind': 'link', 'source': str(source),
                         'original': installer.fingerprint(target), 'expected': expected})
    installer.check_parents(home, home / 'emacstools/backup/install/session/manifest.json')
    return plan


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--home', type=Path, default=Path.home(), help='existing target home directory')
    parser.add_argument('--jobs', type=int, default=min(os.cpu_count() or 2, 8))
    parser.add_argument('--dry-run', action='store_true', help='print commands; do not build or install')
    parser.add_argument('--build-only', action='store_true', help='compile without changing installed paths')
    parser.add_argument('--stage-system-emacs', type=Path, metavar='PATH',
                        help='stage a Linux Emacs build for install.py --all-users')
    parser.add_argument('--skip-deps', action='store_true', help='skip apt/Homebrew package checks and installation')
    parser.add_argument('--emacs-source', type=Path, help='external Savannah checkout (auto: ~/sourcen/emacs, ~/src/emacs, ~/emacs)')
    parser.add_argument('--skip-emacs', action='store_true', help='build native dependencies using the existing Emacs')
    parser.add_argument('--emacs-configure-arg', action='append', default=[], help='extra Emacs configure option; use --emacs-configure-arg=--OPTION')
    parser.add_argument('--skip-fonts', action='store_true', help='skip bundled font installation')
    parser.add_argument('--backup', action='store_true', help='approve recoverable replacement of existing destinations')
    parser.add_argument('--cmake-arg', action='append', default=[], help='extra CMake option; use --cmake-arg=-DNAME=value')
    args = parser.parse_args(argv)
    if platform.system() not in ('Linux', 'Darwin'):
        parser.error('Supported systems: Linux and macOS')
    home = args.home.expanduser().resolve()
    if not home.is_dir() or args.jobs < 1:
        parser.error('--home must exist and --jobs must be positive')
    system = platform.system()
    if args.stage_system_emacs:
        if system != 'Linux' or args.skip_emacs or args.build_only:
            parser.error('--stage-system-emacs requires Linux and an Emacs build')
        if not args.skip_deps:
            prepare_dependencies(system, args.dry_run)
        emacs_builder.build(home, system, args.jobs, os.environ, args.dry_run, False, run,
                            installer.InstallError, args.emacs_configure_arg, args.emacs_source,
                            install_base=installer.SYSTEM_EMACS_BASE,
                            stage=args.stage_system_emacs.expanduser().absolute())
        return
    installer.submodule_sources(REPO)
    if not args.skip_deps:
        prepare_dependencies(system, args.dry_run, not args.skip_emacs)
    env = prepare_rust(args.dry_run, system, not args.skip_deps)
    emacs_links = []
    if not args.skip_emacs:
        emacs_links = emacs_builder.build(home, system, args.jobs, env, args.dry_run,
                                          args.build_only, run, installer.InstallError,
                                          args.emacs_configure_arg, args.emacs_source)
    cmake_args = list(args.cmake_arg)
    if system == 'Darwin' and shutil.which('brew') and not any('CMAKE_PREFIX_PATH=' in arg for arg in cmake_args):
        prefix = subprocess.run(['brew', '--prefix'], capture_output=True, text=True, check=True).stdout.strip()
        cmake_args.append('-DCMAKE_PREFIX_PATH=' + prefix)
    for command in commands(REPO, args.jobs, cmake_args):
        if not args.dry_run and not shutil.which(command[0], path=env['PATH']):
            raise installer.InstallError(f'Missing {command[0]} after dependency setup')
        run(command, args.dry_run, env=env)
    if args.dry_run:
        if args.build_only:
            print('Build-only dry run; no deployment planned.')
            return
        if emacs_links:
            print('Would activate the new user-local Emacs and matching emacsclient through the recoverable installer.')
        print(f'Would link both source directories under {home / "emacstools"} and install booster to {home / ".local/bin"}.')
        if not args.skip_fonts:
            run(font_command(REPO, home, system) + ['--dry-run'], True)
        print('Existing destinations use the installer backup/skip/cancel prompt; no files written.')
        return
    if args.build_only:
        return
    vterm = REPO / 'emacstools/emacs-libvterm/vterm-module.so'
    binary = REPO / 'emacstools/emacs-lsp-booster/target/release/emacs-lsp-booster'
    if not vterm.is_file() or not binary.is_file():
        raise installer.InstallError('Build outputs missing; nothing installed')
    installer.install(REPO, home, backup=args.backup, plan=deployment(REPO, home, binary, emacs_links))
    if not args.skip_fonts:
        run(font_command(REPO, home, system))
    print('Ensure ~/.local/bin is in PATH and Emacs exec-path. Restart Emacs to load a rebuilt native module.')


if __name__ == '__main__':
    try:
        main()
    except (installer.InstallError, subprocess.CalledProcessError, OSError) as error:
        print(f'Error: {error}', file=sys.stderr)
        sys.exit(1)
