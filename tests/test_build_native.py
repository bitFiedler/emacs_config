"""Native-build orchestration checks; no compiler, network or live home needed."""
import importlib.util
from pathlib import Path
import tempfile
import subprocess
import os
from unittest.mock import patch
import unittest

spec = importlib.util.spec_from_file_location('build_native', Path(__file__).resolve().parents[1] / 'build-native.py')
build = importlib.util.module_from_spec(spec)
spec.loader.exec_module(build)


class NativeTests(unittest.TestCase):
    def test_commands_pin_lockfile_and_handle_spaces(self):
        commands = build.commands(Path('/tmp/repo with spaces'), 3, ['-DUSE_SYSTEM_LIBVTERM=OFF'])
        self.assertIn('-DUSE_SYSTEM_LIBVTERM=OFF', commands[0])
        self.assertIn('--locked', commands[2])
        self.assertIn('/tmp/repo with spaces/emacstools/emacs-lsp-booster/target', commands[2])
        self.assertEqual(commands[1][-1], '3')

    def test_native_binary_install_is_repeatable_and_recoverable(self):
        with tempfile.TemporaryDirectory() as root:
            repo = Path(root) / 'repo'
            home = Path(root) / 'home'
            repo.mkdir()
            home.mkdir()
            binary = repo / 'booster'
            binary.write_bytes(b'new executable')
            binary.chmod(0o755)
            target = home / '.local/bin/emacs-lsp-booster'
            target.parent.mkdir(parents=True)
            target.write_bytes(b'old executable')
            identifier = build.installer.install(repo, home, backup=True, plan=build.deployment(repo, home, binary))
            self.assertEqual(target.read_bytes(), binary.read_bytes())
            self.assertEqual(target.stat().st_mode & 0o777, 0o755)
            self.assertEqual(build.deployment(repo, home, binary), [])
            target.chmod(0o644)
            self.assertEqual(len(build.deployment(repo, home, binary)), 1)
            target.chmod(0o755)
            build.installer.restore(home, identifier)
            self.assertEqual(target.read_bytes(), b'old executable')


