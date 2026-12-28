import hashlib
from pathlib import Path
import runpy
import sys
import tempfile
import unittest
from unittest.mock import Mock

BIN = Path(__file__).resolve().parents[1] / 'bin'
sys.path.insert(0, str(BIN))


class AutoTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.panel = '1.1.1.1'  # All network operations are mocked.
        self.body = b'monitor.example.org\n-\nfixture\n'
        pem = b'-----BEGIN PUBLIC KEY-----\nfixture\n-----END PUBLIC KEY-----\n'
        g = self.g = runpy.run_path(str(BIN/'remnanode-ssh-peers-pull'))['maintain'].__globals__
        for key in ('SITE_FILE','TOKEN_FILE','NODE_IP_FILE','NODE_ENV','PUBLIC_KEY','MASTER_MODE'):
            g[key] = root/key
        g.update(PUBLIC_KEY_SHA256=hashlib.sha256(pem).hexdigest(),
                 SITE_SHA256=hashlib.sha256(self.body).hexdigest(),
                 run=Mock(return_value=self.body), write_hooks=Mock(),
                 enroll=Mock(), sync=Mock())
        g['NODE_ENV'].write_bytes(b'SECRET_KEY=test-only\n')
        g['NODE_ENV'].chmod(0o600)
        # Keep all checks except requiring root ownership on the developer machine.
        g['trusted_file'] = lambda p: p.lstat()

    def test_outage_and_recovery(self):
        g = self.g
        g['run'].side_effect = [RuntimeError('timeout'), self.body]
        g['install_auto'](self.panel)
        g['write_hooks'].assert_called_once_with('maintain ' + self.panel)
        g['run'].assert_not_called()
        with self.assertRaises(RuntimeError):
            g['maintain'](self.panel)
        g['enroll'].assert_not_called()
        self.assertFalse(g['SITE_FILE'].exists())
        g['maintain'](self.panel)
        self.assertEqual(g['SITE_FILE'].read_bytes(), self.body)
        self.assertEqual(g['SITE_FILE'].stat().st_mode & 0o777, 0o600)
        self.assertTrue(g['URL'].startswith('https://monitor.example.org/'))
        g['enroll'].assert_called_once_with(b'test-only')
        g['sync'].assert_called_once_with()
        self.assertNotIn('test-only', str(g['run'].call_args_list))
        self.assertEqual(g['run'].call_args.args[1], '-q')

    def test_no_discovery_on_unknown_or_master(self):
        g = self.g
        for ip in ['192.0.2.8', self.panel + '/path']:
            with self.assertRaises(ValueError):
                g['maintain'](ip)
        g['MASTER_MODE'].touch()
        with self.assertRaises(ValueError):
            g['install_auto'](self.panel)
        g['run'].assert_not_called()
        g['write_hooks'].assert_not_called()

    def test_scope_is_narrow_and_cannot_contain_commands_or_tokens(self):
        parse = self.g['parse_scope']
        def result(row):
            return {'ip': self.panel, 'scope': row}
        row = ['multi', 'a'*64, 'b'*64]
        self.assertEqual(parse(result([]), self.panel), 'native')
        self.assertTrue(parse(result(row), self.panel).endswith(' '.join(row)))
        for bad in [None, {}, [1], ['single', 'c'*64, 'a'*64+'\\n'],
                    ['bad', *row[1:]], [*row, 'extra'], [*row, {}, {}, {}]]:
            with self.assertRaises(ValueError):
                parse(result(bad), self.panel)
        for bad in [dict(result(row), token='dummy'), dict(result(row), ip='other')]:
            with self.assertRaises(ValueError):
                parse(bad, self.panel)

    def test_bad_descriptor_refused(self):
        g = self.g
        g['run'].return_value = self.body.replace(b'monitor.', b'other.')
        with self.assertRaises(ValueError):
            g['maintain'](self.panel)
        g['enroll'].assert_not_called()
        g['sync'].assert_not_called()
        self.assertFalse(g['SITE_FILE'].exists())

    def test_existing_site_and_token(self):
        g = self.g
        g['SITE_FILE'].write_bytes(self.body)
        g['SITE_FILE'].chmod(0o600)
        g['TOKEN_FILE'].touch()
        g['NODE_IP_FILE'].touch()
        g['sync'].side_effect = [RuntimeError('timeout'), RuntimeError('returned error: 403'), None]
        with self.assertRaises(RuntimeError):
            g['maintain'](self.panel)
        g['enroll'].assert_not_called()
        g['maintain'](self.panel)
        g['enroll'].assert_called_once_with(b'test-only')
        g['run'].assert_not_called()
        self.assertEqual(g['sync'].call_count, 3)
