#!/usr/bin/env python3
"""Build the latest Savannah emacs-31 branch in a separate managed checkout."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import re
import sys
import tempfile
import time

URL = 'https://git.savannah.gnu.org/git/emacs.git'
BRANCH = 'emacs-31'
APT_PACKAGES = ('autoconf', 'automake', 'texinfo', 'gcc-14', 'libgccjit-14-dev',
                'libgtk-3-dev', 'libwebkit2gtk-4.1-dev', 'libxpm-dev', 'libgif-dev',
                'libjpeg-dev', 'libtiff-dev', 'libgnutls28-dev', 'libncurses-dev',
                'libjansson-dev', 'libharfbuzz-dev', 'libtree-sitter-dev', 'libxml2-dev',
                'librsvg2-dev', 'libmagickwand-dev', 'libpng-dev', 'libsqlite3-dev',
                'libgmp-dev', 'libacl1-dev', 'libgpm-dev', 'libdbus-1-dev',
                'libsystemd-dev', 'mailutils', 'libmailutils-dev')
BREW_PACKAGES = ('autoconf', 'automake', 'texinfo', 'gnutls', 'tree-sitter',
                 'libxml2', 'libgccjit', 'librsvg', 'imagemagick', 'gmp', 'sqlite',
                 'jpeg-turbo', 'libpng', 'giflib', 'libtiff', 'webp', 'harfbuzz')


def query(source, *arguments):
    return subprocess.run(['git', '--no-optional-locks', '-C', str(source), *arguments], capture_output=True,
                          text=True, check=True).stdout.strip()


def source_directory(home, explicit=None):
    """Reuse a conventional external checkout; never put Emacs in emacs_config."""
    if explicit is not None:
        return explicit.expanduser().absolute()
    for path in (home / 'sourcen/emacs', home / 'src/emacs', home / 'emacs'):
        if path.exists():
            return path
    return home / 'sourcen/emacs'


def network_operation(command, dry_run, run, error):
    """Retry transient Git transport failures, retaining the actual diagnostics."""
    if dry_run:
        return run(command, True)
    for attempt in range(1, 4):
        try:
            if command[:2] == ['git', 'clone'] and attempt > 1:
                partial = Path(command[-1])
                if partial.exists():
                    partial.rename(partial.with_name('failed-attempt-' + str(attempt - 1)))
            result = run(command, capture_output=True, text=True)
            if result is not None:
                if result.stdout:
                    print(result.stdout.rstrip(), flush=True)
                if result.stderr:
                    print(result.stderr.rstrip(), file=sys.stderr, flush=True)
            return
        except subprocess.CalledProcessError as failure:
            detail = failure.stderr or failure.stdout or str(failure)
            if isinstance(detail, bytes):
                detail = detail.decode('utf-8', 'replace')
            print(detail.rstrip(), file=sys.stderr, flush=True)
            transient = re.search(r'(?i)(HTTP.*(?:500|502|503|504)|returned error: (?:500|502|503|504)|could not resolve|failed to connect|connection.*(?:reset|timed out|closed)|early EOF|expected .packfile.|HTTP/2.*(?:stream|error))', detail)
            if not transient or attempt == 3:
                raise error('Git source download failed' +
                            (' after 3 attempts; Savannah may be temporarily unavailable. Rerun later.'
                             if transient else '; see Git diagnostics above.')) from failure
            print('Transient Git failure; retrying ({}/3)...'.format(attempt + 1), flush=True)
            time.sleep(attempt)


def clone_source(source, dry_run, run, error):
    """Clone only the branch tip, publishing the destination after success."""
    command = ['git', 'clone', '--depth', '1', '--single-branch', '--branch', BRANCH, URL]
    if dry_run:
        network_operation(command + [str(source)], True, run, error)
        return
    source.parent.mkdir(parents=True, exist_ok=True)
    # Only the temporary directory is owned/removed by this function. Existing
    # source paths are never cleaned, reset or removed after a failed transfer.
    with tempfile.TemporaryDirectory(prefix='.' + source.name + '-clone-', dir=source.parent) as directory:
        staging = Path(directory) / 'source'
        network_operation(command + [str(staging)], False, run, error)
        if source.exists() or source.is_symlink():
            raise error('Emacs destination appeared during cloning; preserving it: ' + str(source))
        staging.rename(source)


def update_source(source, dry_run, run, error):
    """Fetch only emacs-31; reject dirty, foreign, detached or divergent checkouts."""
    if source.is_symlink():
        raise error('Managed Emacs source must not be a symlink: ' + str(source))
    if not source.exists():
        clone_source(source, dry_run, run, error)
        return '<latest-emacs-31-commit>' if dry_run else query(source, 'rev-parse', 'HEAD')
    if not (source / '.git').is_dir():
        raise error('Managed Emacs source is not an ordinary Git checkout: ' + str(source))
    remote = query(source, 'remote', 'get-url', 'origin').rstrip('/')
    if remote not in (URL, 'https://https.git.savannah.gnu.org/git/emacs.git'):
        raise error('Refusing to update an Emacs checkout with a different origin: ' + remote)
    if query(source, 'branch', '--show-current') != BRANCH:
        raise error('Managed Emacs checkout must be on ' + BRANCH)
    if query(source, 'status', '--porcelain', '--untracked-files=no'):
        raise error('Managed Emacs source has tracked changes; preserve/commit them before updating: ' + str(source))
    network_operation(['git', '-C', str(source), 'fetch', 'origin', BRANCH], dry_run, run, error)
    if not dry_run:
        result = subprocess.run(['git', '-C', str(source), 'merge-base', '--is-ancestor',
                                 'HEAD', 'FETCH_HEAD'])
        if result.returncode:
            raise error('Managed Emacs history diverged or has local commits; refusing to reset it.')
    run(['git', '-C', str(source), 'merge', '--ff-only', 'FETCH_HEAD'], dry_run)
    return '<latest-emacs-31-commit>' if dry_run else query(source, 'rev-parse', 'HEAD')


def configure_options(system):
    common = ['--without-compress-install', '--with-modules', '--with-tree-sitter',
              '--with-native-compilation', '--with-xwidgets', '--with-sqlite3',
              '--with-gnutls', '--with-gif', '--with-png', '--with-jpeg',
              '--with-rsvg', '--with-tiff', '--with-imagemagick']
    if system == 'Linux':
        return ['--disable-gc-mark-trace', '--with-mailutils', '--with-file-notification=yes',
                '--with-pgtk', '--with-x-toolkit=yes', *common]
    return ['--with-ns', '--disable-ns-self-contained', *common]


def verify_installation(executable, env, run, error):
    """Verify startup without loading the user's configuration."""
    expression = (
        '(unless (and (= emacs-major-version 31) module-file-suffix '
        '(sqlite-available-p) (treesit-available-p) (native-comp-available-p)) '
        '(kill-emacs 1))'
    )
    try:
        run([str(executable), '-Q', '--batch', '--eval', expression], env=env)
    except (subprocess.CalledProcessError, OSError) as failure:
        raise error(f'Emacs startup check failed for {executable}: {failure}') from failure


