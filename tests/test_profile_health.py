import hashlib
import json
from pathlib import Path
import runpy
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / 'bin/remnanode-profile-health'
H = runpy.run_path(str(SCRIPT))['main'].__globals__


def hy(port, tag='a'):
    return dict(tag=tag, protocol='hysteria', port=port)


def edge(port=None):
    return dict(tag='b', protocol='vless', port=port,
                listen='127.0.0.1' if port else '/dev/shm/a.socket,0666',
                streamSettings=dict(network='xhttp', xhttpSettings=dict(path='/vpn/')))


def profile(*ins):
    return dict(inbounds=list(ins), outbounds=[dict(protocol='freedom', tag='D')])


class ProfileTest(unittest.TestCase):
    def test_digest_and_installation(self):
        blob = (ROOT / 'setup-remnanode.sh').read_text()
        self.assertIn('PROFILE_HEALTH_SHA256="' + hashlib.sha256(SCRIPT.read_bytes()).hexdigest() + '"', blob)
        self.assertIn('  configure_profile_health\n  verify_node', blob)
        self.assertIn('remnanode-profile-health.timer', blob)
        self.assertIn('profile-health-backup', blob)

    def test_nonstandard_and_multiple_ports(self):
        c = profile(hy(5451), hy(4443, 'b'), dict(protocol='vless', port=4443, tag='c'))
        listeners = H['owned'](101, """
udp UNCONN 0 0 *:5451 *:* users:(("rw-core",pid=101,fd=1))
udp UNCONN 0 0 *:4443 *:* users:(("rw-core",pid=101,fd=2))
tcp LISTEN 0 0 *:4443 *:* users:(("rw-core",pid=1010,fd=3))
""", '')
        self.assertEqual(H['inspect'](c, listeners)['missing'], ['tcp4443'])
        listeners.add(('tcp', '*', 4443))
        self.assertEqual(H['contract'](H['inspect'](c, listeners)),
                         'ready 3 0 4443,5451 4443,5451 0 0 0 0 -')

    def test_duplicate_socket_owner(self):
        q = 'udp UNCONN 0 0 *:5451 *:* users:(("rw-core",pid={},fd=1))\n'
        self.assertFalse(H['owned'](1, q.format(1) + q.format(2), ''))

    def test_api_unknown_and_secret(self):
        c = profile(hy(5451, H['API']))
        self.assertEqual(H['inspect'](c, set())['state'], 'pending')
        c['inbounds'].append(dict(tag='redact', protocol='redact', settings={'key': 'redact'}))
        r = H['inspect'](c, set())
        self.assertEqual(r['state'], 'partial')
        self.assertNotIn('redact', json.dumps(r))

    def test_unix_and_ss_both_required(self):
        c = profile(edge(), dict(tag='ss', protocol='shadowsocks', port=9998, settings={'network': 'tcp,udp'}))
        listeners = H['owned'](2, 'tcp LISTEN 0 1 *:9998 *:* users:((x,pid=2,fd=1))',
                                'u_str LISTEN 0 1 /dev/shm/a.socket 99 * 0 users:((x,pid=2,fd=3))')
        r = H['inspect'](c, listeners)
        self.assertEqual(r['missing'], ['udp9998'])
        self.assertIn('remnanode-xhttp-socket-guard.timer', H['guard_units'](r))
        self.assertNotIn('remnanode-xhttp-socket-guard.timer', H['guard_units'](H['inspect'](profile(hy(90)), set())))

    def test_exact_local_upstream(self):
        target = H['edge_target']
        local = ('tcp', '127.0.0.1', 12345)
        c = profile(edge(12345))
        self.assertEqual(target(c, {local}, '/vpn/', ''), '12345')
        self.assertEqual(target(c, {local}, '/other/', ''), '-')
        self.assertEqual(target(c, set(), '/vpn/', ''), '-')
        self.assertEqual(target(profile(edge(12345), edge(12345)), {local}, '/vpn/', ''), '-')
        public = dict(edge(12345), listen='0.0.0.0')
        self.assertEqual(target(profile(public), {('tcp', '0.0.0.0', 12345)}, '/vpn/', ''), '-')

    def test_only_local_rules_and_first_match(self):
        c = profile(hy(5451), hy(9999, 'b'))
        c['outbounds'].append(dict(tag='via', protocol='shadowsocks', sendThrough='fd00::1',
                                   streamSettings=dict(sockopt=dict(interface='awg-a')),
                                   settings=dict(servers=[dict(address='fd00::2', password='redact')])))
        c['routing'] = dict(rules=[dict(inboundTag=['else'], outboundTag='unknown'),
                                   dict(inboundTag=['a'], outboundTag='D'),
                                   dict(inboundTag=['a', 'b'], outboundTag='via')])
        calls = []
        r = H['inspect'](c, {('udp', '*', 5451), ('udp', '*', 9999)}, lambda spec: calls.append(spec) or False)
        self.assertEqual(calls, [('ip', '-j', '-6', 'route', 'get', 'fd00::2', 'from', 'fd00::1', 'oif', 'awg-a')])
        self.assertEqual([x['routes'] for x in r['paths']], ['direct', 'missing'])
        self.assertNotIn('redact', json.dumps(r))
        self.assertEqual(r['failed_routes'], 1)

    def test_no_guessing_and_no_external_resolution(self):
        c = profile(hy(1111))
        c['outbounds'] = [dict(tag='edge', protocol='vless', settings=dict(vnext=[dict(address='example.test')]))]
        report = H['inspect'](c, {('udp', '*', 1111)}, lambda _: self.fail())
        self.assertEqual(report['state'], 'partial')

    def test_guard_rechecks_and_cooldown(self):
        report = H['inspect'](profile(hy(5451)), {('udp', '*', 5451)})
        calls = []
        with patch.dict(H, stopped=lambda _: True, run=lambda *a: calls.append(a)):
            prev = H['maintain'](report, {}, 2000)
            self.assertFalse(calls)
            prev = H['maintain'](report, prev, 2060)
            H['maintain'](report, prev, 2120)
        self.assertEqual(calls, [('systemctl', 'start', 'remnanode-ssh-peers-pull.timer')])
        for state in ['masked', 'disabled', 'static']:
            with patch.dict(H, run=lambda *a: f'LoadState=loaded\nUnitFileState={state}\nActiveState=inactive'):
                self.assertFalse(H['stopped']('unused'))


