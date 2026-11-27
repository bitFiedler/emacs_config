"""Durability/integrity tests use disposable stores, never the user's history."""
import importlib.util
import json
import multiprocessing
import os
from pathlib import Path
import shutil
import sqlite3
import tempfile
import unittest
import uuid
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('lfh_worker', Path(__file__).resolve().parents[1] / 'emacstools/local-file-history-worker.py')
worker = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(worker)


def stage(root, text, event='draft', label='', path='/project/file.py', representation='draft', **extra):
    job = uuid.uuid4().hex
    jobs = Path(root) / 'jobs'
    jobs.mkdir(parents=True, exist_ok=True)
    data = text if isinstance(text, bytes) else text.encode()
    if representation == 'draft' and isinstance(text, str):
        data = b'LFH1\n' + data.replace(b'\x1b', b'\x1b\x1b')
    (jobs / (job + '.data')).write_bytes(data)
    meta = dict(version=1, id=job, path=path, visited=path, project='/project/',
                event=event, label=label, representation=representation, coding='utf-8-unix', multibyte=1)
    meta.update(extra)
    (jobs / (job + '.json')).write_text(json.dumps(meta))
    return job


def interrupted_publish(root, job):
    store = worker.Store(root)
    # Constructor may have reconciled already; use a staged job made afterward.
    job = stage(root, 'interrupted but recoverable\n')
    publish = store.publish
    def die(data):
        publish(data)
        os._exit(42)
    store.publish = die
    store.dispatch(dict(version=1, op='ingest', params={'job': job}))


def parallel_capture(root, number):
    store = worker.Store(root)
    try:
        for i in range(4):
            job = stage(root, f'writer {number}: {i}\n', path=f'/project/{number}.txt')
            store.dispatch(dict(version=1, op='ingest', params={'job': job}))
    finally:
        store.close()


