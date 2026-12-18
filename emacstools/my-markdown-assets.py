#!/usr/bin/env python3
"""Install/verify the private offline Markdown browser runtime on demand."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import threading

PACKAGES = {
    'mermaid': '12.3.0', '@d2lang/d2': '0.4.0', 'katex': '0.16.25',
    'highlight.js': '11.11.1', 'esbuild-wasm': '0.25.12',
}
LIVEDOWN_VERSION = '2.1.1'
BUILDER = Path(__file__).with_name('my-markdown-build.cjs')
FILES = ('runtime.js', 'math.css', 'package-lock.json', 'licenses.txt')
NPM_TIMEOUT_SECONDS = 300


def npm_command(node):
    npm = Path(node).resolve().with_name('npm')
    if not npm.exists():
        located = shutil.which('npm')
        if not located:
            raise RuntimeError('npm is required for Markdown setup')
        npm = Path(located)
    env = {**os.environ, 'PATH': str(Path(node).resolve().parent) + os.pathsep + os.environ.get('PATH', '')}
    return [node, str(npm.resolve()), 'install', '--ignore-scripts', '--no-audit',
            '--no-fund', '--no-progress', '--prefer-offline', '--loglevel=info',
            '--fetch-retries=1', '--fetch-retry-mintimeout=1000',
            '--fetch-retry-maxtimeout=3000', '--fetch-timeout=30000'], env


def run_npm(stage, node, purpose):
    """Show npm activity and a heartbeat while bounding a stalled download."""
    command, env = npm_command(node)
    print(f'{purpose}: Node {node}; npm {command[1]}', flush=True)
    print('npm request and package logs follow; cached packages are preferred.', flush=True)
    finished = threading.Event()

    def heartbeat():
        elapsed = 0
        while not finished.wait(10):
            elapsed += 10
            print(f'{purpose}: npm is still running ({elapsed}s elapsed)…', flush=True)

    watcher = threading.Thread(target=heartbeat, daemon=True)
    watcher.start()
    try:
        subprocess.run(command, cwd=stage, env=env, check=True,
                       timeout=NPM_TIMEOUT_SECONDS)
    except subprocess.TimeoutExpired as error:
        raise RuntimeError(
            f'{purpose}: npm exceeded {NPM_TIMEOUT_SECONDS}s; check the registry, '
            'DNS, proxy, and the npm lines above') from error
    finally:
        finished.set()
        watcher.join()


def livedown_status(cache):
    """Return the cached CLI path only for the pinned, complete installation."""
    try:
        root = cache / 'livedown'
        info = json.loads((root / 'current.json').read_text())
        key = info['key']
        if info['version'] != LIVEDOWN_VERSION or len(key) != 64 or any(c not in '0123456789abcdef' for c in key):
            return None
        stage = root / 'store' / key
        if digest(stage / 'package-lock.json') != info['lock_sha256']:
            return None
        pkg = stage / 'node_modules' / 'livedown' / 'package.json'
        if json.loads(pkg.read_text())['version'] != LIVEDOWN_VERSION:
            return None
        cli = stage / 'node_modules' / 'livedown' / 'bin' / 'livedown'
        return str(cli) if os.access(cli, os.X_OK) else None
    except (OSError, ValueError, KeyError, TypeError):
        return None


def install_livedown(cache, node):
    """Install the pinned CLI in a separate atomic cache generation."""
    if ready := livedown_status(cache):
        return ready
    root = cache / 'livedown'
    root.mkdir(parents=True, exist_ok=True)
    with (root / 'install.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise RuntimeError('Another Livedown installation is already running') from error
        if ready := livedown_status(cache):
            return ready
        with tempfile.TemporaryDirectory(prefix='.install-', dir=root) as temporary:
            stage = Path(temporary)
            (stage / 'package.json').write_text(json.dumps({
                'name': 'emacs-markdown-livedown', 'version': '1.0.0',
                'private': True, 'dependencies': {'livedown': LIVEDOWN_VERSION},
            }))
            print(f'Downloading Livedown {LIVEDOWN_VERSION} (npm lifecycle scripts disabled)…', flush=True)
            run_npm(stage, node, 'Livedown download')
            pkg = stage / 'node_modules' / 'livedown' / 'package.json'
            cli = stage / 'node_modules' / 'livedown' / 'bin' / 'livedown'
            if json.loads(pkg.read_text())['version'] != LIVEDOWN_VERSION or not os.access(cli, os.X_OK):
                raise RuntimeError('Livedown installation is incomplete')
            lock_sha = digest(stage / 'package-lock.json')
            key = hashlib.sha256((LIVEDOWN_VERSION + lock_sha).encode()).hexdigest()
            destination = root / 'store' / key
            destination.parent.mkdir(exist_ok=True)
            # Keep damaged or previously used generations intact.  Publish a
            # fresh path instead of replacing files under a running preview.
            while destination.exists():
                key = hashlib.sha256((key + os.urandom(8).hex()).encode()).hexdigest()
                destination = root / 'store' / key
            os.replace(stage, destination)
            pointer = root / f'.current-{os.getpid()}.json'
            pointer.write_text(json.dumps({'version': LIVEDOWN_VERSION, 'key': key,
                                           'lock_sha256': lock_sha}, indent=2) + '\n')
            os.replace(pointer, root / 'current.json')
        ready = livedown_status(cache)
        if not ready:
            raise RuntimeError('Livedown cache verification failed')
        return ready


def digest(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def specification():
    content = json.dumps(PACKAGES, sort_keys=True).encode() + BUILDER.read_bytes()
    return hashlib.sha256(content).hexdigest()


def status(cache):
    """Read and validate a committed generation, without creating any files."""
    try:
        info = json.loads((cache / 'current.json').read_text())
        if info['specification'] != specification():
            return None
        key = info['key']
        if len(key) != 64 or any(c not in '0123456789abcdef' for c in key):
            return None
        directory = cache / 'store' / key
        if set(info['sha256']) != set(FILES):
            return None
        if any(digest(directory / name) != info['sha256'][name] for name in FILES):
            return None
        return {**info, 'directory': str(directory), 'store': str(cache / 'store')}
    except (OSError, ValueError, KeyError, TypeError):
        return None


def build(stage, node):
    _, env = npm_command(node)
    (stage / 'package.json').write_text(json.dumps({
        'name': 'emacs-markdown-runtime', 'version': '1.0.0',
        'private': True, 'dependencies': PACKAGES,
    }))
    print('Downloading pinned Markdown renderers (npm lifecycle scripts disabled)…', flush=True)
    run_npm(stage, node, 'Renderer download')
    print('Building the offline runtime and embedding math fonts…', flush=True)
    subprocess.run([node, str(BUILDER), str(stage)], env=env, check=True)


def install(cache, node, force=False, builder=build):
    """Build away from active files, then atomically publish a verified pointer."""
    if not force and (ready := status(cache)):
        return ready
    cache.mkdir(parents=True, exist_ok=True)
    with (cache / 'install.lock').open('a') as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise RuntimeError('Another Markdown asset installation is already running') from error
        if not force and (ready := status(cache)):
            return ready
        with tempfile.TemporaryDirectory(prefix='.install-', dir=cache) as temporary:
            stage = Path(temporary)
            builder(stage, node)
            output = stage / 'output'
            hashes = {name: digest(output / name) for name in FILES}
            info = {'specification': specification(), 'packages': PACKAGES, 'sha256': hashes}
            key = hashlib.sha256(json.dumps(info, sort_keys=True).encode()).hexdigest()
            info['key'] = key
            destination = cache / 'store' / key
            destination.parent.mkdir(exist_ok=True)
            if destination.exists():
                # Identical builds share a generation; repair damaged copies
                # atomically, retaining paths used by already-open previews.
                for name in FILES:
                    if not (destination / name).exists() or digest(destination / name) != hashes[name]:
                        os.replace(output / name, destination / name)
            else:
                os.replace(output, destination)
            pointer = stage / 'current.json'
            pointer.write_text(json.dumps(info, indent=2) + '\n')
            os.replace(pointer, cache / 'current.json')
        ready = status(cache)
        if not ready:
            raise RuntimeError('Renderer cache verification failed')
        return ready


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['status', 'install', 'livedown-status'])
    parser.add_argument('--cache', type=Path, default=Path(os.environ.get('XDG_CACHE_HOME', Path.home() / '.cache')) / 'emacs-markdown-preview')
    parser.add_argument('--node', default=shutil.which('node'))
    parser.add_argument('--force', action='store_true')
    parser.add_argument('--ensure-livedown', action='store_true')
    args = parser.parse_args()
    try:
        if args.action == 'livedown-status':
            ready = livedown_status(args.cache)
        elif args.action == 'status':
            ready = status(args.cache)
        else:
            if not args.node:
                raise RuntimeError('Node.js and npm are required for initial setup')
            if args.ensure_livedown:
                install_livedown(args.cache, args.node)
            ready = install(args.cache, args.node, args.force)
        if ready:
            print(json.dumps(ready))
            return 0
        return 1
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f'Markdown assets: {error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