class TunnelTest(unittest.TestCase):
    def test_peer_definition(self):
        unit = ('ExecStart=/opt/tokervpn/one/amneziawg-go -f awg-link\n'
                'ExecStartPost=/usr/bin/python3 /opt/tokervpn/two/configure.py awg-link fd42::2\n')
        self.assertEqual(H['pair_spec'](unit, lambda _: 'allowed_ip=fd42::1/128\n'),
                         ('awg-link', 'fd42::2', 'fd42::1'))
        for invalid in ['::/0', 'fd42::3/128', 'fd42:ffff::1/128', 'fd42::1/128\nallowed_ip=fd42::5/128']:
            with self.assertRaises(ValueError):
                H['pair_spec'](unit, lambda _: 'allowed_ip=' + invalid)
        with self.assertRaises(ValueError):
            H['pair_spec'](unit.replace('two', '../../etc'), lambda _: 'allowed_ip=fd42::1/128')

    def test_conflict_idempotency_and_rollback(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            (root / 'tokervpn-one-awg31.service').touch()
            pair = ('awg-one', '10.9.9.1', '10.9.9.2')
            changes = []
            state = ['missing', 'missing', 'missing']
            with patch.dict(H, UNITS=root, active_pair=lambda _: pair, interfaces=dict,
                            route_state=lambda *_: state.pop(0), change_route=lambda a, p: changes.append((a, p))):
                self.assertEqual(H['reconcile_pairs'](True)['errors'], 1)
                self.assertEqual(changes, [('add', pair), ('del', pair)])
                changes.clear()
                state.extend(['ready', 'conflict', 'missing'])
                self.assertEqual(H['reconcile_pairs'](True)['ready'], 1)
                self.assertEqual(H['reconcile_pairs'](True)['conflict'], 1)
                self.assertEqual(H['reconcile_pairs']()['missing'], 1)
                (root / 'tokervpn-two-awg31.service').touch()
                self.assertEqual(H['reconcile_pairs'](True)['conflict'], 2)
                self.assertFalse(changes)

    def test_memory_bound(self):
        command = """source ./setup-remnanode.sh
[[ "$(effective_memory_mib 8192 max 2147483648)" == 2048 ]]
[[ "$(effective_memory_mib 1536 0 max)" == 1536 ]]
[[ -z "$(node_go_limit "$(effective_memory_mib 8192 536870912)")" ]]
ENV_FILE=./tests/test_profile_health.py
sed() { echo 960MiB; }
[[ "$(node_memory_target)" == manual=960MiB ]]
"""
        subprocess.run(['bash', '-c', command], cwd=ROOT, timeout=8, check=True)


class PoolTest(unittest.TestCase):
    def setUp(self):
        self.items = [dict(tag='channel-'+str(n), protocol='hysteria',
                          settings=dict(version=2, address='fd00::2', port=9000),
                          streamSettings=dict(hysteriaSettings=dict(auth='redact'))) for n in range(12)]
        self.source = dict(
            inbounds=[hy(5451)], outbounds=[dict(tag='deny', protocol='blackhole')] + self.items,
            routing=dict(rules=[dict(type='field', port='25', outboundTag='deny'),
                                dict(type='field', inboundTag=['a'], balancerTag='group')],
                         balancers=[dict(tag='group', selector=['channel-'], strategy=dict(type='roundRobin'))]))

    def test_isolated_candidate(self):
        before = json.dumps(self.source)
        trial = H['adaptive_pool'](self.source)
        self.assertEqual(json.dumps(self.source), before)
        self.assertEqual(trial['routing']['rules'][:-1], self.source['routing']['rules'])
        self.assertEqual(trial['outbounds'][:-1], self.source['outbounds'])
        primary, reserve = trial['routing']['balancers']
        self.assertEqual(primary['strategy']['settings']['expected'], 10)
        self.assertEqual(primary['strategy']['type'], 'leastLoad')
        self.assertEqual(primary['fallbackTag'], trial['outbounds'][-1]['tag'])
        self.assertEqual(trial['outbounds'][-1]['protocol'], 'loopback')
        self.assertEqual(trial['routing']['rules'][-1]['inboundTag'],
                         [trial['outbounds'][-1]['settings']['inboundTag']])
        self.assertEqual(reserve['selector'], primary['selector'])
        self.assertEqual(reserve['strategy']['type'], 'roundRobin')
        self.assertNotIn('fallbackTag', reserve)
        self.assertEqual(trial['burstObservatory']['subjectSelector'], primary['selector'])
        self.assertRaises(ValueError, H['adaptive_pool'], trial)
        for obj in [self.source, trial]:
            checks = []
            r = H['inspect'](obj, {('udp', '*', 5451)}, lambda spec: checks.append(spec) or True)
            self.assertEqual((r['state'], r['routing'], len(checks)), ('ready', 'proxy', 1))
            self.assertEqual(r['paths'][0]['proxy_channels'], 12)
            self.assertNotIn('redact', json.dumps(r))

    def test_unrelated_or_ambiguous(self):
        make = H['adaptive_pool']
        self.assertRaises(ValueError, make, self.source, 'http://localhost/')
        self.assertRaises(ValueError, make, dict(self.source, observatory={}))
        self.items[0]['settings']['port'] += 1
        self.assertRaises(ValueError, make, self.source)
        self.items[0]['settings']['port'] -= 1
        self.source['routing']['balancers'][0]['selector'] = ['missing']
        self.assertTrue(H['selected'](self.source, ['a'])[1])
        self.assertRaises(ValueError, make, self.source)

    def test_cycle_and_missing_peer(self):
        trial = H['adaptive_pool'](self.source)
        trial['outbounds'][-1]['settings']['inboundTag'] = 'a'
        self.assertTrue(H['selected'](trial, ['a'])[1])
        trial['routing']['balancers'][0]['fallbackTag'] = 'absent'
        self.assertTrue(H['selected'](trial, ['a'])[1])
        self.items[0]['settings']['address'] = 'fd00::1'
        r = H['inspect'](self.source, {('udp', '*', 5451)}, lambda s: 'fd00::1' not in s)
        self.assertEqual((r['state'], r['routes'], r['failed_routes']), ('degraded', 2, 1))

    def test_pool_counts_and_api_failure(self):
        c = H['adaptive_pool'](self.source)
        c['api'] = dict(services=['RoutingService'])
        c['inbounds'].append(dict(tag=H['API'], listen='@local'))
        for value, expected in [('Selects:\n 1 channel-7\n 2 channel-9', 2),
                                ('Selects:\n', 0), ('unknown result', None),
                                ('Selects:\n 1 redact', None)]:
            with patch.dict(H, run=lambda *a: value):
                self.assertEqual(H['pool_stats'](c), [dict(channels=12, selected=expected)])
        def timeout(*args):
            raise subprocess.TimeoutExpired('runtime', 2)
        with patch.dict(H, run=timeout):
            self.assertIsNone(H['pool_stats'](c)[0]['selected'])
        self.assertEqual(H['pool_stats'](self.source), [])
