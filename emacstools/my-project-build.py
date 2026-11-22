#!/usr/bin/env python3
"""Run a reviewed project command in its image/mount-matched Docker container."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import posixpath
import re
import shlex
import sys
import time

# Reuse exactly the same image/mount selection rules as the Eglot launcher.
spec = importlib.util.spec_from_file_location(
    'my_docker_clangd', Path(__file__).resolve().with_name('my-docker-clangd.py'))
docker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(docker)


def environment_arguments(names):
    """Pass names only: Docker reads values from this process's environment."""
    return [part for name in names for part in ('--env', name)]


def forwarded_environment(mappings, source=None):
    """Resolve TARGET=SOURCE mappings, using the first available source per target."""
    source = os.environ if source is None else source
    result = {}
    for mapping in mappings:
        if not re.fullmatch(r'[A-Za-z_][A-Za-z0-9_]*=[A-Za-z_][A-Za-z0-9_]*', mapping):
            raise ValueError('Environment mappings must be TARGET_NAME=SOURCE_NAME, not values')
        target, origin = mapping.split('=')
        if target not in result and source.get(origin):
            result[target] = source[origin]
    return result


def command(container, container_root, directory, shell_command, environment=()):
    root = posixpath.normpath(container_root)
    work = posixpath.normpath(posixpath.join(root, directory))
    if not root.startswith('/') or posixpath.isabs(directory) or not (
            work == root or work.startswith(root.rstrip('/') + '/')):
        raise ValueError('Task directory must be relative and stay inside the project mount')
    return ['docker', 'exec', *environment_arguments(environment), '--workdir', work, container,
            'sh', '-c', shell_command]



def managed_name(image, host_root, container_root):
    """A stable name makes repeated/concurrent starts reuse the same container."""
    identity = '\0'.join((image, str(host_root), container_root, str(os.getuid())))
    return 'emacs-build-' + hashlib.sha256(identity.encode()).hexdigest()[:20]


def start_command(name, image, host_root, container_root, environment=()):
    """Create an unprivileged persistent build environment, without pulling."""
    if ',' in str(host_root) or ',' in container_root:
        raise ValueError('Automatic startup cannot use commas in bind-mount paths')
    return ['run', '--detach', '--pull=never', '--name', name,
            '--label', 'emacs.project-build=1',
            '--user', f'{os.getuid()}:{os.getgid()}',
            '--mount', f'type=bind,source={host_root},target={container_root}',
            '--mount', 'type=bind,source=/etc/passwd,target=/etc/passwd,readonly',
            '--env', 'HOME=/tmp', '--workdir', container_root,
            *environment_arguments(environment),
            '--entrypoint', '/bin/sh', image, '-c',
            "trap 'exit 0' TERM INT; while :; do sleep 3600 & wait $!; done"]


def matching_containers(image, host_root, container_root):
    """Return public metadata only, never Docker environment/config secrets."""
    rows = docker.docker_output(['ps', '--all', '--no-trunc', '--filter',
                                 f'ancestor={image}', '--format', '{{.ID}}\t{{.Names}}'])
    names = dict(line.split('\t', 1) for line in rows.splitlines() if line.strip())
    result = []
    preferred = docker.preferred_container(image, host_root, container_root)
    for record in docker.inspect_records(list(names)) if names else []:
        try:
            docker.select_container([{**record, 'Running': True}], image, host_root, container_root)
        except docker.NoMatchingContainerError:
            continue
        result.append({'id': record['Id'], 'name': names.get(record['Id'], record['Id']),
                       'running': record['Running'], 'selected': record['Id'] == preferred})
    return result


def selected_container(identifier, image, host_root, container_root, auto_start=False, restart=False):
    """Validate the pinned container before using or explicitly restarting it."""
    records = docker.inspect_records([identifier])
    selected = docker.select_container([{**r, 'Running': True} for r in records],
                                       image, host_root, container_root)
    if restart:
        docker.docker_output(['restart', '--time', '5', selected])
    elif not records[0]['Running']:
        if not auto_start:
            raise docker.LauncherError('Selected container is stopped; enable auto-start or choose another')
        docker.docker_output(['start', selected])
    # Reinspect instead of rediscovering: other duplicate containers may remain.
    return docker.select_container(docker.inspect_records([selected]), image, host_root, container_root)


