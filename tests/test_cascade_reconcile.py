"""Exercise the address and policy transitions without touching host routes."""

import importlib.machinery
import importlib.util
from pathlib import Path
import unittest
from unittest.mock import patch


SCRIPT = Path(__file__).resolve().parents[1] / 'bin' / 'remnanode-cascade-reconcile'
LOADER = importlib.machinery.SourceFileLoader('reconcile', str(SCRIPT))
reconcile = importlib.util.module_from_spec(importlib.util.spec_from_loader(LOADER.name, LOADER))
LOADER.exec_module(reconcile)


class CascadeTests(unittest.TestCase):
    settings = {'entry_domain': 'entry.example.com', 'link_label': '17'}

    def config(self, role='ru'):
        return {'role': role, 'public_if': 'net0', 'public_ip': '8.8.8.8', 'links': [{
            'label': '17', 'under_if': 'aezip17', 'wg_if': 'aezwg17',
            'peer_public': '1.1.1.1', 'wg_local': '10.247.117.1', 'mark': 11117,
        }]}

    def test_entry_change_updates_config_and_reapplies_the_tunnel(self):
        old = self.config()
        with patch.object(reconcile, 'local_address', return_value='8.8.4.4'), \
             patch.object(reconcile, 'ipip_link', side_effect=[
                 {'local': '8.8.8.8', 'remote': '1.1.1.1'},
                 {'local': '8.8.4.4', 'remote': '1.1.1.1'},
             ]), patch.object(reconcile, 'policy_uses_wireguard', return_value=True), \
             patch.object(reconcile, 'trusted_file'), patch.object(reconcile, 'save_config') as save, \
             patch.object(reconcile, 'command') as run:
            reconcile.reconcile(self.settings, old)
        self.assertEqual(save.call_args.args[1]['public_ip'], '8.8.4.4')
        self.assertEqual(old['public_ip'], '8.8.8.8')
        run.assert_called_once_with(str(reconcile.HELPER), 'apply', timeout=45)

    def test_entry_reapplies_policy_without_a_change_in_address(self):
        old = self.config()
        with patch.object(reconcile, 'local_address', return_value='8.8.8.8'), \
             patch.object(reconcile, 'ipip_link', return_value={'local': '8.8.8.8', 'remote': '1.1.1.1'}), \
             patch.object(reconcile, 'policy_uses_wireguard', side_effect=[False, True]), \
             patch.object(reconcile, 'trusted_file'), patch.object(reconcile, 'save_config') as save, \
             patch.object(reconcile, 'command') as run:
            reconcile.reconcile(self.settings, old)
        save.assert_called_once_with(old, old)
        run.assert_called_once_with(str(reconcile.HELPER), 'apply', timeout=45)

    def test_exit_keeps_the_current_peer_when_tls_verification_fails(self):
        with patch.object(reconcile, 'dns_address', return_value='1.0.0.1'), \
             patch.object(reconcile, 'ipip_link', return_value={'local': '8.8.8.8', 'remote': '1.1.1.1'}), \
             patch.object(reconcile, 'verify_domain', side_effect=OSError('bad certificate')), \
             patch.object(reconcile, 'save_config') as save, patch.object(reconcile, 'command') as run:
            with self.assertRaisesRegex(OSError, 'bad certificate'):
                reconcile.reconcile(self.settings, self.config(role='exit'))
            save.assert_not_called()
            run.assert_not_called()

    def test_exit_changes_only_the_configured_peer_after_tls_verification(self):
        old = self.config(role='exit')
        old['links'].append({'label': '18', 'peer_public': '9.9.9.9'})
        with patch.object(reconcile, 'dns_address', return_value='1.0.0.1'), \
             patch.object(reconcile, 'ipip_link', side_effect=[
                 {'local': '8.8.8.8', 'remote': '1.1.1.1', 'ttl': 72},
                 {'local': '8.8.8.8', 'remote': '1.0.0.1'},
             ]), patch.object(reconcile, 'verify_domain') as verify, \
             patch.object(reconcile, 'save_config') as save, patch.object(reconcile, 'command') as run:
            reconcile.reconcile(self.settings, old)
        verify.assert_called_once_with('entry.example.com', '1.0.0.1')
        run.assert_called_once_with('ip', 'tunnel', 'change', 'aezip17', 'mode', 'ipip',
                                    'local', '8.8.8.8', 'remote', '1.0.0.1', 'ttl', '72')
        self.assertEqual(save.call_args.args[1]['links'][1], old['links'][1])
