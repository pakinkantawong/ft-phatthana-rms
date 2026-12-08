import importlib.util
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('cloud_backup', Path(__file__).with_name('cloud_backup.py'))
backup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(backup)


class BackupSafetyTests(unittest.TestCase):
    def test_wrong_cloud_host_and_owner_credentials_are_rejected(self):
        for url in ['postgres://owner:secret@' + backup.SOURCE_HOST + '/db',
                    'postgres://worawat_backup:secret@other.example/db',
                    'postgres://worawat_backup:secret@127.0.0.1/db']:
            with self.assertRaises(ValueError):
                backup.connection_env(url)

    def test_url_options_cannot_disable_tls(self):
        env = backup.connection_env('postgres://worawat_backup:p%40ss@' + backup.SOURCE_HOST + '/db?sslmode=disable')
        self.assertEqual(env['PGSSLMODE'], 'verify-full')
        self.assertEqual(env['PGPASSWORD'], 'p@ss')

    def test_another_database_keeps_the_approved_host_role_and_tls(self):
        url = 'postgres://worawat_backup:secret@' + backup.SOURCE_HOST + '/neondb?sslmode=disable'
        env = backup.connection_env(url, database='ftphatthana')
        self.assertEqual([env['PGDATABASE'], env['PGHOST'], env['PGUSER'], env['PGSSLMODE']],
                         ['ftphatthana', backup.SOURCE_HOST, 'worawat_backup', 'verify-full'])
        self.assertEqual(backup.connection_env(url)['PGDATABASE'], 'neondb')
        for bad in ['', 'x', 'Bad', 'a;b', 'a b', '../x', 'a' * 40]:
            with self.assertRaises(ValueError):
                backup.connection_env(url, database=bad)
        # Naming a database never opens another host or another role.
        with self.assertRaises(ValueError):
            backup.connection_env('postgres://owner:secret@' + backup.SOURCE_HOST + '/neondb', database='ftphatthana')

    def test_named_database_gets_its_own_archive_name_and_the_default_is_unchanged(self):
        def run(extra):
            with tempfile.TemporaryDirectory() as directory:
                seen = {}

                def fake(exe, args, env, **_):
                    if exe == 'pg_dump':
                        seen['database'] = env['PGDATABASE']
                        Path(next(a[7:] for a in args if a.startswith('--file='))).write_bytes(b'PGDMPfake')
                    if exe == 'age':
                        Path(args[args.index('--output') + 1]).write_bytes(b'encrypted')
                env = {'BACKUP_DATABASE_URL': 'postgres://worawat_backup:secret@' + backup.SOURCE_HOST + '/neondb',
                       'BACKUP_RECIPIENT': 'age1' + 'q' * 58, 'BACKUP_OUTPUT': directory, **extra}
                with patch.object(backup, 'command', side_effect=fake), \
                        patch.object(backup, 'verify_restore', return_value={'seconds': 1, 'counts': {}}):
                    manifest = backup.create_backup(env)
                return seen['database'], manifest, sorted(p.name for p in Path(directory).iterdir())
        database, manifest, files = run({})
        self.assertEqual(database, 'neondb')
        self.assertTrue(manifest['encryptedFile'].startswith('worawat-'))
        self.assertNotIn('database', manifest)
        self.assertEqual(files, ['manifest.json', manifest['encryptedFile']])
        database, manifest, files = run({'BACKUP_DATABASE_NAME': 'ftphatthana', 'BACKUP_FILE_PREFIX': 'ftphatthana'})
        self.assertEqual(database, 'ftphatthana')
        self.assertTrue(manifest['encryptedFile'].startswith('ftphatthana-'))
        self.assertEqual(manifest['database'], 'ftphatthana')
        with self.assertRaises(ValueError):
            run({'BACKUP_FILE_PREFIX': '../x'})

    def test_cloud_restore_is_forbidden(self):
        with self.assertRaises(ValueError):
            backup.restore_env({'RESTORE_HOST': backup.SOURCE_HOST, 'RESTORE_PASSWORD': 'secret'})

    def test_nonempty_restore_target_is_never_modified(self):
        with patch.object(backup, 'command', return_value=b'13\n') as call:
            with self.assertRaises(RuntimeError):
                backup.verify_restore(Path('archive'), {'RESTORE_PASSWORD': 'secret'})
            self.assertEqual(call.call_count, 1)

    def test_neon_only_column_settings_are_left_out_of_the_restore_alone(self):
        sql = ('CREATE TABLE public.store_qrs (id uuid NOT NULL);\n'
               'ALTER TABLE ONLY public.store_qrs ALTER COLUMN id SET (pg_attver=137594504);\r\n'
               'ALTER TABLE ONLY public.store_qrs ALTER COLUMN id SET (n_distinct=5);\n'
               'COPY public.notes (body) FROM stdin;\nSET (pg_attver=1);\n\\.\n')
        self.assertEqual(backup.without_neon_settings(sql),
                         'CREATE TABLE public.store_qrs (id uuid NOT NULL);\n'
                         'ALTER TABLE ONLY public.store_qrs ALTER COLUMN id SET (n_distinct=5);\n'
                         'COPY public.notes (body) FROM stdin;\nSET (pg_attver=1);\n\\.\n')

    def test_restore_runs_the_cleaned_sql_on_the_isolated_server_and_removes_it(self):
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / 'database.dump'
            calls = []

            def fake(exe, args, env):
                calls.append((exe, list(args), env.get('PGHOST')))
                if exe == 'pg_restore':
                    Path(next(a[7:] for a in args if a.startswith('--file='))).write_text(
                        'CREATE TABLE t (id int);\n'
                        'ALTER TABLE ONLY public.t ALTER COLUMN id SET (pg_attver=7);\n', encoding='utf-8')
                    return b''
                if '-f' in args:
                    script = Path(args[args.index('-f') + 1])
                    self.assertEqual(script.read_text(encoding='utf-8'), 'CREATE TABLE t (id int);\n')
                    return b''
                if len(calls) == 1:
                    return b'0\n'
                return b'{"products":0,"stock":0,"sales":0,"sale_items":0,"migrations":37}'

            with patch.object(backup, 'command', side_effect=fake):
                result = backup.verify_restore(archive, {'RESTORE_PASSWORD': 'secret', 'PSQL': 'psql'})
            self.assertEqual(result['counts']['migrations'], 37)
            restore = next(c for c in calls if c[0] == 'pg_restore')
            self.assertIsNone(restore[2], 'pg_restore only writes a file; it reaches no server')
            self.assertTrue(any(c[0] == 'psql' and '-f' in c[1] and c[2] == 'restore' for c in calls))
            self.assertEqual(list(Path(directory).iterdir()), [])

    def test_subprocess_error_does_not_expose_secret(self):
        with patch.object(backup.subprocess, 'run', return_value=type('Result', (), {'returncode': 1, 'stderr': b'password=secret'})()):
            with self.assertRaisesRegex(RuntimeError, 'failed') as caught:
                backup.command('pg_dump', [], {'PGPASSWORD': 'secret'})
            self.assertNotIn('secret', str(caught.exception))

    def test_failed_restore_publishes_no_archive(self):
        with tempfile.TemporaryDirectory() as directory:
            def fake(exe, args, env):
                if exe == 'pg_dump':
                    Path(next(a[7:] for a in args if a.startswith('--file='))).write_bytes(b'PGDMPfake')
            env = {'BACKUP_DATABASE_URL': 'postgres://worawat_backup:secret@'+backup.SOURCE_HOST+'/db',
                   'BACKUP_RECIPIENT': 'age1'+'q'*58, 'BACKUP_OUTPUT': directory}
            with patch.object(backup, 'command', side_effect=fake), patch.object(backup, 'verify_restore', side_effect=RuntimeError('restore failed')):
                with self.assertRaises(RuntimeError):
                    backup.create_backup(env)
            self.assertEqual(list(Path(directory).iterdir()), [])


if __name__ == '__main__':
    unittest.main()