def ensure_container(image, host_root, container_root, auto_start=False, environment=()):
    """Reuse a match; optionally create/restart only our deterministic container."""
    try:
        return docker.discover(image, host_root, container_root)
    except docker.NoMatchingContainerError:
        if not auto_start:
            raise
    # Permission, daemon and ambiguous-match errors never reach startup here.
    name = managed_name(image, host_root, container_root)
    identifiers = docker.docker_output(
        ['ps', '--all', '--filter', f'name=^/{name}$', '--format', '{{.ID}}']).split()
    if identifiers:
        records = docker.inspect_records(identifiers)
        # Validate image + mount even for a stopped container with this name.
        # Never start an unrelated container that happens to occupy the name.
        docker.select_container([{**record, 'Running': True} for record in records],
                                image, host_root, container_root)
        print(f'Restarting build container: {name}', flush=True)
        operation = ['start', name]
    else:
        print(f'Starting build container: {name}', flush=True)
        operation = start_command(name, image, host_root, container_root, environment)
    startup_error = None
    try:
        docker.docker_output(operation)
    except docker.LauncherError as error:
        # Docker's unique name arbitrates concurrent starts.  The winner may
        # still be between create and start, so allow its startup to settle.
        startup_error = error
    for attempt in range(10):
        try:
            return docker.discover(image, host_root, container_root)
        except docker.NoMatchingContainerError:
            if attempt == 9:
                if startup_error is not None:
                    raise startup_error
                raise docker.LauncherError(
                    f'Build container {name} did not remain running. Inspect it with docker logs {name}.')
            time.sleep(0.1)



def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--image', required=True)
    parser.add_argument('--host-root', required=True, type=Path)
    parser.add_argument('--container-root', required=True)
    parser.add_argument('--directory', default='.')
    parser.add_argument('--command')
    parser.add_argument('--container', help='validated container ID to reuse, including rebuilds')
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument('--list-containers', action='store_true', help='list matching metadata as JSON')
    modes.add_argument('--remember-container', action='store_true', help='save validated shared build/Eglot selection; no build')
    modes.add_argument('--restart-container', action='store_true', help='restart selected container once; no build')
    parser.add_argument('--print-command', action='store_true')
    startup = parser.add_mutually_exclusive_group()
    startup.add_argument('--auto-start', action='store_true', default=True,
                         help='start a background container if no match exists (default)')
    startup.add_argument('--no-auto-start', action='store_false', dest='auto_start',
                         help='require an already-running matching container')
    parser.add_argument('--env-map', action='append', default=[], metavar='TARGET=SOURCE',
                        help='forward a named host environment variable; repeat for fallback sources')
    args = parser.parse_args(argv)
    root = args.host_root.expanduser().resolve()
    if not root.is_dir():
        parser.error('--host-root must be an existing directory')
    mount = posixpath.normpath(args.container_root)
    if not mount.startswith('/'):
        parser.error('--container-root must be absolute')
    if args.list_containers:
        print(json.dumps(matching_containers(args.image, root, mount)))
        return
    if args.remember_container:
        if not args.container or args.print_command:
            parser.error('--remember-container requires --container and cannot preview')
        identifier = selected_container(args.container, args.image, root, mount)
        docker.remember_container(identifier, args.image, root, mount)
        print(json.dumps({'id': identifier}))
        return
    if args.restart_container:
        if not args.container or args.print_command:
            parser.error('--restart-container requires --container and cannot preview')
        identifier = selected_container(args.container, args.image, root, mount, restart=True)
        print(json.dumps({'id': identifier}))
        return
    if not args.command:
        parser.error('--command is required for builds')
    # Validate before discovery, then select by exact image + checkout bind mount.
    command('', args.container_root, args.directory, args.command)
    forwarded = forwarded_environment(args.env_map)
    os.environ.update(forwarded)
    if args.container:
        container = selected_container(args.container, args.image, root, mount,
                                       auto_start=args.auto_start and not args.print_command)
    else:
        container = ensure_container(args.image, root, mount,
                                     auto_start=args.auto_start and not args.print_command,
                                     environment=tuple(forwarded))
    execute = command(container, args.container_root, args.directory, args.command, forwarded)
    if args.print_command:
        print(shlex.join(execute))
        return
    print(f'Build container: {container} ({args.image})', flush=True)
    # No TTY or interactive stdin: ordinary compilation output, including failures.
    os.execvp(execute[0], execute)


if __name__ == '__main__':
    try:
        main()
    except (docker.LauncherError, OSError, ValueError) as error:
        print(f'project-build: {error}', file=sys.stderr)
        sys.exit(1)