class SetupTests(unittest.TestCase):
    def test_apt_only_installs_missing_packages(self):
        installed = ''.join(name + '\tinstalled\n' for name in build.APT_PACKAGES if name != 'cmake')
        with patch.object(build.shutil, 'which', return_value='/usr/bin/tool'), \
             patch.object(build.subprocess, 'run', return_value=subprocess.CompletedProcess([], 1, installed, '')):
            self.assertEqual(build.missing_packages('Linux', with_emacs=False), ['cmake'])
        with patch.object(build, 'missing_packages', return_value=['cmake']), \
             patch.object(build.os, 'geteuid', return_value=1000), \
             patch.object(build.shutil, 'which', return_value='/usr/bin/sudo'), \
             patch.object(build, 'run') as run:
            build.prepare_dependencies('Linux')
            self.assertEqual(run.call_args_list[0].args[0], ['sudo', 'apt-get', 'update'])
            self.assertEqual(run.call_args_list[1].args[0], ['sudo', 'apt-get', 'install', '-y', 'cmake'])

    def test_brew_pkgconf_alias_and_missing_formula(self):
        installed = '\n'.join(name + ' 1.0' for name in build.BREW_PACKAGES if name not in ('cmake', 'pkg-config')) + '\npkgconf 2.0\n'
        with patch.object(build.shutil, 'which', return_value='/opt/homebrew/bin/brew'), \
             patch.object(build.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, installed, '')):
            self.assertEqual(build.missing_packages('Darwin', with_emacs=False), ['cmake'])

    def test_existing_cargo_does_not_download_or_update(self):
        with patch.object(build.shutil, 'which', return_value='/tools/cargo'), \
             patch.object(build.subprocess, 'run', return_value=subprocess.CompletedProcess([], 0, 'cargo 1.0', '')) as run:
            env = build.prepare_rust()
            self.assertIn('PATH', env)
            self.assertEqual(run.call_count, 1)
            self.assertEqual(run.call_args.args[0], ['/tools/cargo', '--version'])

    def test_missing_cargo_bootstraps_rustup_then_stable(self):
        ready = False
        calls = []
        def which(name, **kwargs):
            if name == 'curl':
                return '/usr/bin/curl'
            return '/rust/bin/' + name if ready else None
        def execute(command, **kwargs):
            nonlocal ready
            calls.append(command)
            if command[0] == 'sh':
                ready = True
            return subprocess.CompletedProcess(command, 0, 'cargo 1.0', '')
        with patch.object(build.shutil, 'which', side_effect=which), \
             patch.object(build.subprocess, 'run', side_effect=execute):
            env = build.prepare_rust(system='Darwin')
        self.assertEqual(calls[0][:5], ['curl', '--proto', '=https', '--tlsv1.2', '-sSf'])
        self.assertIn('https://sh.rustup.rs', calls[0])
        self.assertIn('--no-modify-path', calls[1])
        self.assertEqual(calls[2], ['/rust/bin/rustup', 'update', 'stable'])
        self.assertEqual(env['RUSTUP_TOOLCHAIN'], 'stable')

    def test_failed_download_never_executes_installer(self):
        with patch.object(build.shutil, 'which', side_effect=lambda name, **_: '/usr/bin/curl' if name == 'curl' else None), \
             patch.object(build.subprocess, 'run', side_effect=subprocess.CalledProcessError(22, ['curl'])) as run:
            with self.assertRaises(subprocess.CalledProcessError):
                build.prepare_rust(system='Darwin')
            self.assertEqual(run.call_count, 1)

    def test_dry_run_bootstrap_has_no_download(self):
        with patch.object(build.shutil, 'which', return_value=None), \
             patch.object(build.subprocess, 'run') as run:
            env = build.prepare_rust(dry_run=True, system='Darwin')
            run.assert_not_called()
            self.assertEqual(env['RUSTUP_TOOLCHAIN'], 'stable')

    def test_linux_missing_rustup_uses_apt_not_curl(self):
        ready = False
        calls = []
        def which(name, **kwargs):
            if name in ('apt-get', 'sudo'):
                return '/usr/bin/' + name
            return '/usr/bin/' + name if ready else None
        def execute(command, **kwargs):
            nonlocal ready
            calls.append(command)
            if 'install' in command:
                ready = True
            return subprocess.CompletedProcess(command, 0, 'cargo 1.0', '')
        with patch.object(build.shutil, 'which', side_effect=which), \
             patch.object(build.os, 'geteuid', return_value=1000), \
             patch.object(build.subprocess, 'run', side_effect=execute):
            env = build.prepare_rust(system='Linux')
        self.assertEqual(calls[0], ['sudo', 'apt-get', 'update'])
        self.assertEqual(calls[1], ['sudo', 'apt-get', 'install', '-y', '--no-remove', 'rustup'])
        self.assertEqual(calls[2], ['/usr/bin/rustup', 'update', 'stable'])
        self.assertFalse(any(command[0] in ('curl', 'sh') for command in calls))
        self.assertEqual(env['RUSTUP_TOOLCHAIN'], 'stable')

    def test_linux_skip_deps_never_installs_rustup(self):
        with patch.object(build.shutil, 'which', return_value=None), \
             patch.object(build.subprocess, 'run') as run:
            with self.assertRaises(build.installer.InstallError):
                build.prepare_rust(system='Linux', install_packages=False)
            run.assert_not_called()

    def test_linux_dry_run_apt_and_stable_without_mutation(self):
        with patch.object(build.shutil, 'which', side_effect=lambda name, **_: '/usr/bin/' + name if name in ('sudo', 'apt-get') else None), \
             patch.object(build.subprocess, 'run') as run:
            env = build.prepare_rust(dry_run=True, system='Linux')
            run.assert_not_called()
            self.assertEqual(env['RUSTUP_TOOLCHAIN'], 'stable')

    def test_font_paths_follow_platform_and_target_home(self):
        home = Path('/tmp/new home')
        linux = build.font_command(Path('/repo'), home, 'Linux')
        mac = build.font_command(Path('/repo'), home, 'Darwin')
        self.assertIn('/tmp/new home/.local/share/fonts/emacs-config', linux)
        self.assertIn('/tmp/new home/Library/Fonts/emacs-config', mac)
        self.assertIn('/tmp/new home/emacstools/backup/fonts', mac)

    def test_build_only_skips_font_and_native_deployment(self):
        with tempfile.TemporaryDirectory() as home, \
             patch.object(build.installer, 'submodule_sources'), \
             patch.object(build, 'prepare_dependencies'), \
             patch.object(build, 'prepare_rust', return_value=dict(os.environ)), \
             patch.object(build, 'run') as run, \
             patch.object(build.installer, 'install') as install:
            build.main(['--dry-run', '--skip-emacs', '--build-only', '--home', home])
            self.assertEqual(run.call_count, 3)
            install.assert_not_called()

    def test_dry_run_prints_font_setup_without_running_it(self):
        with tempfile.TemporaryDirectory() as home, \
             patch.object(build.installer, 'submodule_sources'), \
             patch.object(build, 'prepare_dependencies'), \
             patch.object(build, 'prepare_rust', return_value=dict(os.environ)), \
             patch.object(build, 'run') as run:
            build.main(['--dry-run', '--skip-emacs', '--home', home])
            self.assertEqual(run.call_count, 4)
            self.assertIn('--dry-run', run.call_args.args[0])
            self.assertTrue(run.call_args.args[1])


class FontSetupTests(unittest.TestCase):
    def test_font_installer_is_repeatable_and_backs_up_changed_destinations(self):
        repo = Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            home = Path(directory)
            command = build.font_command(repo, home, 'Linux') + ['--skip-cache']
            first = subprocess.run(command, capture_output=True, text=True, check=True)
            self.assertIn('Installing:', first.stdout)
            second = subprocess.run(command, capture_output=True, text=True, check=True)
            self.assertIn('Installed 0 changed files', second.stdout)
            font = home / '.local/share/fonts/emacs-config/JetBrainsMono/JetBrainsMono-Regular.ttf'
            font.write_bytes(b'old local font')
            subprocess.run(command, capture_output=True, text=True, check=True)
            backups = list((home / 'emacstools/backup/fonts').rglob('*JetBrainsMono-Regular.ttf'))
            self.assertEqual(len(backups), 1)
            self.assertEqual(backups[0].read_bytes(), b'old local font')
            self.assertNotEqual(font.read_bytes(), b'old local font')
