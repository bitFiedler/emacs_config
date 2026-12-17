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

PACKAGES = {
    'mermaid': '12.3.0', '@d2lang/d2': '0.4.0', 'katex': '0.16.25',
    'highlight.js': '11.11.1', 'esbuild-wasm': '0.25.12',
}
BUILDER = Path(__file__).with_name('my-markdown-build.cjs')
FILES = ('runtime.js', 'math.css', 'package-lock.json', 'licenses.txt')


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
    npm = Path(node).resolve().with_name('npm')
    if not npm.exists():
        located = shutil.which('npm')
        if not located:
            raise RuntimeError('npm is required for the initial renderer download')
        npm = Path(located)
    env = {**os.environ, 'PATH': str(Path(node).resolve().parent) + os.pathsep + os.environ.get('PATH', '')}
    (stage / 'package.json').write_text(json.dumps({
        'name': 'emacs-markdown-runtime', 'version': '1.0.0',
        'private': True, 'dependencies': PACKAGES,
    }))
    print('Downloading pinned Markdown renderers (npm lifecycle scripts disabled)…', flush=True)
    subprocess.run([node, str(npm.resolve()), 'install', '--ignore-scripts', '--no-audit',
                    '--no-fund', '--no-progress'], cwd=stage, env=env, check=True)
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
    parser.add_argument('action', choices=['status', 'install'])
    parser.add_argument('--cache', type=Path, default=Path(os.environ.get('XDG_CACHE_HOME', Path.home() / '.cache')) / 'emacs-markdown-preview')
    parser.add_argument('--node', default=shutil.which('node'))
    parser.add_argument('--force', action='store_true')
    args = parser.parse_args()
    try:
        if args.action == 'status':
            ready = status(args.cache)
        else:
            if not args.node:
                raise RuntimeError('Node.js and npm are required for initial setup')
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
