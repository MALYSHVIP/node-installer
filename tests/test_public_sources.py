"""Reject deployment data before release. Diagnostics never echo an offending value."""
import base64
import gzip
import ipaddress
from pathlib import Path
import re
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]
# Only dependency services, connectivity probes and documented deny rules.
SERVICES = set("""
github.com api.github.com raw.githubusercontent.com codeload.github.com ghcr.io
archive.ubuntu.com security.ubuntu.com deb.debian.org get.docker.com download.docker.com
proxy.golang.org acme-staging-v02.api.letsencrypt.org acme-v02.api.letsencrypt.org
www.spamhaus.org ifconfig.me api.ipify.org ipinfo.io ipv4.icanhazip.com
checkip.amazonaws.com ipv4-internet.yandex.net ipv6-internet.yandex.net ip.mail.ru
trace-flow.ru tracker-api.vk-analytics.ru sdk-api.apptracer.ru zapret.lovit.ru
web-sp01.tut.net lovit.ru lk.lovit.ru www.gosuslugi.ru relay-api.eu.2gis.com
mobileproxy.passport.yandex.net evil.com
""".split())
# Public resolvers, test networks and the documented address-block policy.
INFRA = set("""
1.0.0.1 1.1.1.1 149.112.112.112 208.67.220.220 208.67.222.222
77.88.8.1 77.88.8.8 8.8.4.4 8.8.8.0 8.8.8.8 9.9.9.9
95.131.144.54 62.0.0.0 2606:4700:4700::1111
""".split())
DOMAINS = re.compile(r'(?i)(?<![\w.-])(?:[a-z0-9][a-z0-9-]*\.)+'
                     r'(?:com|net|org|io|ru|co|dev|eu|me|cloud|app|site|biz|info|su|pro|vip|xyz|shop|kz|nl|uk|de|us|it|fr|pl|in|cc|ai|gg|by|top|tech|pw|click|live|online|icu|host|cn|tv|cz|ca|jp|ch|to|vps|zone|space|one|club|digital|link|work|fun|today|world|asia|team|help|moscow|page|store|sbs|lol|best|software)(?![\w.-])')
IPS = re.compile(r'(?<![\d.])(?:\d{1,3}\.){3}\d{1,3}(?![\d.])|(?<![\w:])(?:[a-fA-F0-9]{0,4}:){2,7}[a-fA-F0-9]{0,4}(?![\w:])')
SENSITIVE = re.compile(r'-----BEGIN (?:OPENSSH |RSA |EC |ENCRYPTED )?PRIVATE KEY-----'
                       r'|(?<!\w)eyJ[a-zA-Z0-9_+/=-]{120,}'
                       r'|(?:github_pat_|ghp_)[A-Za-z0-9_]{24,}'
                       r'|(?m:^[a-f0-9]{64} [a-f0-9]{64} [a-f0-9]{64}$)'
                       r'|/Users' r'/[^/\s]+/|https?://[^/\s]+:[^/\s]+@')
SAMPLES = ('example.com', 'example.net', 'example.org')


def risk(text):
    if SENSITIVE.search(text):
        return 'credential, local path or binding'
    for host in DOMAINS.findall(text.lower()):
        if host not in SERVICES and not any(host == x or host.endswith('.'+x) for x in SAMPLES):
            return 'unreviewed hostname'
    for value in IPS.findall(text):
        try:
            address = ipaddress.ip_address(value)
        except ValueError:
            continue
        if isinstance(address, ipaddress.IPv6Address) and address.is_reserved:
            continue
        if address.is_global and not address.is_multicast and str(address) not in INFRA:
            return 'unreviewed address'
    return None


class PublicSources(unittest.TestCase):
    def test_synthetic_detection(self):
        for example in ('198.51.' + '101.17', '2001:' + '4860:' + '1234:' + ':abcd',
                        'unexpected.' + 'org', '-----BEGIN ' + 'PRIVATE KEY-----',
                        'eyJ' + 'a'*256, ' '.join(['a'*64]*3)):
            self.assertTrue(risk(example))
        self.assertIsNone(risk('node.example.org 192.0.2.1 2001:db8::1'))

    def test_public_sources(self):
        if (ROOT/'.git').exists() and shutil.which('git'):
            out = subprocess.check_output(['git', '-c', 'safe.directory='+str(ROOT),
                                           'ls-files', '-z'], cwd=ROOT)
            paths = [ROOT / x.decode() for x in out.split(b'\0') if x]
        else:
            paths = [p for p in ROOT.rglob('*') if p.is_file() and '__pycache__' not in p.parts and '.git' not in p.parts]
        self.assertIn(ROOT/'setup-remnanode.sh', paths)
        for path in paths:
            self.assertFalse(path.is_symlink())
            self.assertNotIn(path.suffix.lower(), {'.pem', '.key', '.p12', '.pfx'})
            self.assertFalse(path.name.startswith('.env'))
            text = path.read_text()
            parts = [text]
            for data in re.findall(r'(?m)^[A-Z_0-9]+_B64="([A-Za-z0-9+/=]{90,})"', text):
                blob = base64.b64decode(data, validate=True)
                if blob.startswith(b'\x1f\x8b'):
                    blob = gzip.decompress(blob)
                parts.append(blob.decode())
            for value in parts:
                problem = risk(value)
                if problem:
                    self.fail(f'{problem} in source file #{paths.index(path)+1}')

    def test_no_static_selection(self):
        script = (ROOT/'setup-remnanode.sh').read_text()
        for name in ('profile_scope_bindings()', 'PROFILE_SCOPE_ADDRESS_SHA256=',
                     'COMPARISON_ONLY_ADDRESS=', 'COMPARISON_ONLY_PIN='):
            self.assertNotIn(name, script)
        receiver = (ROOT/'bin/remnanode-ssh-peers-pull').read_text()
        self.assertNotRegex(receiver, r'(?m)^PANEL_SHA256\s*=')
        for template in ('tokervpn-profile-scope.cjs', 'tokervpn-profile-multi.cjs'):
            self.assertIn('__NODE_PIN__', (ROOT/'bin'/template).read_text())
        watch = (ROOT/'bin/remnanode-transport-watch').read_text()
        self.assertNotRegex(watch, r'[0-9a-f]{64}')
