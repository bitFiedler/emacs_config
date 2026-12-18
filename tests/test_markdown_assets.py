"""Offline cache publication tests; no npm invocation or network access."""
import fcntl
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

spec = importlib.util.spec_from_file_location('markdown_assets', Path(__file__).parents[1] / 'emacstools/my-markdown-assets.py')
assets = importlib.util.module_from_spec(spec)
spec.loader.exec_module(assets)


class MarkdownAssetsTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.cache = Path(self.temporary.name) / 'cache'
        self.calls = 0
        self.payload = 'working runtime'

    def builder(self, stage, _node):
        self.calls += 1
        output = stage / 'output'
        output.mkdir()
        for name in assets.FILES:
            (output / name).write_text(self.payload + name)

    def install(self, force=False):
        return assets.install(self.cache, 'unused-node', force, self.builder)

    def test_status_is_read_only_when_missing(self):
        self.assertIsNone(assets.status(self.cache))
        self.assertFalse(self.cache.exists())

    def test_ready_cache_reuses_without_installing(self):
        first = self.install()
        self.assertEqual(self.install()['key'], first['key'])
        self.assertEqual(self.calls, 1)

    def test_failed_update_retains_working_generation(self):
        first = self.install()
        pointer = (self.cache / 'current.json').read_bytes()
        def fail(_stage, _node):
            raise RuntimeError('download interrupted')
        with self.assertRaises(RuntimeError):
            assets.install(self.cache, 'unused', True, fail)
        self.assertEqual((self.cache / 'current.json').read_bytes(), pointer)
        self.assertEqual(assets.status(self.cache)['key'], first['key'])
        self.assertEqual(list(self.cache.glob('.install-*')), [])

    def test_corruption_is_detected_and_repaired(self):
        first = self.install()
        (Path(first['directory']) / 'runtime.js').write_text('truncated')
        self.assertIsNone(assets.status(self.cache))
        repaired = self.install()
        self.assertEqual(repaired['key'], first['key'])
        self.assertEqual(self.calls, 2)
        self.assertIsNotNone(assets.status(self.cache))

    def test_new_generation_keeps_existing_preview_assets(self):
        first = self.install()
        self.payload = 'updated runtime'
        second = self.install(force=True)
        self.assertNotEqual(first['key'], second['key'])
        self.assertTrue((Path(first['directory']) / 'runtime.js').is_file())
        self.assertEqual(assets.status(self.cache)['key'], second['key'])

    def test_concurrent_install_is_rejected(self):
        self.cache.mkdir()
        with (self.cache / 'install.lock').open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with self.assertRaisesRegex(RuntimeError, 'already running'):
                self.install()
        self.assertEqual(self.calls, 0)

    def test_livedown_install_is_private_pinned_and_reused(self):
        self.assertIsNone(assets.livedown_status(self.cache))
        self.assertFalse(self.cache.exists())
        def fake_npm(_command, cwd, env, check, timeout):
            self.assertTrue(check)
            self.assertEqual(env, {})
            self.assertEqual(timeout, assets.NPM_TIMEOUT_SECONDS)
            pkg = cwd / 'node_modules' / 'livedown'
            (pkg / 'bin').mkdir(parents=True)
            (pkg / 'package.json').write_text(json.dumps({'version': assets.LIVEDOWN_VERSION}))
            cli = pkg / 'bin' / 'livedown'
            cli.write_text('#!/usr/bin/env node\n')
            cli.chmod(0o755)
            (cwd / 'package-lock.json').write_text('{}')
        with mock.patch.object(assets, 'npm_command', return_value=(['node', 'npm'], {})), \
             mock.patch.object(assets.subprocess, 'run', side_effect=fake_npm) as run:
            cli = assets.install_livedown(self.cache, 'node')
            self.assertEqual(assets.livedown_status(self.cache), cli)
            self.assertEqual(assets.install_livedown(self.cache, 'node'), cli)
            self.assertEqual(run.call_count, 1)
        self.assertIn('/livedown/store/', cli)
        self.assertEqual(list((self.cache / 'livedown').glob('.install-*')), [])

    def test_npm_download_timeout_is_actionable(self):
        with mock.patch.object(assets, 'npm_command', return_value=(['node', 'npm'], {})), \
             mock.patch.object(assets.subprocess, 'run',
                               side_effect=subprocess.TimeoutExpired(['npm'], 300)):
            with self.assertRaisesRegex(RuntimeError, 'registry, DNS, proxy'):
                assets.run_npm(self.cache, 'node', 'Renderer download')


if __name__ == '__main__':
    unittest.main()
