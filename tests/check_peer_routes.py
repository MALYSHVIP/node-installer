"""Exercise actual kernel route insertion/undo in a disposable network namespace."""
import json
import os
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
from unittest.mock import patch


def check():
    assert os.readlink('/proc/self/ns/net') != sys.argv[1]
    module = Path(__file__).resolve().parents[1] / 'bin/remnanode-profile-health'
    g = runpy.run_path(str(module))['reconcile_pairs'].__globals__
    run = g['run']
    real = g['interfaces']

    # A dummy link needs no tunnel keys or external connectivity.
    def simulated_tun():
        links = real()
        links['awg-lab']['linkinfo']['info_kind'] = 'tun'
        return links

    run('ip', 'link', 'add', 'awg-lab', 'type', 'dummy')
    run('ip', 'link', 'set', 'awg-lab', 'up')
    with tempfile.TemporaryDirectory() as temp:
        (Path(temp) / 'tokervpn-lab-awg31.service').touch()
        for src, peer, prefix, family in [('10.42.1.1', '10.42.1.2', '/30', '-4'),
                                          ('fd42:abcd::2', 'fd42:abcd::1', '/126', '-6')]:
            args = ['ip', family, 'addr', 'add', src + prefix, 'dev', 'awg-lab', 'noprefixroute']
            if family == '-6':
                args += ['nodad']
            run(*args)
            pair = ('awg-lab', src, peer)
            with patch.dict(g, dict(UNITS=Path(temp), active_pair=lambda _: pair, interfaces=simulated_tun)):
                before = json.loads(run('ip', '-j', family, 'route', 'show'))
                assert g['reconcile_pairs']()['missing'] == 1
                assert g['reconcile_pairs'](True)['repaired'] == 1
                assert g['reconcile_pairs'](True)['ready'] == 1
                g['change_route']('del', pair)
                assert json.loads(run('ip', '-j', family, 'route', 'show')) == before
                run('ip', family, 'route', 'add', 'blackhole', peer)
                assert g['reconcile_pairs'](True)['conflict'] == 1
                run('ip', family, 'route', 'del', 'blackhole', peer)
    print('PASS private IPv4 and IPv6 peer repair, idempotency and operator policy')


if __name__ == '__main__':
    if len(sys.argv) == 1:
        subprocess.run(['unshare', '-n', sys.executable, __file__,
                        os.readlink('/proc/self/ns/net')], check=True, timeout=30)
    else:
        check()
