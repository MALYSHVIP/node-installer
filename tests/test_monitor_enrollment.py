#!/usr/bin/env python3
"""Certificate proof validation, with synthetic credentials and no live endpoints."""
import base64
import hashlib
import runpy
import sys
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
IP = '8.8.8.8'
TOKEN = '12' * 32


def run(*args, data=None):
    return subprocess.run(args, input=data, capture_output=True, check=True).stdout


class EnrollmentTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix='enroll-fixture-')
        cls.root = Path(cls.temp.name)
        for name in ('ca', 'other'):
            run('openssl', 'req', '-x509', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256',
                '-nodes', '-keyout', str(cls.root / (name + '.key')), '-out', str(cls.root / (name + '.pem')),
                '-days', '1', '-subj', '/CN=Enrollment test CA')
        run('openssl', 'req', '-new', '-newkey', 'ec', '-pkeyopt', 'ec_paramgen_curve:P-256',
            '-nodes', '-keyout', str(cls.root / 'node.key'), '-out', str(cls.root / 'node.csr'),
            '-subj', '/CN=Enrollment test node')
        (cls.root / 'ext').write_text('basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\n')
        run('openssl', 'x509', '-req', '-in', str(cls.root / 'node.csr'), '-CA', str(cls.root / 'ca.pem'),
            '-CAkey', str(cls.root / 'ca.key'), '-CAcreateserial', '-days', '1',
            '-extfile', str(cls.root / 'ext'), '-out', str(cls.root / 'node.pem'))
        cls.cert = (cls.root / 'node.pem').read_text()

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def request(self, method='GET', data=None, ip=IP, peers=None, ca='ca.pem', raw=None, scope=False):
        script = "define('REMNANODE_ENROLL_LIBRARY_ONLY', true);require $argv[1];$x=json_decode(stream_get_contents(STDIN),true);echo json_encode(enrollmentReply($x['server'],$x['body'],$x['tokens'],$x['peers'],$argv[2],$argv[3]));"
        body = raw if raw is not None else json.dumps(data) if data is not None else ''
        value = {'server': {'REQUEST_METHOD': method, 'HTTP_X_NODE_SCOPE': '1' if scope else '', 'REMOTE_ADDR': ip, 'HTTP_X_FORWARDED_FOR': IP},
                 'body': body, 'tokens': {IP: TOKEN}, 'peers': peers if peers is not None else [IP]}
        return json.loads(run('php', '-r', script, str(REPO / 'monitor/enroll.php'), str(self.root / ca), str(self.root / "registry.json"),
                              data=json.dumps(value).encode()))

    def payload(self, scope=False):
        status, challenge = self.request(scope=scope)
        self.assertEqual(status, 200)
        purpose = 'node-scope-v1' if scope else 'node-enroll-v1'
        signed = '{purpose}\n{ip}\n{time}\n{nonce}\n{challenge}'.format(**dict(challenge, purpose=purpose)).encode()
        proof = run('openssl', 'dgst', '-sha256', '-sign', str(self.root / 'node.key'), data=signed)
        return {**challenge, 'certificate': self.cert, 'proof': base64.b64encode(proof).decode()}

    def test_private_scopes(self):
        file = self.root / "registry.json"
        key = hashlib.sha256(IP.encode()).hexdigest()
        row = ['multi', 'b'*64, 'c'*64]
        file.write_text(json.dumps({key: row, 'other': ['unrelated']}))
        self.assertNotIn('scope', self.request(scope=True)[1])
        data = self.payload(scope=True)
        self.assertEqual(self.request('POST', data, scope=True), [200, {'ip': IP, 'scope': row}])
        self.assertEqual(self.request('POST', data)[0], 403)
        self.assertEqual(self.request('POST', self.payload(), scope=True)[0], 403)
        self.assertEqual(self.request('POST', data, scope=True, peers=[])[0], 403)
        file.write_text('{}')
        self.assertEqual(self.request('POST', data, scope=True)[1]['scope'], [])
        file.write_text(json.dumps({key: ['multi', 'invalid', 'c'*64]}))
        self.assertEqual(self.request('POST', data, scope=True)[0], 503)

    def test_receiver_and_php_scope_protocol(self):
        sys.path.insert(0, str(REPO/'bin'))
        try:
            receiver = runpy.run_path(str(REPO/'bin/remnanode-ssh-peers-pull'))['enroll']
        finally:
            sys.path.pop(0)
        row = ['single', 'c'*64, 'd'*64]
        identity = hashlib.sha256(IP.encode()).hexdigest()
        (self.root/'registry.json').write_text(json.dumps({identity: row}))
        def https(*args, input_bytes=None, **kw):
            self.assertIn('X-Node-Scope: 1', args)
            if input_bytes:
                self.assertNotIn(b'PRIVATE KEY', input_bytes)
                self.assertNotIn(b'nodeKeyPem', input_bytes)
            status, value = self.request('POST' if input_bytes else 'GET',
                                         raw=input_bytes.decode() if input_bytes else '', scope=True)
            self.assertEqual(status, 200)
            self.assertNotIn('token', value)
            return json.dumps(value).encode()
        receiver.__globals__.update(https=https, TOKEN_FILE=self.root/'unused-token',
                                   NODE_IP_FILE=self.root/'unused-ip')
        secret = base64.b64encode(json.dumps({'nodeCertPem': self.cert,
                                  'nodeKeyPem': (self.root/'node.key').read_text()}).encode())
        self.assertEqual(receiver(secret, scope_only=True), ' '.join([identity, *row]))
        self.assertFalse((self.root/'unused-token').exists())
        self.assertFalse((self.root/'unused-ip').exists())

    def test_legacy_monitor_receives_no_scope_proof(self):
        sys.path.insert(0, str(REPO/'bin'))
        try:
            receiver = runpy.run_path(str(REPO/'bin/remnanode-ssh-peers-pull'))['enroll']
        finally:
            sys.path.pop(0)
        calls = []
        def legacy(*args):
            calls.append(args)
            return json.dumps(self.request()[1]).encode()
        receiver.__globals__.update(https=legacy)
        synthetic = base64.b64encode(json.dumps({'nodeCertPem': 'fixture', 'nodeKeyPem': 'fixture'}).encode())
        self.assertEqual(receiver(synthetic, scope_only=True), 'legacy')
        self.assertEqual(len(calls), 1)

    def test_valid_proof(self):
        status, value = self.request('POST', self.payload())
        self.assertEqual(status, 200)
        self.assertEqual(value['token'], TOKEN)
        self.assertEqual(value['ip'], IP)

    def test_unknown_source_cannot_enroll(self):
        self.assertEqual(self.request(ip='1.1.1.1')[0], 403)

    def test_forwarded_header_cannot_replace_source(self):
        self.assertEqual(self.request('POST', self.payload(), ip='1.1.1.1')[0], 403)

    def test_removed_peer_cannot_enroll(self):
        self.assertEqual(self.request('POST', self.payload(), peers=[])[0], 403)

    def test_wrong_ca(self):
        self.assertEqual(self.request('POST', self.payload(), ca='other.pem')[0], 403)

    def test_invalid_proof(self):
        data = self.payload(); data['proof'] = base64.b64encode(b'wrong').decode()
        self.assertEqual(self.request('POST', data)[0], 403)

    def test_changed_ip(self):
        data = self.payload(); data['ip'] = '1.1.1.1'
        self.assertEqual(self.request('POST', data)[0], 403)

    def test_changed_nonce(self):
        data = self.payload(); data['nonce'] = '00' * 32
        self.assertEqual(self.request('POST', data)[0], 403)

    def test_expired_challenge(self):
        data = self.payload(); data['time'] = '1000000000'
        self.assertEqual(self.request('POST', data)[0], 403)

    def test_invalid_certificate(self):
        data = self.payload(); data['certificate'] = 'invalid'
        self.assertEqual(self.request('POST', data)[0], 403)

    def test_body_limit(self):
        self.assertEqual(self.request('POST', raw='x' * 16385)[0], 413)

    def test_wrong_method(self):
        self.assertEqual(self.request('DELETE')[0], 405)


if __name__ == '__main__':
    unittest.main()
