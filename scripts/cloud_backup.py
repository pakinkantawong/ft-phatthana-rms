"""Create an encrypted PostgreSQL backup; restore-check it only on an isolated server."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time
from datetime import datetime, timezone
from urllib.parse import unquote, urlsplit

SOURCE_HOST = 'ep-dawn-resonance-b397hf7o.c-4.ap-southeast-1.aws.neon.tech'
BACKUP_USER = 'worawat_backup'
# Another database on the same server (BACKUP_DATABASE_NAME) and the name its archive gets
# (BACKUP_FILE_PREFIX). The host, the read-only role and TLS stay those of the approved source.
DATABASE_NAME = re.compile(r'[a-z][a-z0-9_]{2,30}')
FILE_PREFIX = re.compile(r'[a-z][a-z0-9-]{2,30}')


def connection_env(url, *, test_source=False, database=None):
    try:
        parsed = urlsplit(url)
        if parsed.scheme not in ('postgres', 'postgresql'):
            raise ValueError()
        host, port = parsed.hostname, parsed.port or 5432
        if not host or not parsed.username or not parsed.password or parsed.path in ('', '/'):
            raise ValueError()
        local = host in ('127.0.0.1', 'localhost')
        if not (test_source and local) and (host != SOURCE_HOST or unquote(parsed.username) != BACKUP_USER):
            raise ValueError()
        if database is not None and not DATABASE_NAME.fullmatch(database):
            raise ValueError()
        return {'PGHOST': host, 'PGPORT': str(port), 'PGDATABASE': database or unquote(parsed.path[1:]),
                'PGUSER': unquote(parsed.username), 'PGPASSWORD': unquote(parsed.password),
                'PGSSLMODE': 'disable' if test_source and local else 'verify-full',
                **({} if test_source and local else {'PGSSLROOTCERT': os.environ.get('BACKUP_CA_FILE', 'system')}),
                'PGCONNECT_TIMEOUT': '30', 'PGAPPNAME': 'worawat-cloud-backup'}
    except (ValueError, TypeError):
        raise ValueError('Backup source must be the approved direct host and read-only backup role') from None


def restore_env(env):
    host = env.get('RESTORE_HOST', 'restore')
    # Never accept a restore URL: restoration must not reach a cloud hostname.
    if host not in ('restore', '127.0.0.1', 'localhost'):
        raise ValueError('Restore verification is restricted to the isolated restore service')
    if not env.get('RESTORE_PASSWORD'):
        raise ValueError('Isolated restore credentials are required')
    return {'PGHOST': host, 'PGPORT': env.get('RESTORE_PORT', '5432'),
            'PGDATABASE': 'postgres', 'PGUSER': env.get('RESTORE_USER', 'postgres'),
            'PGPASSWORD': env['RESTORE_PASSWORD'], 'PGSSLMODE': 'disable',
            'PGCONNECT_TIMEOUT': '15', 'PGAPPNAME': 'worawat-restore-verification'}


def digest(path):
    result = hashlib.sha256()
    with open(path, 'rb') as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b''):
            result.update(block)
    return result.hexdigest()


def command(exe, args, env, *, timeout=600):
    # Do not pass the source secret to unrelated child processes, or print tool stderr.
    clean = {k: v for k, v in os.environ.items()
             if not k.startswith(('PG', 'BACKUP_', 'RESTORE_'))}
    clean.update(env)
    try:
        result = subprocess.run([exe, *args], env=clean, capture_output=True,
                                timeout=timeout, check=False)
    except (OSError, subprocess.TimeoutExpired):
        raise RuntimeError(f'{Path(exe).name} could not complete; no backup was published') from None
    if result.returncode:
        raise RuntimeError(f'{Path(exe).name} failed ({result.returncode}); no backup was published')
    return result.stdout


# Neon gives the columns of tables made on it a setting of its own (pg_attver) that plain
# PostgreSQL refuses. Only those lines are left out of the restore; the archive is not changed.
NEON_ONLY = re.compile(r'^ALTER TABLE ONLY [^\n]+ ALTER COLUMN [^\n]+ SET \(pg_attver=\d+\);\r?\n', re.M)


def without_neon_settings(sql):
    return NEON_ONLY.sub('', sql)


def verify_restore(archive, env):
    target = restore_env(env)
    psql = env.get('PSQL', 'psql')
    # Refuse any server that already has user tables. This script never drops databases.
    query = "SELECT count(*) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname NOT IN ('pg_catalog','information_schema') AND n.nspname NOT LIKE 'pg_toast%' AND c.relkind IN ('r','p')"
    count = command(psql, ['-X', '-A', '-t', '-v', 'ON_ERROR_STOP=1', '-c', query], target).strip()
    if count != b'0':
        raise RuntimeError('Restore target is not empty; refusing to modify it')
    started = time.monotonic()
    script = Path(archive).with_suffix('.sql')
    try:
        command(env.get('PG_RESTORE', 'pg_restore'),
                ['--no-owner', '--no-acl', '--file=' + str(script), str(archive)], {})
        script.write_text(without_neon_settings(script.read_text(encoding='utf-8')), encoding='utf-8')
        command(psql, ['-X', '-q', '-v', 'ON_ERROR_STOP=1', '--single-transaction', '-f', str(script)], target)
    finally:
        script.unlink(missing_ok=True)
    result = command(psql, ['-X', '-A', '-t', '-v', 'ON_ERROR_STOP=1', '-c',
        "SELECT json_build_object('products',(SELECT count(*) FROM products),'stock',(SELECT count(*) FROM stock),'sales',(SELECT count(*) FROM sales),'sale_items',(SELECT count(*) FROM sale_items),'migrations',(SELECT count(*) FROM schema_migrations))"], target)
    counts = json.loads(result)
    if counts['migrations'] < 2:
        raise RuntimeError('Restored database does not contain the deployed V1 schema')
    return {'seconds': round(time.monotonic() - started, 2), 'counts': counts}


def create_backup(env):
    named = env.get('BACKUP_DATABASE_NAME') or None
    source = connection_env(env.get('BACKUP_DATABASE_URL', ''),
                            test_source=env.get('BACKUP_LOCAL_TEST') == '1', database=named)
    prefix = env.get('BACKUP_FILE_PREFIX') or 'worawat'
    if not FILE_PREFIX.fullmatch(prefix):
        raise ValueError('Backup file prefix must be lower-case letters, digits and dashes')
    recipient = env.get('BACKUP_RECIPIENT', '').strip()
    if not re.fullmatch(r'age1[023456789acdefghjklmnpqrstuvwxyz]{58}', recipient):
        raise ValueError('An age X25519 public recipient is required')
    output = Path(env.get('BACKUP_OUTPUT', 'backup-output')).resolve()
    output.mkdir(parents=True, exist_ok=True)
    if any(output.iterdir()):
        raise RuntimeError('Backup output directory must be empty')
    os.chmod(output, 0o700)
    now = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ')
    encrypted = output / f'{prefix}-{now}.dump.age'
    manifest_path = output / 'manifest.json'
    try:
        with tempfile.TemporaryDirectory(prefix='worawat-backup-', dir=env.get('BACKUP_SCRATCH')) as scratch:
            archive = Path(scratch) / 'database.dump'
            command(env.get('PG_DUMP', 'pg_dump'),
                    ['--format=custom', '--no-owner', '--no-acl', '--lock-wait-timeout=30s',
                     '--file=' + str(archive)], source)
            with archive.open('rb') as stream:
                magic = stream.read(5)
            if magic != b'PGDMP':
                raise RuntimeError('Invalid PostgreSQL custom archive')
            verified = verify_restore(archive, env)
            plain_hash = digest(archive)
            command(env.get('AGE', 'age'), ['--encrypt', '--recipient', recipient,
                    '--output', str(encrypted), str(archive)], {})
            manifest = {'format': 1, 'createdAt': now, 'dumpSha256': plain_hash,
                        'encryptedSha256': digest(encrypted), 'encryptedFile': encrypted.name,
                        'encryptedBytes': encrypted.stat().st_size, 'recipient': recipient,
                        'restoreVerified': verified}
            if named:
                manifest['database'] = named
            manifest_path.write_text(json.dumps(manifest, indent=2), encoding='utf-8')
        return manifest
    except Exception:
        # Only remove exact outputs owned by this invocation; never older archives.
        encrypted.unlink(missing_ok=True)
        manifest_path.unlink(missing_ok=True)
        raise


if __name__ == '__main__':
    try:
        manifest = create_backup(os.environ)
        print(json.dumps({'status': 'verified-and-encrypted', 'file': manifest['encryptedFile'],
                          'restoreSeconds': manifest['restoreVerified']['seconds']}))
    except (ValueError, RuntimeError, OSError, json.JSONDecodeError) as error:
        # Configuration errors above are deliberately secret-free; unexpected OS errors are not.
        print(str(error) if isinstance(error, (ValueError, RuntimeError)) else 'Backup failed; no archive published')
        raise SystemExit(1)