def build(home, system, jobs, env, dry_run, build_only, run, error, extra=(), source_path=None,
          *, install_base=None, stage=None):
    """Build a user installation or stage an installation with its final system prefix."""
    cache = home / '.cache/emacs-config/emacs-31'
    source = source_directory(home, source_path)
    revision = update_source(source, dry_run, run, error)
    env = dict(env)
    options = configure_options(system) + list(extra)
    if any(arg.startswith('--prefix') for arg in extra):
        raise error('Emacs install prefix is managed; do not override --prefix.')
    if system == 'Linux':
        env['CC'] = 'gcc-14'
    else:
        prefix = subprocess.run(['brew', '--prefix'], capture_output=True, text=True, check=True).stdout.strip()
        env['CC'] = 'clang'
        env['PATH'] = str(Path(prefix) / 'opt/texinfo/bin') + os.pathsep + env.get('PATH', '')
        env['PKG_CONFIG_PATH'] = ':'.join([prefix + '/lib/pkgconfig', prefix + '/opt/libxml2/lib/pkgconfig',
                                         prefix + '/opt/sqlite/lib/pkgconfig', env.get('PKG_CONFIG_PATH', '')])
        env['CPPFLAGS'] = (env.get('CPPFLAGS', '') + ' -I' + prefix + '/include -I' + prefix + '/opt/libgccjit/include').strip()
        env['LDFLAGS'] = (env.get('LDFLAGS', '') + ' -L' + prefix + '/lib -L' + prefix + '/opt/libgccjit/lib -Wl,-rpath,' + prefix + '/opt/libgccjit/lib').strip()
    profile = hashlib.sha256(json.dumps([options, {key: env.get(key) for key in
                             ('CC', 'CFLAGS', 'CPPFLAGS', 'LDFLAGS', 'PKG_CONFIG_PATH')}], sort_keys=True).encode()).hexdigest()[:12]
    identity = revision + '-' + profile
    directory = cache / 'build' / (identity if stage is None else identity + '-system')
    prefix = (install_base or home / '.local/opt/emacs-31') / identity
    links = [(prefix / 'bin' / name, home / '.local/bin' / name) for name in ('emacs', 'emacsclient')]
    if stage is not None:
        staged_prefix = stage / prefix.relative_to('/')
        if not dry_run and (stage.exists() or stage.is_symlink()):
            raise error(f'Choose a new Emacs staging directory: {stage}')
    else:
        staged_prefix = prefix
    marker = staged_prefix / '.emacs-config-complete.json'
    executable = staged_prefix / 'bin/emacs'
    client = staged_prefix / 'bin/emacsclient'
    if stage is None and not dry_run and marker.is_file():
        metadata = json.loads(marker.read_text())
        if metadata != {'revision': revision, 'profile': profile} or not executable.is_file() or not client.is_file():
            raise error('Incomplete or inconsistent managed Emacs installation: ' + str(prefix))
        if not build_only:
            verify_installation(executable, env, run, error)
        print('Emacs revision/profile already installed: ' + revision, flush=True)
        return links
    print('Emacs source checkout: ' + str(source), flush=True)
    print('Emacs source revision: ' + revision, flush=True)
    # Existing sources may already have in-tree configure/build outputs.  A
    # detached worktree avoids requiring destructive make distclean there.
    worktree = cache / 'worktrees' / revision
    if not dry_run:
        directory.mkdir(parents=True, exist_ok=True)
        worktree.parent.mkdir(parents=True, exist_ok=True)
    if not worktree.exists():
        run(['git', '-C', str(source), 'worktree', 'add', '--detach', str(worktree), revision], dry_run)
    elif not dry_run:
        if query(worktree, 'rev-parse', 'HEAD') != revision or query(worktree, 'status', '--porcelain', '--untracked-files=no'):
            raise error('Cached Emacs build worktree has unexpected changes: ' + str(worktree))
    run([str(worktree / 'autogen.sh')], dry_run, cwd=worktree, env=env)
    run([str(worktree / 'configure'), '--prefix=' + str(prefix), *options], dry_run, cwd=directory, env=env)
    run(['make', '-j', str(jobs), 'bootstrap'], dry_run, cwd=directory, env=env)
    if build_only:
        return []
    if stage is not None:
        if dry_run:
            run(['make', 'install', 'DESTDIR=' + str(stage)], True, cwd=directory, env=env)
            return []
        stage.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix='.emacs-stage-', dir=stage.parent) as temp:
            staging = Path(temp) / 'payload'
            run(['make', 'install', 'DESTDIR=' + str(staging)], cwd=directory, env=env)
            installed = staging / prefix.relative_to('/')
            if not all((installed / 'bin' / name).is_file() for name in ('emacs', 'emacsclient')):
                raise error('Staged installation did not produce both emacs and emacsclient.')
            (installed / marker.name).write_text(json.dumps({'revision': revision, 'profile': profile,
                                                            'prefix': str(prefix)}) + '\n')
            if stage.exists() or stage.is_symlink():
                raise error(f'Emacs staging directory appeared during build: {stage}')
            staging.rename(stage)
        print(f'Staged Emacs at {stage}', flush=True)
        return []
    run(['make', 'install'], dry_run, cwd=directory, env=env)
    if not dry_run:
        if not executable.is_file() or not client.is_file():
            raise error('Emacs installation did not produce both emacs and emacsclient.')
        verify_installation(executable, env, run, error)
        temporary = marker.with_suffix('.tmp')
        temporary.write_text(json.dumps({'revision': revision, 'profile': profile}) + '\n')
        temporary.replace(marker)
    return links
