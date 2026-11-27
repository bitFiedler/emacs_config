#!/usr/bin/env python3
"""Private local-file-history storage worker. Protocol v1: one JSON frame per line.

Only history-store files are written. Immutable objects are fsynced/published
before SQLite references commit. The store lock covers filesystem and DB work.
"""
import argparse
import contextlib
import datetime as dt
import difflib
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import subprocess
import sys
import time
import uuid

VERSION = 1
HEX = re.compile(r"^[a-f0-9]{64}$")
JOB = re.compile(r"^[a-f0-9]{32}$")


def sync_dir(path):
    fd = os.open(path, os.O_RDONLY | getattr(os, 'O_DIRECTORY', 0))
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def write_atomic(path, data):
    temp = path.with_name(path.name + '.' + uuid.uuid4().hex + '.part')
    try:
        with open(temp, 'xb') as out:
            out.write(data)
            out.flush()
            os.fsync(out.fileno())
        os.replace(temp, path)
        sync_dir(path.parent)
    finally:
        temp.unlink(missing_ok=True)


class Store:
    def __init__(self, root, zstd='zstd', level=3, max_size=20 * 1024**2):
        self.root = Path(root).expanduser().resolve()
        self.zstd, self.level, self.max_size = zstd, int(level), max_size
        self.root.mkdir(mode=0o700, parents=True, exist_ok=True)
        for name in ('objects', 'jobs', 'views'):
            (self.root / name).mkdir(mode=0o700, exist_ok=True)
        self.lockfile = open(self.root / 'store.lock', 'a+b')
        self.db = None
        self.failures = []
        try:
            with self.lock():
                self.db = sqlite3.connect(self.root / 'history.sqlite3', timeout=30)
                self.db.row_factory = sqlite3.Row
                self.db.execute('PRAGMA journal_mode=DELETE')
                self.db.execute('PRAGMA synchronous=EXTRA')
                self.db.execute('PRAGMA foreign_keys=ON')
                if self.db.execute('PRAGMA quick_check').fetchone()[0] != 'ok':
                    raise ValueError('History metadata integrity failed; preserve store and restore a verified backup')
                version = self.db.execute('PRAGMA user_version').fetchone()[0]
                if version not in (0, VERSION):
                    raise ValueError('Unsupported history schema; store left untouched')
                self.db.executescript('''
                    CREATE TABLE IF NOT EXISTS objects (
                        hash TEXT PRIMARY KEY, raw_size INTEGER NOT NULL, compressed_size INTEGER NOT NULL);
                    CREATE TABLE IF NOT EXISTS revisions (
                        id TEXT PRIMARY KEY, path TEXT NOT NULL, visited TEXT NOT NULL,
                        project TEXT NOT NULL, created REAL NOT NULL, day TEXT NOT NULL,
                        event TEXT NOT NULL, label TEXT NOT NULL, representation TEXT NOT NULL,
                        coding TEXT NOT NULL, hash TEXT NOT NULL REFERENCES objects(hash),
                        mode INTEGER, request TEXT UNIQUE NOT NULL, multibyte INTEGER NOT NULL DEFAULT 1);
                    CREATE INDEX IF NOT EXISTS revisions_path ON revisions(path, created DESC);
                    CREATE TABLE IF NOT EXISTS requests (id TEXT PRIMARY KEY, revision TEXT NOT NULL);
                ''')
                self.db.execute(f'PRAGMA user_version={VERSION}')
                self.db.commit()
                sync_dir(self.root)
                # Only incomplete compression outputs are disposable. Ready jobs survive.
                for path in (self.root / 'objects').glob('*.part'):
                    path.unlink()
                self.recover_jobs()
        except BaseException:
            if self.db:
                self.db.close()
            self.lockfile.close()
            raise

    @contextlib.contextmanager
    def lock(self):
        fcntl.flock(self.lockfile, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(self.lockfile, fcntl.LOCK_UN)

    def close(self):
        if self.db:
            self.db.close()
        self.lockfile.close()

    def object_path(self, digest):
        if not HEX.fullmatch(digest):
            raise ValueError('Invalid object hash')
        return self.root / 'objects' / (digest + '.zst')

    def unpack(self, digest, expected_size=None):
        # Bound decompression against a corrupted/malicious compressed object.
        path = self.object_path(digest)
        proc = subprocess.Popen([self.zstd, '-q', '-d', '-c', str(path)],
                                stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        try:
            known = self.db.execute('SELECT raw_size FROM objects WHERE hash=?', (digest,)).fetchone() if self.db else None
            limit = max(self.max_size or 0, expected_size or 0, known[0] if known else 0, 64 * 1024**2)
            chunks, size = [], 0
            while chunk := proc.stdout.read(65536):
                size += len(chunk)
                if size > limit:
                    raise ValueError('Decompressed object exceeds safety limit')
                chunks.append(chunk)
            if proc.wait() != 0:
                raise ValueError(f'zstd verification failed for {digest}')
            data = b''.join(chunks)
            if hashlib.sha256(data).hexdigest() != digest:
                raise ValueError(f'Object checksum mismatch: {digest}')
            return data
        finally:
            proc.stdout.close()
            if proc.poll() is None:
                proc.kill()
                proc.wait()

    def publish(self, data):
        digest = hashlib.sha256(data).hexdigest()
        path = self.object_path(digest)
        if path.exists():
            if self.unpack(digest, len(data)) != data:
                raise ValueError('Existing object does not match its checksum')
        else:
            result = subprocess.run([self.zstd, '-q', f'-{self.level}', '--check', '-c'],
                                    input=data, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                    check=True)
            # Validate frame before publication, independently of successful exit.
            check = subprocess.run([self.zstd, '-q', '-d', '-c'], input=result.stdout,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, check=True)
            if check.stdout != data:
                raise ValueError('Compression round trip failed')
            write_atomic(path, result.stdout)
        return digest, path.stat().st_size

    def ingest(self, job):
        if not JOB.fullmatch(job):
            raise ValueError('Invalid capture request ID')
        known = self.db.execute('SELECT revision FROM requests WHERE id=?', (job,)).fetchone()
        if known:
            self.remove_job(job)
            return {'revision': known[0], 'durable': True, 'coalesced': True}
        meta_path, payload = self.root / 'jobs' / (job + '.json'), self.root / 'jobs' / (job + '.data')
        if meta_path.is_symlink() or payload.is_symlink():
            raise ValueError('Symlink in capture staging')
        if meta_path.stat().st_size > 65536:
            raise ValueError('Capture metadata too large')
        meta = json.loads(meta_path.read_text())
        if meta.get('version') != VERSION or meta.get('id') != job:
            raise ValueError('Invalid capture metadata')
        if meta.get('representation') not in ('draft', 'disk'):
            raise ValueError('Unknown capture representation')
        if not os.path.isabs(meta['path']) or not os.path.isabs(meta['project']):
            raise ValueError('Capture paths must be absolute')
        if self.max_size and payload.stat().st_size > self.max_size:
            raise ValueError('Capture exceeds configured size limit')
        # Durability begins here, not when Emacs merely queues a job.
        for path in (payload, meta_path):
            with open(path, 'rb') as stream:
                os.fsync(stream.fileno())
        sync_dir(payload.parent)
        data = payload.read_bytes()
        digest, compressed = self.publish(data)
        label = str(meta.get('label', ''))
        latest = self.db.execute('SELECT * FROM revisions WHERE path=? AND representation=? ORDER BY created DESC, rowid DESC LIMIT 1',
                                 (meta['path'], meta['representation'])).fetchone()
        same = (latest and latest['hash'] == digest and
                latest['representation'] == meta['representation'] and
                latest['coding'] == meta.get('coding', '') and not label)
        revision = latest['id'] if same else job
        created = float(meta.get('created', time.time()))
        day = str(meta.get('day', dt.date.today().isoformat()))
        with self.db:
            self.db.execute('INSERT OR IGNORE INTO objects VALUES (?,?,?)', (digest, len(data), compressed))
            if not same:
                self.db.execute('INSERT INTO revisions VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)',
                                (job, meta['path'], meta.get('visited', meta['path']), meta['project'],
                                 created, day, meta.get('event', 'draft'), label, meta['representation'],
                                 meta.get('coding', ''), digest, meta.get('mode'), job, int(meta.get('multibyte', 1))))
            self.db.execute('INSERT INTO requests VALUES (?,?)', (job, revision))
        self.remove_job(job)
        return {'revision': revision, 'durable': True, 'coalesced': bool(same)}

    def remove_job(self, job):
        for suffix in ('.json', '.data', '.error'):
            (self.root / 'jobs' / (job + suffix)).unlink(missing_ok=True)
        sync_dir(self.root / 'jobs')

    def recover_jobs(self):
        self.failures = []
        for path in sorted((self.root / 'jobs').glob('*.json')):
            try:
                self.ingest(path.stem)
            except Exception as error:
                # Retain incomplete/failed captures for a future repair attempt.
                self.failures.append({'job': path.stem, 'error': str(error)})

    def revision(self, revision):
        row = self.db.execute('SELECT r.*, o.raw_size, o.compressed_size FROM revisions r '
                              'JOIN objects o ON r.hash=o.hash WHERE r.id=?', (revision,)).fetchone()
        if not row:
            raise ValueError('Revision no longer exists; refresh history')
        return dict(row)

    def revisions(self, path=None, project=None, limit=500):
        where, values = '', []
        if path:
            where, values = 'WHERE r.path=?', [path]
        elif project:
            where, values = 'WHERE r.project=?', [project]
        limit = max(1, min(int(limit), 5000))
        total = self.db.execute(f'SELECT count(*) FROM revisions r {where}', values).fetchone()[0]
        rows = self.db.execute('SELECT r.*, o.raw_size, o.compressed_size FROM revisions r '
                               f'JOIN objects o ON r.hash=o.hash {where} '
                               'ORDER BY r.created DESC, r.rowid DESC LIMIT ?', values + [limit]).fetchall()
        return {'revisions': [dict(row) for row in rows], 'total': total, 'partial': total > limit}

    def checkout(self, revision):
        row = self.revision(revision)
        path = self.root / 'views' / (uuid.uuid4().hex + '.data')
        write_atomic(path, self.unpack(row['hash']))
        return {'file': str(path), 'revision': row}

    def label(self, revision, label):
        self.revision(revision)
        with self.db:
            self.db.execute('UPDATE revisions SET label=? WHERE id=?', (str(label), revision))
        return {'labeled': revision}

    def text(self, row):
        data = self.unpack(row['hash'])
        if row['representation'] == 'draft':
            if not data.startswith(b'LFH1\n'):
                raise ValueError('Unsupported draft serialization')
            text = data[5:].decode('utf-8', 'strict')
            result, i = [], 0
            while i < len(text):
                if text[i] != '\x1b':
                    result.append(text[i])
                    i += 1
                elif text[i:i + 2] == '\x1b\x1b':
                    result.append('\x1b')
                    i += 2
                elif re.fullmatch(r'\x1bR[0-9a-f]{2};', text[i:i + 5]):
                    raise UnicodeError('Raw-byte drafts require whole-file recovery')
                else:
                    raise ValueError('Invalid draft escape sequence')
            return ''.join(result)
        if not row['coding'].startswith(('utf-8', 'utf8', 'us-ascii', 'undecided', 'prefer-utf-8')):
            raise UnicodeError('This saved-file coding requires whole-file Ediff; drafts remain comparable')
        text = data.decode('utf-8', 'strict')
        if 'signature' in row['coding'] and text.startswith('\ufeff'):
            text = text[1:]
        if row['coding'].endswith('-dos'):
            text = text.replace('\r\n', '\n')
        elif row['coding'].endswith('-mac'):
            text = text.replace('\r', '\n')
        return text

    def changes(self, current, start, end, limit=500, seconds=8):
        base = self.revision(current)
        now = self.text(base)
        if not 0 <= start <= end <= len(now):
            raise ValueError('Invalid region bounds')
        lines = now.splitlines(keepends=True)
        offsets = [0]
        for line in lines:
            offsets.append(offsets[-1] + len(line))
        history = self.revisions(path=base['path'], limit=limit)
        unique, skipped, scanned, result_bytes = {}, 0, 0, 0
        deadline = time.monotonic() + min(float(seconds), 30)
        # difflib cannot be interrupted safely within one comparison. Cap input
        # for selective recovery; whole-file history remains available.
        if len(now) > 1024**2 or len(lines) > 20000:
            raise ValueError('Region comparison limited to 1 MiB / 20000 lines; use whole-file Ediff')
        for row in history['revisions']:
            if row['id'] == current:
                continue
            if time.monotonic() >= deadline or len(unique) >= 1000:
                break
            scanned += 1
            try:
                old = self.text(row)
            except (UnicodeError, ValueError):
                skipped += 1
                continue
            old_lines = old.splitlines(keepends=True)
            if len(old) > 1024**2 or len(old_lines) > 20000:
                skipped += 1
                continue
            try:
                compared = subprocess.run(
                    [sys.executable, str(Path(__file__).resolve()), '--diff-worker'],
                    input=json.dumps([lines, old_lines]).encode(), stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE, timeout=min(2, max(0.1, deadline - time.monotonic())),
                    check=True)
                opcodes = json.loads(compared.stdout)
            except (subprocess.TimeoutExpired, subprocess.CalledProcessError):
                skipped += 1
                continue
            for op, i, j, a, b in opcodes:
                if op == 'equal':
                    continue
                left, right = offsets[i], offsets[j]
                intersects = (start <= left <= end if left == right else left < end and right > start)
                if not intersects:
                    continue
                replacement, expected = ''.join(old_lines[a:b]), ''.join(lines[i:j])
                anchor = expected or ''.join(lines[max(0, i - 1):min(len(lines), i + 1)])
                ambiguous = bool(anchor) and now.count(anchor) > 1
                key = (left, right, replacement)
                if key not in unique:
                    result_bytes += len(replacement.encode()) + len(expected.encode())
                    if result_bytes > 2 * 1024**2:
                        return {'changes': list(unique.values()), 'scanned': scanned, 'skipped': skipped, 'partial': True}
                    unique[key] = {'start': left, 'end': right, 'replacement': replacement,
                                   'expected': expected, 'line': i + 1, 'end_line': max(i + 1, j),
                                   'outside': left < start or right > end, 'ambiguous': ambiguous, 'sources': [],
                                   'diff': ''.join(difflib.unified_diff(expected.splitlines(True),
                                                                     replacement.splitlines(True),
                                                                     'current', 'historical'))[:20000]}
                unique[key]['sources'].append({'id': row['id'], 'created': row['created'], 'label': row['label']})
        return {'changes': list(unique.values()), 'scanned': scanned, 'skipped': skipped,
                'partial': history['partial'] or skipped > 0 or scanned < len(history['revisions']) - 1}

    def status(self):
        objects = self.db.execute('SELECT count(*), coalesce(sum(raw_size),0), '
                                  'coalesce(sum(compressed_size),0) FROM objects').fetchone()
        revisions = self.db.execute('SELECT count(*), count(DISTINCT path) FROM revisions').fetchone()
        metadata = sum(p.stat().st_size for p in self.root.glob('history.sqlite3*') if p.is_file())
        return {'store': str(self.root), 'revisions': revisions[0], 'files': revisions[1],
                'objects': objects[0], 'raw_bytes': objects[1], 'compressed_bytes': objects[2],
                'metadata_bytes': metadata,
                'view_cache_bytes': sum(p.stat().st_size for p in (self.root / 'views').iterdir() if p.is_file()),
                'staging_bytes': sum(p.stat().st_size for p in (self.root / 'jobs').iterdir() if p.is_file()),
                'pending': len(list((self.root / 'jobs').glob('*.json'))), 'failures': self.failures}

    def verify(self):
        sql = self.db.execute('PRAGMA integrity_check').fetchone()[0]
        errors = []
        for row in self.db.execute('SELECT hash FROM objects'):
            try:
                self.unpack(row[0])
            except Exception as error:
                errors.append({'hash': row[0], 'error': str(error)})
        foreign = self.db.execute('PRAGMA foreign_key_check').fetchall()
        return {'ok': sql == 'ok' and not errors and not foreign, 'sqlite': sql,
                'errors': errors, 'foreign_key_errors': len(foreign)}

    def cleanup_plan(self, policy):
        days, budget, newest = int(policy.get('days', 30)), int(policy.get('revisions', 200)), max(2, int(policy.get('newest', 2)))
        cap = int(policy.get('bytes', 1024**3))
        candidates, protected, validity = [], set(), {}
        for pathrow in self.db.execute('SELECT DISTINCT path FROM revisions'):
            rows = [dict(r) for r in self.db.execute('SELECT r.*, o.raw_size, o.compressed_size FROM revisions r JOIN objects o ON r.hash=o.hash WHERE r.path=? ORDER BY r.created DESC, r.rowid DESC', (pathrow[0],))]
            valid = []
            for row in rows:
                digest = row['hash']
                if digest not in validity:
                    try:
                        self.unpack(digest)
                        validity[digest] = True
                    except Exception:
                        validity[digest] = False
                if validity[digest]:
                    valid.append(row['id'])
                else:
                    # Corruption evidence is never automatically removed.
                    protected.add(row['id'])
            protected.update(valid[:newest])
            protected.update(r['id'] for r in rows if r['label'])
            active = sorted({r['day'] for r in rows if r['event'] not in ('baseline', 'pre-save')}, reverse=True)[:days]
            cutoff = (dt.date.today() - dt.timedelta(days=days)).isoformat()
            for index, row in enumerate(rows):
                expired = (row['day'] < cutoff if policy.get('basis') == 'calendar-days' else bool(active) and row['day'] < active[-1])
                if row['id'] not in protected and (policy.get('force') or index >= budget or expired):
                    candidates.append(row)
        # Budget uses actual shared-object accounting, not summed revision sizes.
        removed = {r['id'] for r in candidates}
        def retained_bytes():
            return self.db.execute('SELECT hash, compressed_size FROM objects').fetchall()
        allrows = [dict(r) for r in self.db.execute('SELECT * FROM revisions ORDER BY created ASC, rowid ASC')]
        sizes = {r[0]: r[1] for r in retained_bytes()}
        refs = {}
        for row in allrows:
            if row['id'] not in removed:
                refs.setdefault(row['hash'], set()).add(row['id'])
        used = sum(sizes[h] for h in refs)
        for row in allrows:
            if used <= cap:
                break
            if row['id'] in removed or row['id'] in protected:
                continue
            candidates.append(row)
            removed.add(row['id'])
            refs[row['hash']].discard(row['id'])
            if not refs[row['hash']]:
                used -= sizes[row['hash']]
        token = hashlib.sha256(json.dumps(sorted(removed)).encode()).hexdigest()
        # Include current DB state so a stale preview never deletes new work.
        state = [tuple(r) for r in self.db.execute('SELECT id, label, hash FROM revisions ORDER BY id')]
        token = hashlib.sha256((token + repr(state)).encode()).hexdigest()
        return {'token': token, 'revisions': candidates, 'count': len(candidates),
                'retained_bytes': used, 'over_budget': used > cap, 'protected': len(protected)}

    def cleanup(self, policy, token):
        plan = self.cleanup_plan(policy)
        if token != plan['token']:
            raise ValueError('Cleanup preview is stale; refresh it before confirming')
        with self.db:
            for row in plan['revisions']:
                self.db.execute('DELETE FROM revisions WHERE id=?', (row['id'],))
            self.db.execute('DELETE FROM requests WHERE revision NOT IN (SELECT id FROM revisions)')
            unreferenced = [r[0] for r in self.db.execute('SELECT hash FROM objects WHERE hash NOT IN (SELECT hash FROM revisions)')]
            self.db.executemany('DELETE FROM objects WHERE hash=?', [(h,) for h in unreferenced])
        # Commit removals before deleting object files, never the reverse.
        live = {r[0] for r in self.db.execute('SELECT hash FROM objects')}
        for path in (self.root / 'objects').glob('*.zst'):
            if path.stem not in live:
                path.unlink()
        sync_dir(self.root / 'objects')
        return {'removed_revisions': plan['count'], 'over_budget': plan['over_budget']}

    def backup(self, destination):
        dest = Path(destination).expanduser().resolve()
        if dest.exists() or self.root == dest or self.root in dest.parents:
            raise ValueError('Choose a new backup directory outside the live store')
        dest.parent.mkdir(parents=True, exist_ok=True)
        temp = dest.with_name(dest.name + '.partial-' + uuid.uuid4().hex)
        temp.mkdir(mode=0o700)
        (temp / 'objects').mkdir(mode=0o700)
        try:
            database = sqlite3.connect(temp / 'history.sqlite3')
            try:
                self.db.backup(database)
            finally:
                database.close()
            entries = {}
            for row in self.db.execute('SELECT hash FROM objects'):
                self.unpack(row[0])
                source = self.object_path(row[0])
                shutil.copyfile(source, temp / 'objects' / source.name)
            for path in [temp / 'history.sqlite3', *sorted((temp / 'objects').glob('*.zst'))]:
                with open(path, 'rb') as stream:
                    os.fsync(stream.fileno())
                entries[str(path.relative_to(temp))] = hashlib.sha256(path.read_bytes()).hexdigest()
            sync_dir(temp / 'objects')
            manifest = json.dumps({'version': VERSION, 'created': time.time(), 'files': entries}, sort_keys=True).encode()
            write_atomic(temp / 'manifest.json', manifest)
            write_atomic(temp / 'COMPLETE', hashlib.sha256(manifest).hexdigest().encode())
            sync_dir(temp)
            os.rename(temp, dest)
            sync_dir(dest.parent)
            return {'backup': str(dest), 'pending_excluded': self.status()['pending']}
        except BaseException:
            # Keep incomplete export evidence; it never has the final destination.
            raise

    def verify_backup(self, source):
        source = Path(source).expanduser().resolve()
        if source == self.root:
            raise ValueError('Select an exported backup, not the live store')
        manifest_bytes = (source / 'manifest.json').read_bytes()
        if (source / 'COMPLETE').read_text() != hashlib.sha256(manifest_bytes).hexdigest():
            raise ValueError('Backup is incomplete or manifest checksum failed')
        manifest = json.loads(manifest_bytes)
        if manifest.get('version') != VERSION:
            raise ValueError('Unsupported backup version')
        if 'history.sqlite3' not in manifest.get('files', {}):
            raise ValueError('Backup manifest is missing its database')
        for relative, expected in manifest['files'].items():
            rel = Path(relative)
            if rel.is_absolute() or '..' in rel.parts or not (relative == 'history.sqlite3' or re.fullmatch(r'objects/[a-f0-9]{64}\.zst', relative)):
                raise ValueError('Unsafe backup manifest path')
            path = source / rel
            if path.is_symlink() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
                raise ValueError(f'Backup checksum failed: {relative}')
        db = sqlite3.connect(f'file:{source / "history.sqlite3"}?mode=ro', uri=True)
        try:
            if db.execute('PRAGMA integrity_check').fetchone()[0] != 'ok' or db.execute('PRAGMA foreign_key_check').fetchall():
                raise ValueError('Backup SQLite integrity failed')
            if db.execute('PRAGMA user_version').fetchone()[0] != VERSION:
                raise ValueError('Unsupported backup schema')
            objects = db.execute('SELECT hash, raw_size FROM objects').fetchall()
            for digest, size in objects:
                relative = 'objects/' + digest + '.zst'
                if not HEX.fullmatch(digest) or relative not in manifest['files']:
                    raise ValueError('Backup references an absent object')
                # Reuse bounded decompression/checksum validation against export root.
                oldroot = self.root
                try:
                    self.root = source
                    data = self.unpack(digest, size)
                finally:
                    self.root = oldroot
                if len(data) != size:
                    raise ValueError('Backup object size mismatch')
            return {'ok': True, 'objects': len(objects), 'backup': str(source)}
        finally:
            db.close()

    def restore_backup(self, source):
        self.verify_backup(source)
        source = Path(source).expanduser().resolve()
        db = sqlite3.connect(f'file:{source / "history.sqlite3"}?mode=ro', uri=True)
        db.row_factory = sqlite3.Row
        try:
            rows = db.execute('SELECT * FROM revisions').fetchall()
            for row in rows:
                existing = self.db.execute('SELECT * FROM revisions WHERE id=?', (row['id'],)).fetchone()
                if existing and tuple(existing) != tuple(row):
                    raise ValueError('Conflicting revision IDs; live history left unchanged')
            objects = db.execute('SELECT * FROM objects').fetchall()
            for row in objects:
                path = self.object_path(row['hash'])
                if path.exists():
                    self.unpack(row['hash'])
                else:
                    write_atomic(path, (source / 'objects' / path.name).read_bytes())
            with self.db:
                self.db.executemany('INSERT OR IGNORE INTO objects VALUES (?,?,?)', [tuple(r) for r in objects])
                self.db.executemany('INSERT OR IGNORE INTO revisions VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)', [tuple(r) for r in rows])
                self.db.executemany('INSERT OR IGNORE INTO requests VALUES (?,?)',
                                    db.execute('SELECT id, revision FROM requests').fetchall())
            return {'imported_revisions': len(rows), 'mode': 'merge; existing history retained'}
        finally:
            db.close()

    def dispatch(self, request):
        if request.get('version') != VERSION:
            raise ValueError('Unsupported protocol version')
        op, p = request['op'], request.get('params') or {}
        with self.lock():
            if op == 'ingest':
                return self.ingest(p['job'])
            if op == 'recover':
                self.recover_jobs()
                return self.status()
            if op == 'list':
                return self.revisions(**p)
            if op == 'checkout':
                return self.checkout(p['revision'])
            if op == 'label':
                return self.label(**p)
            if op == 'changes':
                return self.changes(**p)
            if op == 'status':
                return self.status()
            if op == 'verify':
                return self.verify()
            if op == 'cleanup-plan':
                return self.cleanup_plan(p)
            if op == 'cleanup':
                return self.cleanup(p['policy'], p['token'])
            if op == 'backup':
                self.recover_jobs()
                return self.backup(p['destination'])
            if op == 'backup-verify':
                return self.verify_backup(p['source'])
            if op == 'backup-restore':
                return self.restore_backup(p['source'])
            raise ValueError('Unknown history operation')


def main():
    if sys.argv[1:] == ['--diff-worker']:
        current, old = json.load(sys.stdin)
        print(json.dumps(difflib.SequenceMatcher(None, current, old, autojunk=False).get_opcodes()))
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--store', required=True)
    parser.add_argument('--zstd', default='zstd')
    parser.add_argument('--level', type=int, default=3)
    parser.add_argument('--max-size', type=int, default=20 * 1024**2)
    args = parser.parse_args()
    os.umask(0o077)
    store = Store(args.store, args.zstd, args.level, args.max_size)
    try:
        for line in sys.stdin.buffer:
            request = {}
            try:
                if len(line) > 1024**2:
                    raise ValueError('Request frame exceeds 1 MiB')
                request = json.loads(line)
                result = store.dispatch(request)
                reply = {'version': VERSION, 'id': request['id'], 'ok': True, 'result': result}
            except Exception as error:
                print(f'local-file-history: {error}', file=sys.stderr, flush=True)
                reply = {'version': VERSION, 'id': request.get('id'), 'ok': False, 'error': str(error)}
            try:
                print(json.dumps(reply, ensure_ascii=True), flush=True)
            except BrokenPipeError:
                break
    finally:
        store.close()


if __name__ == '__main__':
    main()
