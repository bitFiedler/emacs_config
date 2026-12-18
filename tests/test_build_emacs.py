"""Emacs source orchestration; no network, package install or compiler is run."""
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('build_native_emacs_test', Path(__file__).resolve().parents[1] / 'build-native.py')
native = importlib.util.module_from_spec(spec)
spec.loader.exec_module(native)
build = native.emacs_builder
Error = native.installer.InstallError


class SourceTests(unittest.TestCase):
    def test_external_checkout_discovery(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            self.assertEqual(build.source_directory(home), home / 'sourcen/emacs')
            (home / 'src/emacs').mkdir(parents=True)
            self.assertEqual(build.source_directory(home), home / 'src/emacs')
            (home / 'sourcen/emacs').mkdir(parents=True)
            self.assertEqual(build.source_directory(home), home / 'sourcen/emacs')
            self.assertEqual(build.source_directory(home, home / 'custom'), home / 'custom')

    def test_clone_branch_and_url_dry_run_never_writes(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / 'new/emacs'
            with patch.object(build, 'query') as query, patch.object(native, 'run') as run:
                self.assertEqual(build.update_source(source, True, run, Error), '<latest-emacs-31-commit>')
                query.assert_not_called()
                self.assertEqual(run.call_args.args[0], ['git', 'clone', '--depth', '1', '--single-branch', '--branch', 'emacs-31', build.URL, str(source)])
            self.assertFalse(source.parent.exists())

    def source_fixture(self, directory):
        source = Path(directory) / 'emacs'
        (source / '.git').mkdir(parents=True)
        return source

    def test_update_preserves_untracked_prepare_script(self):
        with tempfile.TemporaryDirectory() as directory:
            source = self.source_fixture(directory)
            script = source / 'prepare.sh'
            script.write_text('my compiler flags')
            def query(_, *args):
                if args[0] == 'remote': return build.URL
                if args[0] == 'branch': return 'emacs-31'
                if args[0] == 'status':
                    self.assertIn('--untracked-files=no', args)
                    return ''
                return 'abc123'
            with patch.object(build, 'query', side_effect=query), \
                 patch.object(build.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0)), \
                 patch.object(native, 'run') as run:
                self.assertEqual(build.update_source(source, False, run, Error), 'abc123')
                self.assertEqual(run.call_args_list[0].args[0][-3:], ['fetch', 'origin', 'emacs-31'])
                self.assertEqual(run.call_args_list[1].args[0][-3:], ['merge', '--ff-only', 'FETCH_HEAD'])
            self.assertEqual(script.read_text(), 'my compiler flags')

    def test_foreign_dirty_wrong_branch_are_rejected(self):
        for remote, branch, status in [('https://example.com/other.git', 'emacs-31', ''),
                                        (build.URL, 'master', ''), (build.URL, 'emacs-31', ' M src/emacs.c')]:
            with tempfile.TemporaryDirectory() as directory:
                source = self.source_fixture(directory)
                def query(_, *args):
                    return {'remote': remote, 'branch': branch, 'status': status}[args[0]]
                with patch.object(build, 'query', side_effect=query), patch.object(native, 'run') as run:
                    with self.assertRaises(Error): build.update_source(source, False, run, Error)
                    run.assert_not_called()

    def test_diverged_history_not_reset(self):
        with tempfile.TemporaryDirectory() as directory:
            source = self.source_fixture(directory)
            def query(_, *args):
                return {'remote': build.URL, 'branch': 'emacs-31', 'status': ''}[args[0]]
            with patch.object(build, 'query', side_effect=query), \
                 patch.object(build.subprocess, 'run', return_value=subprocess.CompletedProcess([], 1)), \
                 patch.object(native, 'run') as run:
                with self.assertRaises(Error): build.update_source(source, False, run, Error)
                self.assertEqual(run.call_count, 1)  # fetch only, never merge/reset

    def test_transient_clone_retries_owned_partial_directory(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / 'emacs'
            attempts = 0
            def run(command, **kwargs):
                nonlocal attempts
                attempts += 1
                staging = Path(command[-1])
                staging.mkdir()
                if attempts == 1:
                    (staging / 'partial').write_text('interrupted')
                    raise subprocess.CalledProcessError(128, command, stderr='RPC failed; HTTP 500 curl 22')
                (staging / 'complete').write_text('cloned')
                return subprocess.CompletedProcess(command, 0, '', '')
            with patch.object(build.time, 'sleep'):
                build.clone_source(source, False, run, Error)
            self.assertEqual(attempts, 2)
            self.assertTrue((source / 'complete').is_file())
            self.assertFalse((source / 'partial').exists())
            self.assertEqual(list(Path(directory).iterdir()), [source])

    def test_persistent_server_error_stops_after_three_and_leaves_no_source(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / 'emacs'
            with patch.object(build.time, 'sleep'), \
                 patch.object(native, 'run', side_effect=subprocess.CalledProcessError(128, 'git', stderr='The requested URL returned error: 500')) as run:
                with self.assertRaisesRegex(Error, 'after 3 attempts'):
                    build.clone_source(source, False, run, Error)
                self.assertEqual(run.call_count, 3)
            self.assertFalse(source.exists())
            self.assertEqual(list(Path(directory).iterdir()), [])

    def test_authentication_error_is_not_retried(self):
        with patch.object(native, 'run', side_effect=subprocess.CalledProcessError(128, 'git', stderr='Authentication failed')) as run, \
             patch.object(build.time, 'sleep') as sleep:
            with self.assertRaises(Error):
                build.network_operation(['git', 'fetch'], False, run, Error)
            self.assertEqual(run.call_count, 1)
            sleep.assert_not_called()

    def test_clone_never_replaces_destination_created_concurrently(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / 'emacs'
            def run(command, **kwargs):
                Path(command[-1]).mkdir()
                source.mkdir()
                (source / 'mine').write_text('keep')
                return subprocess.CompletedProcess(command, 0, '', '')
            with self.assertRaisesRegex(Error, 'preserving'):
                build.clone_source(source, False, run, Error)
            self.assertEqual((source / 'mine').read_text(), 'keep')


class BuildTests(unittest.TestCase):
    def test_linux_profile_matches_prepare_sh(self):
        options = build.configure_options('Linux')
        for option in ('--disable-gc-mark-trace', '--with-pgtk', '--with-xwidgets',
                       '--with-mailutils', '--with-tree-sitter', '--with-imagemagick',
                       '--with-native-compilation', '--with-modules', '--with-sqlite3'):
            self.assertIn(option, options)
        self.assertIn('gcc-14', build.APT_PACKAGES)
        self.assertIn('libgccjit-14-dev', build.APT_PACKAGES)

    def test_build_only_uses_detached_worktree_and_no_install(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            with patch.object(build, 'update_source', return_value='abc123'), patch.object(native, 'run') as run:
                self.assertEqual(build.build(home, 'Linux', 3, {'PATH': '/bin'}, False, True, run, Error), [])
                commands = [call.args[0] for call in run.call_args_list]
                self.assertIn('worktree', commands[0])
                self.assertIn('--detach', commands[0])
                self.assertEqual(commands[-1], ['make', '-j', '3', 'bootstrap'])
                self.assertFalse(any(command == ['make', 'install'] for command in commands))
                configure = run.call_args_list[2]
                self.assertEqual(configure.kwargs['env']['CC'], 'gcc-14')
                self.assertNotEqual(configure.kwargs['cwd'], home / 'sourcen/emacs')

    def test_completed_revision_installed_once_and_user_local(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            calls = []
            prefix = None
            def run(command, dry_run=False, **kwargs):
                nonlocal prefix
                calls.append(command)
                if any(arg.startswith('--prefix=') for arg in command):
                    prefix = Path(next(arg.split('=', 1)[1] for arg in command if arg.startswith('--prefix=')))
                if command == ['make', 'install']:
                    (prefix / 'bin').mkdir(parents=True)
                    for name in ('emacs', 'emacsclient'):
                        (prefix / 'bin' / name).write_text('built binary')
            with patch.object(build, 'update_source', return_value='abc123'):
                links = build.build(home, 'Linux', 2, {}, False, False, run, Error)
                self.assertEqual(links[0][1], home / '.local/bin/emacs')
                marker = prefix / '.emacs-config-complete.json'
                metadata = marker.read_text()
                self.assertEqual(json.loads(metadata)['revision'], 'abc123')
                startup = calls[-1]
                self.assertEqual(startup[:4], [str(links[0][0]), '-Q', '--batch', '--eval'])
                calls.clear()
                self.assertEqual(build.build(home, 'Linux', 2, {}, False, False, run, Error), links)
                self.assertEqual(calls, [startup])

                failure = subprocess.CalledProcessError(1, startup)
                with patch.object(native, 'run', side_effect=failure) as failed_run:
                    with self.assertRaisesRegex(Error, 'Emacs startup check failed'):
                        build.build(home, 'Linux', 2, {}, False, False, failed_run, Error)
                    failed_run.assert_called_once_with(startup, env={'CC': 'gcc-14'})
                self.assertEqual(marker.read_text(), metadata)

    def test_dry_run_does_not_create_cache_or_prefix(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            with patch.object(native, 'run') as run:
                links = build.build(home, 'Linux', 2, {}, True, False, run, Error)
            self.assertEqual(list(home.iterdir()), [])
            self.assertEqual(links[0][1], home / '.local/bin/emacs')
            self.assertTrue(all(call.args[1] for call in run.call_args_list))

    def test_system_build_uses_final_prefix_and_stages_installation(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            stage = home / 'emacs-stage'
            revision = 'a' * 40
            prefix = None

            def run(command, dry_run=False, **kwargs):
                nonlocal prefix
                for arg in command:
                    if arg.startswith('--prefix='):
                        prefix = Path(arg.split('=', 1)[1])
                    if arg.startswith('DESTDIR='):
                        output = Path(arg.split('=', 1)[1]) / prefix.relative_to('/')
                        (output / 'bin').mkdir(parents=True)
                        for name in ('emacs', 'emacsclient'):
                            executable = output / 'bin' / name
                            executable.write_text('built binary')
                            executable.chmod(0o755)

            with patch.object(build, 'update_source', return_value=revision):
                self.assertEqual(build.build(
                    home, 'Linux', 2, {}, False, False, run, Error,
                    install_base=native.installer.SYSTEM_EMACS_BASE, stage=stage), [])
            staged, destination, metadata = native.installer.staged_emacs_prefix(stage)
            self.assertEqual(destination, prefix)
            self.assertEqual(metadata['revision'], revision)
            self.assertTrue((staged / 'bin/emacs').is_file())
            self.assertFalse((home / '.local').exists())

    def test_emacs_links_use_existing_recovery_journal(self):
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            repo = home / 'repo'; repo.mkdir()
            binary = repo / 'booster'; binary.write_text('booster'); binary.chmod(0o755)
            emacs = repo / 'emacs'; emacs.write_text('new Emacs')
            target = home / '.local/bin/emacs'; target.parent.mkdir(parents=True); target.write_text('old Emacs')
            plan = native.deployment(repo, home, binary, [(emacs, target)])
            session = native.installer.install(repo, home, backup=True, plan=plan)
            self.assertTrue(target.is_symlink())
            native.installer.restore(home, session)
            self.assertEqual(target.read_text(), 'old Emacs')

    def test_macos_uses_cocoa_without_linux_flags(self):
        options = build.configure_options('Darwin')
        self.assertIn('--with-ns', options)
        self.assertIn('--disable-ns-self-contained', options)
        self.assertNotIn('--with-pgtk', options)


if __name__ == '__main__':
    unittest.main()