@unittest.skipUnless(shutil.which('zstd'), 'zstd required')
class HistoryTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name) / 'store'
        self.store = worker.Store(self.root)

    def tearDown(self):
        if self.store:
            self.store.close()
        self.temp.cleanup()

    def capture(self, text, **kw):
        job = stage(self.root, text, **kw)
        return self.store.dispatch(dict(version=1, op='ingest', params={'job': job}))['revision']

    def test_disk_bytes_and_draft_unicode_roundtrip(self):
        raw = b'\x00\xff\xc3\r\n\rno final newline'
        rev = self.capture(raw, representation='disk')
        row = self.store.revision(rev)
        self.assertEqual(self.store.unpack(row['hash']), raw)
        unicode_rev = self.capture('λ → 日本語 🚀\r\n')
        self.assertEqual(self.store.text(self.store.revision(unicode_rev)), 'λ → 日本語 🚀\r\n')
        self.assertTrue(self.store.verify()['ok'])

    def test_dedup_and_labels_and_idempotent_lost_ack(self):
        first = self.capture('same\n')
        job = stage(self.root, 'same\n')
        reply = self.store.ingest(job)
        self.assertEqual(reply['revision'], first)
        self.assertTrue(reply['durable'])
        self.assertEqual(self.store.ingest(job)['revision'], first)
        labeled = self.capture('same\n', label='keep me')
        self.assertNotEqual(labeled, first)
        self.assertEqual(self.store.status()['objects'], 1)
        self.assertEqual(self.store.status()['revisions'], 2)

    def test_crash_after_object_before_metadata_recovers_job(self):
        first = self.capture('acknowledged\n')
        self.store.close()
        self.store = None
        process = multiprocessing.Process(target=interrupted_publish, args=(self.root, None))
        process.start()
        process.join(15)
        self.assertEqual(process.exitcode, 42)
        self.store = worker.Store(self.root)
        self.assertEqual(self.store.text(self.store.revision(first)), 'acknowledged\n')
        self.assertEqual(self.store.status()['revisions'], 2)
        self.assertEqual(self.store.status()['pending'], 0)
        self.assertTrue(self.store.verify()['ok'])

    def test_failed_fsync_does_not_publish_metadata(self):
        first = self.capture('old\n')
        job = stage(self.root, 'new\n')
        with patch.object(worker.os, 'fsync', side_effect=OSError('disk full / failed fsync')):
            with self.assertRaises(OSError):
                self.store.ingest(job)
        self.assertEqual(self.store.status()['revisions'], 1)
        self.assertTrue((self.root / 'jobs' / (job + '.json')).exists())
        self.store.recover_jobs()
        self.assertEqual(self.store.status()['revisions'], 2)
        self.assertEqual(self.store.text(self.store.revision(first)), 'old\n')

    def test_failed_sql_insert_retains_ready_job(self):
        self.capture('old\n')
        self.store.db.execute("CREATE TRIGGER fail_capture BEFORE INSERT ON revisions BEGIN SELECT RAISE(FAIL, 'injected commit failure'); END")
        self.store.db.commit()
        job = stage(self.root, 'new\n')
        with self.assertRaises(sqlite3.DatabaseError):
            self.store.ingest(job)
        self.assertEqual(self.store.status()['revisions'], 1)
        self.assertTrue((self.root / 'jobs' / (job + '.json')).exists())
        self.store.db.execute('DROP TRIGGER fail_capture')
        self.store.db.commit()
        self.store.recover_jobs()
        self.assertTrue(self.store.verify()['ok'])

    def test_concurrent_instances(self):
        processes = [multiprocessing.Process(target=parallel_capture, args=(self.root, n)) for n in range(2)]
        for process in processes:
            process.start()
        for process in processes:
            process.join(30)
            self.assertEqual(process.exitcode, 0)
        self.assertEqual(self.store.status()['revisions'], 8)
        self.assertTrue(self.store.verify()['ok'])

    def test_corrupt_and_missing_objects_report_without_replacing(self):
        rev = self.capture('protected\n')
        row = self.store.revision(rev)
        self.store.object_path(row['hash']).write_bytes(b'corrupt')
        with self.assertRaises(ValueError):
            self.store.checkout(rev)
        self.assertFalse(self.store.verify()['ok'])
        plan = self.store.cleanup_plan({'force': True})
        self.assertEqual(plan['count'], 0)
        self.assertEqual(self.store.status()['revisions'], 1)

    def test_corrupt_database_is_not_recreated(self):
        self.store.close()
        self.store = None
        database = self.root / 'history.sqlite3'
        database.write_bytes(b'corrupted database evidence')
        with self.assertRaises(sqlite3.DatabaseError):
            worker.Store(self.root)
        self.assertEqual(database.read_bytes(), b'corrupted database evidence')

    def test_cleanup_protects_labels_and_two_newest_and_stale_preview(self):
        pinned = self.capture('first\n', label='pinned', day='2020-01-01')
        for i in range(5):
            self.capture(f'{i}\n', day='2020-01-02')
        policy = {'force': True, 'bytes': 1}
        plan = self.store.cleanup_plan(policy)
        self.assertEqual(plan['count'], 3)
        self.assertTrue(plan['over_budget'])
        self.capture('new capture\n')
        with self.assertRaises(ValueError):
            self.store.cleanup(policy, plan['token'])
        plan = self.store.cleanup_plan(policy)
        self.store.cleanup(policy, plan['token'])
        self.assertEqual(self.store.status()['revisions'], 3)
        self.assertEqual(self.store.revision(pinned)['label'], 'pinned')
        self.assertTrue(self.store.verify()['ok'])

    def test_active_days_do_not_expire_over_weekends(self):
        for day in ['2026-11-19', '2026-11-20', '2026-11-23', '2026-11-24', '2026-11-25']:
            self.capture(day + '\n', day=day)
        plan = self.store.cleanup_plan({'days': 4, 'revisions': 200, 'bytes': 10**9})
        self.assertEqual(plan['count'], 1)

    def test_backup_verify_merge_and_corruption_rejection(self):
        rev = self.capture('first\n', label='labeled')
        backup = Path(self.temp.name) / 'backup'
        self.store.backup(backup)
        self.assertTrue(self.store.verify_backup(backup)['ok'])
        other = worker.Store(Path(self.temp.name) / 'restored')
        try:
            other.restore_backup(backup)
            self.assertEqual(other.text(other.revision(rev)), 'first\n')
            self.assertEqual(other.status()['revisions'], 1)
        finally:
            other.close()
        (backup / 'COMPLETE').write_text('corrupt')
        with self.assertRaises(ValueError):
            self.store.restore_backup(backup)
        self.assertEqual(self.store.status()['revisions'], 1)

    def test_region_changes_coalesce_alternatives_and_handle_deleted_lines(self):
        self.capture('a\nold\nz\n', label='old state')
        self.capture('a\nother\nz\n')
        self.capture('a\nold\nz\n')
        current = self.capture('a\nnew\nz\n')
        result = self.store.changes(current, 2, 6)
        self.assertEqual(len(result['changes']), 2)
        old = next(h for h in result['changes'] if h['replacement'] == 'old\n')
        self.assertEqual(old['expected'], 'new\n')
        self.assertEqual(len(old['sources']), 2)
        deleted = self.capture('a\nz\n')
        result = self.store.changes(deleted, 0, 4)
        self.assertTrue(any(h['start'] == h['end'] and h['replacement'] == 'old\n' for h in result['changes']))

    def test_raw_byte_draft_preserved_but_selective_recovery_rejected(self):
        rev = self.capture(b'LFH1\nraw \x1bRff;\n')
        self.assertEqual(self.store.unpack(self.store.revision(rev)['hash']), b'LFH1\nraw \x1bRff;\n')
        with self.assertRaises(UnicodeError):
            self.store.changes(rev, 0, 4)

    def test_invalid_job_path_and_symlink_are_rejected(self):
        with self.assertRaises(ValueError):
            self.store.ingest('../source')
        job = stage(self.root, 'text')
        payload = self.root / 'jobs' / (job + '.data')
        payload.unlink()
        payload.symlink_to('/etc/passwd')
        with self.assertRaises(ValueError):
            self.store.ingest(job)


if __name__ == '__main__':
    unittest.main()
