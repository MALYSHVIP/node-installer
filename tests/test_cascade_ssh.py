import copy
import importlib.util
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

spec = importlib.util.spec_from_file_location('routes', Path(__file__).resolve().parents[1] / 'monitor/cascade_ssh.py')
r = importlib.util.module_from_spec(spec)
spec.loader.exec_module(r)


class RouteTests(unittest.TestCase):
    def setUp(self):
        self.guard = dict(type='field', ip=['geoip:private'], outboundTag='deny')
        self.direct = dict(type='field', ip=['geoip:ru'], outboundTag='local')
        self.exit = dict(type='field', inboundTag=['cascade'], outboundTag='relay')
        self.cfg = dict(routing=dict(rules=[self.guard, self.direct, self.exit]),
                        outbounds=[dict(tag='deny', protocol='blackhole'), dict(tag='local', protocol='freedom'),
                                   dict(tag='relay', protocol='shadowsocks')])
        self.ips = ['1.1.1.1/32', '8.8.8.0/24']

    def test_scoped_add_remove_no_churn(self):
        orig = copy.deepcopy(self.cfg)
        new, stats = r.plan(self.cfg, {'direct', 'cascade'}, self.ips)
        self.assertEqual(self.cfg, orig)
        self.assertEqual(stats, [('cascade', 'relay', True)])
        guard, route, direct, exit_rule = new['routing']['rules']
        self.assertEqual([guard, direct, exit_rule], orig['routing']['rules'])
        self.assertTrue(r.owned(route))
        self.assertEqual([route[k] for k in ('inboundTag','outboundTag','ip','port','network')],
                         [['cascade'],'relay',self.ips,'22','tcp'])
        self.assertIs(r.plan(new, {'cascade'}, self.ips)[0], new)
        reduced = r.plan(new, {'cascade'}, self.ips[:1])[0]
        self.assertEqual(reduced['routing']['rules'][1]['ip'], self.ips[:1])
        self.assertEqual(r.plan(reduced, {'cascade'}, self.ips)[0], new)

    def test_routes_without_direct_exception_and_unassigned(self):
        self.assertIs(r.plan(self.cfg, {'direct'}, self.ips)[0], self.cfg)
        self.cfg['routing']['rules'] = [self.guard, self.exit, self.direct]
        self.assertIs(r.plan(self.cfg, {'cascade'}, self.ips)[0], self.cfg)

    def test_vless_fallback_and_legacy_migration(self):
        self.exit['vlessRoute'] = '123'
        self.direct['vlessRoute'] = '123'
        old = dict(self.exit, port='22', ip=['1.1.1.1/32'], network='tcp')
        self.cfg['routing']['rules'].insert(1, old)
        new = r.plan(self.cfg, {'cascade'}, self.ips, r.digest(old))[0]
        self.assertEqual(len(new['routing']['rules']), 4)
        self.assertEqual(new['routing']['rules'][1]['vlessRoute'], '123')
        self.assertEqual(len(r.plan(self.cfg, {'cascade'}, self.ips)[0]['routing']['rules']), 5)

    def test_ambiguous_policy_is_refused(self):
        self.cfg['routing']['rules'].insert(2, self.guard)
        with self.assertRaises(ValueError):
            r.plan(self.cfg, {'cascade'}, self.ips)

    def test_rollback_only_if_unchanged(self):
        with tempfile.TemporaryDirectory() as d, patch.object(r, 'STATE', Path(d)), \
                patch.object(r, 'trusted', lambda f:f), patch.object(r, 'patch') as update:
            file = Path(d) / 'pending'
            target = {'new': 1}
            txn = dict(key='abc', want=r.digest(target), config=self.cfg, ids={}, healthy={})
            r.save(file, txn)
            with patch.object(r, 'read', return_value=({'edited':1}, {})):
                with self.assertRaises(RuntimeError):
                    r.finish(file)
                update.assert_not_called()
            with patch.object(r, 'read', return_value=(target, {})), patch.object(r, 'ok', side_effect=[False,True]):
                with self.assertRaises(RuntimeError):
                    r.finish(file)
                update.assert_called_once_with('abc', self.cfg)
            self.assertFalse(file.exists())
