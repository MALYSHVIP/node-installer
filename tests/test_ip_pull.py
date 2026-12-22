#!/usr/bin/env python3
import base64
import contextlib
import hashlib
import io
import json
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch as mock_patch

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "bin"))


class PullTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='ip-pull-test-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        module = runpy.run_path(str(REPO / 'bin/remnanode-ssh-peers-pull'))
        self.g = module['sync_locked'].__globals__
        self.g['STATE_FILE'] = self.root / 'state.json'
        self.g['MASTER_MODE'] = self.root / 'no-master-mode'
        self.g['PUBLIC_KEY'] = self.root / 'public.pem'
        self.g['TOKEN_FILE'] = self.root / 'token'
        self.g['NODE_IP_FILE'] = self.root / 'ip'
        self.payload = {'version': 1, 'generation': 10, 'issued_at': int(time.time()) - 1,
                        'expires_at': int(time.time()) + 3600, 'peers': ['1.1.1.1', '8.8.8.8']}
        self.calls = []
        self.g['node_identity'] = lambda: ('1.1.1.1', b'x' * 32)
        self.g['send_ack'] = lambda *a: self.calls.append(('ack', a[-1]))
        self.g['verify_signature'] = lambda payload, signature: json.dumps(payload, sort_keys=True, separators=(',', ':')).encode()
        self.fetch = self.g['fetch_manifest']
        self.g['fetch_manifest'] = lambda *a: json.dumps({'payload': self.payload, 'signature': 'test'}).encode()
        self.g['run'] = lambda *a, **k: self.calls.append((a[1] if len(a) > 1 else a[0], k.get('input_bytes')))
        self.g['trusted_file'] = lambda p: None  # Root ownership is checked separately by installer safety tests.

    def sync(self):
        with contextlib.redirect_stdout(io.StringIO()):
            self.g['sync_locked']()

    def test_new_generation_applies_and_acknowledges(self):
        self.sync()
        self.assertIn(('apply', b'1.1.1.1\n8.8.8.8\n'), self.calls)
        self.assertIn(('install-hooks', None), self.calls)
        self.assertIn(('ack', 'applied'), self.calls)

    def test_signed_large_subnet_is_not_expanded(self):
        self.payload['peer_networks'] = ['62.0.0.0/8']
        self.sync()
        self.assertIn(('apply', b'1.1.1.1\n8.8.8.8\n62.0.0.0/8\n'), self.calls)
        state = json.loads(self.g['STATE_FILE'].read_text())
        self.assertEqual(state['peer_networks'], ['62.0.0.0/8'])
        self.calls.clear()
        self.payload.update(generation=11, peer_networks=[])
        self.sync()
        self.assertIn(('apply', b'1.1.1.1\n8.8.8.8\n'), self.calls)

    def test_invalid_subnet_is_rejected_before_application(self):
        self.payload['peer_networks'] = ['0.0.0.0/0']
        with self.assertRaises(ValueError):
            self.sync()
        self.assertEqual(self.calls, [])

    def test_same_generation_is_verified_without_reapply(self):
        self.sync(); self.calls.clear(); self.sync()
        self.assertIn(('verify', None), self.calls)
        self.assertFalse(any(c[0] == 'apply' for c in self.calls))

    def test_same_generation_repairs_missing_runtime_rules(self):
        self.sync(); self.calls.clear()
        original = self.g['run']
        def missing(*a, **k):
            if a[1] == 'verify':
                raise RuntimeError('missing runtime')
            return original(*a, **k)
        self.g['run'] = missing; self.sync()
        self.assertTrue(any(c[0] == 'apply' for c in self.calls))

    def test_older_generation_is_refused(self):
        self.sync(); self.calls.clear(); self.payload['generation'] -= 1
        with self.assertRaisesRegex(ValueError, 'rollback'):
            self.sync()
        self.assertEqual(self.calls, [])

    def test_generation_collision_is_refused(self):
        self.sync(); self.payload['expires_at'] += 1
        with self.assertRaisesRegex(ValueError, 'collision'):
            self.sync()

    def test_expired_list_is_refused(self):
        self.payload['expires_at'] = int(time.time()) - 1
        with self.assertRaises(ValueError):
            self.sync()

    def test_removed_self_is_refused(self):
        self.payload['peers'] = ['8.8.8.8', '9.9.9.9']
        with self.assertRaises(ValueError):
            self.sync()

    def test_private_peers_are_refused(self):
        self.payload['peers'].append('192.168.0.1')
        with self.assertRaises(ValueError):
            self.sync()

    def test_duplicate_peers_are_refused(self):
        self.payload['peers'].append('1.1.1.1')
        with self.assertRaises(ValueError):
            self.sync()

    def test_real_ed25519_signature_and_tamper(self):
        subprocess.run(['openssl', 'genpkey', '-algorithm', 'ED25519', '-out', str(self.root / 'key.pem')], check=True, capture_output=True)
        pub = subprocess.check_output(['openssl', 'pkey', '-in', str(self.root / 'key.pem'), '-pubout'])
        self.g['PUBLIC_KEY'].write_bytes(pub)
        self.g['PUBLIC_KEY_SHA256'] = hashlib.sha256(pub).hexdigest()
        canonical = json.dumps(self.payload, sort_keys=True, separators=(',', ':')).encode()
        (self.root / 'payload').write_bytes(canonical)
        sig = subprocess.check_output(['openssl', 'pkeyutl', '-sign', '-rawin', '-inkey', str(self.root / 'key.pem'), '-in', str(self.root / 'payload')])
        fresh = runpy.run_path(str(REPO / 'bin/remnanode-ssh-peers-pull'))
        g = fresh['verify_signature'].__globals__
        g['PUBLIC_KEY'] = self.g['PUBLIC_KEY']; g['PUBLIC_KEY_SHA256'] = self.g['PUBLIC_KEY_SHA256']
        # These generated test files are owned by the CI user; the production path remains root-only.
        g['trusted_file'] = lambda p: None
        self.assertEqual(g['verify_signature'](self.payload, base64.b64encode(sig)), canonical)
        tampered = {**self.payload, 'generation': 11}
        with self.assertRaises(RuntimeError):
            g['verify_signature'](tampered, base64.b64encode(sig))

    def test_compact_transition_and_recovery(self):
        g=runpy.run_path(str(REPO / 'bin/remnanode-ssh-peers-pull'))['fetch_manifest'].__globals__
        g['STATE_FILE']=self.g['STATE_FILE']
        def wire(p):
            return (json.dumps({'payload':p,'signature':'example'},sort_keys=True,separators=(',',':'))+'\n').encode()
        before=wire(dict(self.payload,panel_peers=[*self.payload['peers'],'2606:4700:4700::1111'],peer_networks=[]))
        new=['1.1.1.1','9.9.9.9']
        after=wire(dict(self.payload,generation=11,peers=new,panel_peers=[*new,'2606:4700:4700::1111'],peer_networks=['8.8.8.0/24']))
        target=hashlib.sha256(after).hexdigest()
        base=hashlib.sha256(before).hexdigest()
        patch={'base':base,'target':target,'meta':{k:v for k,v in self.payload.items() if k!='peers'},
               'delta':{'peers':[['9.9.9.9'],['8.8.8.8']],'panel_peers':'peers',
                        'peer_networks':[['8.8.8.0/24'],[]]},'signature':'example'}
        patch['meta']['generation']=11
        calls=[]
        def fetch(ip, token, last=None):
            calls.append(last)
            if last==target:return json.dumps({'same':target}).encode()
            return json.dumps(patch).encode() if last else after
        g['fetch_wire']=fetch
        g['cache_manifest'](before)
        self.assertEqual(g['fetch_manifest']('1.1.1.1',b''),after)
        self.assertEqual(calls,[base])
        patch['delta']['peers'][0]=[]
        self.assertEqual(g['fetch_manifest']('1.1.1.1',b''),after)
        self.assertEqual(calls[-2:],[base,None])
        g['cache_manifest'](after)
        self.assertEqual(g['fetch_manifest']('1.1.1.1',b''),after)
        self.assertEqual(calls[-1],target)
        self.assertEqual(g['snapshot_path']().stat().st_mode & 0o777,0o600)

    def test_site_is_private_and_contains_no_pool(self):
        g = self.g
        site = g['SITE_FILE'] = self.root / 'site'
        body = 'node.example.com\n-\nfixture\n'
        pem = b'-----BEGIN PUBLIC KEY-----\nfixture\n-----END PUBLIC KEY-----\n'
        g['PUBLIC_KEY_SHA256'] = hashlib.sha256(pem).hexdigest()
        self.assertIsNone(g['URL'])
        with self.assertRaises(FileNotFoundError):
            g['load_site']()
        site.write_text(body)
        site.chmod(0o644)
        with self.assertRaises(ValueError):
            g['load_site']()
        site.chmod(0o600)
        for malformed in (body + 'extra\n', body[:-1], body.replace('fixture', 'other'),
                          body.replace('node.', 'https://node.'), body.replace('node.', 'u@node.'),
                          body.replace('-', '127.0.0.1'), body.replace('-', '0.0.0.0/0')):
            site.write_text(malformed)
            with self.assertRaises(ValueError):
                g['load_site']()
            self.assertIsNone(g['URL'])
        site.write_text(body)
        g['PUBLIC_KEY'].write_bytes(b'wrong')
        with self.assertRaises(ValueError):
            g['load_site']()
        g['PUBLIC_KEY'].write_bytes(pem)
        g['load_site']()
        self.assertEqual(g['PUBLIC_KEY_PEM'], pem)
        for key, script in (('URL','manifest'), ('ENROLL_URL','enroll'), ('ACK_URL','ack')):
            self.assertEqual(g[key], 'https://node.example.com/api/ssh-peers/' + script + '.php')

    def test_late_activation_preserves_existing_registration(self):
        g = self.g
        events = []
        g.update(NODE_ENV=self.root / '.env', enroll=lambda raw: events.append(raw),
                 install_hooks=lambda: events.append('hooks'), sync=lambda: events.append('sync'))
        g['NODE_ENV'].write_bytes(b'SECRET_KEY=synthetic\n')
        g['NODE_ENV'].chmod(0o644)
        with self.assertRaises(ValueError):
            g['activate']()
        g['NODE_ENV'].chmod(0o600)
        g['activate']()
        self.assertEqual(events, [b'synthetic', 'hooks', 'sync'])
        events.clear()
        g['TOKEN_FILE'].write_text('registered')
        g['NODE_IP_FILE'].write_text('registered')
        g['NODE_ENV'].unlink()
        g['activate']()
        self.assertEqual(events, ['hooks','sync'])

    def test_oversized_transition_retries_authenticated_full_request(self):
        g = runpy.run_path(str(REPO / 'bin/remnanode-ssh-peers-pull'))['fetch_manifest'].__globals__
        g['STATE_FILE'] = self.g['STATE_FILE']
        g['URL'] = 'https://monitor.example.com/api/ssh-peers/manifest.php'
        previous = b'{"payload":{},"signature":"cached"}\n'
        g['cache_manifest'](previous)
        responses = [subprocess.CompletedProcess([], 63, b'', b'limit'),
                     subprocess.CompletedProcess([], 0, b'legacy-full', b'')]
        with mock_patch('subprocess.run', side_effect=responses) as run:
            self.assertEqual(g['fetch_manifest']('1.1.1.1', b'x' * 32), b'legacy-full')
        self.assertEqual(run.call_count, 2)
        first, retry = (call.args[0] for call in run.call_args_list)
        self.assertIn('X-Peer-Base: ' + hashlib.sha256(previous).hexdigest(), first)
        self.assertFalse(any(arg.startswith('X-Peer-Base:') for arg in retry))
        for request in (first, retry):
            self.assertIn('X-Peer-Ip: 1.1.1.1', request)
            self.assertTrue(any(h.startswith('X-Peer-Time: ') for h in request))
            self.assertTrue(any(h.startswith('X-Peer-Auth: ') for h in request))

    def test_unusable_snapshot_and_bad_base_retry_full(self):
        full = b'{"payload":{},"signature":"full"}\n'
        for old, wrong_base in ((b'{"payload":[]}', False), (full, True)):
            with self.subTest(wrong_base=wrong_base):
                self.g['cache_manifest'](old)
                calls = []
                def wire(ip, token, base=None):
                    calls.append(base)
                    if base is None:
                        return full
                    return json.dumps({'base': '0' * 64 if wrong_base else base,
                                       'meta': {}, 'delta': {}, 'signature': 'test'}).encode()
                self.g['fetch_wire'] = wire
                self.assertEqual(self.fetch('1.1.1.1', b''), full)
                self.assertEqual(calls, [hashlib.sha256(old).hexdigest(), None])

    def test_same_rechecks_payload_and_repairs_permissions_and_rules(self):
        self.sync()
        path = self.g['snapshot_path']()
        previous = path.read_bytes()
        path.chmod(0o644)
        self.calls.clear()
        self.g['fetch_manifest'] = self.fetch
        self.g['fetch_wire'] = lambda ip, token, base: json.dumps({'same': base}).encode()
        execute = self.g['run']
        def missing(*args, **kwargs):
            execute(*args, **kwargs)
            if args[1] == 'verify':
                raise RuntimeError('missing runtime')
        self.g['run'] = missing
        self.sync()
        self.assertEqual([x[0] for x in self.calls], ['verify', 'apply', 'install-hooks', 'ack'])
        self.assertEqual(path.stat().st_mode & 0o777, 0o600)
        self.assertEqual(path.read_bytes(), previous)
        self.calls.clear()
        def bad_signature(*args):
            raise ValueError('bad signature')
        self.g['verify_signature'] = bad_signature
        with self.assertRaisesRegex(ValueError, 'bad signature'):
            self.sync()
        self.assertEqual(self.calls, [])

    def test_lost_snapshot_does_not_reset_rollback_floor(self):
        self.sync()
        self.g['snapshot_path']().unlink()
        state = self.g['STATE_FILE'].read_bytes()
        self.calls.clear()
        self.g['fetch_manifest'] = self.fetch
        def legacy(ip, token):
            old = dict(self.payload, generation=self.payload['generation'] - 1)
            return json.dumps({'payload': old, 'signature': 'old'}).encode()
        self.g['fetch_wire'] = legacy
        with self.assertRaisesRegex(ValueError, 'rollback'):
            self.sync()
        self.assertEqual(self.calls, [])
        self.assertEqual(self.g['STATE_FILE'].read_bytes(), state)
        self.assertFalse(self.g['snapshot_path']().exists())

    def test_failed_apply_does_not_replace_snapshot(self):
        self.sync()
        path=self.g['snapshot_path']()
        before=path.read_bytes()
        self.payload['generation']+=1
        self.g['run']=lambda *args,**kwargs: (_ for _ in ()).throw(RuntimeError('apply failed'))
        with self.assertRaises(RuntimeError):self.sync()
        self.assertEqual(path.read_bytes(),before)
        self.assertEqual(self.calls[-1],('ack','error'))


if __name__ == '__main__':
    unittest.main()
