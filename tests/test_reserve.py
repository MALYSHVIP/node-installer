"""No live swap, sysctls or containers are used in these tests."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from types import SimpleNamespace
import subprocess
import os

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = (ROOT / 'setup-remnanode.sh').read_text()
CODE = SCRIPT.split("<<'RESERVEPY'\n", 1)[1].split('\nRESERVEPY', 1)[0]


class Reserve(unittest.TestCase):
    def setUp(self):
        d = tempfile.TemporaryDirectory()
        self.addCleanup(d.cleanup)
        self.root = Path(d.name)
        self.q = q = {'__name__': 'test'}
        exec(CODE, q)
        self.tab = self.root / 'fstab'
        self.tab.write_bytes(b'/dev/existing none swap sw 0 0\n')
        self.original = self.tab.read_bytes()
        self.swap = self.root / 'reserve'
        self.cfg = self.root / 'swappiness.conf'
        self.state = self.root / 'reserve.json'
        q.update(swap=self.swap, tab=self.tab, cfg=self.cfg, run=self.run_mock,
                 info=lambda: dict(MemTotal=1966, MemAvailable=1024, SwapTotal=511),
                 line=(str(self.swap)+' none swap sw,nofail 0 0\n').encode())
        self.active = False
        self.tuning = '60'
        self.fail = None
        disk = patch('shutil.disk_usage', return_value=SimpleNamespace(free=16*1024**3))
        disk.start()
        self.addCleanup(disk.stop)

    def run_mock(self, *args):
        if self.fail == args[0]:
            self.fail = None
            raise RuntimeError('simulated failure')
        if args[0] == 'sysctl':
            if '-p' in args:
                self.tuning = '15'
            if '-w' in args:
                self.tuning = args[-1].split('=')[-1]
            return self.tuning
        if args[0] == 'findmnt':
            return str(self.swap) if '--fstab' in args else 'ext4'
        if args[0] == 'swapon':
            if '--show=NAME' in args:
                return str(self.swap) if self.active else ''
            if '--bytes' in args:
                return str(self.swap)+' 0'
            self.active = True
        if args[0] == 'swapoff':
            self.active = False
        return ''

    def test_sizes(self):
        size = self.q['size']
        for disk, fs, current, expected in [(8000,'ext4',0,0), (20000,'btrfs',0,0),
            (15000,'ext4',0,2048), (15000,'ext4',511,1536), (15000,'ext4',1023,1024),
            (15000,'ext4',2047,0)]:
            self.assertEqual(size(1966, current, disk, fs), expected)

    def test_budget(self):
        cmd = 'source ./setup-remnanode.sh\nfor m in 1966 3910 7936; do node_go_limit "$m"; echo; done'
        self.assertEqual(subprocess.check_output([os.getenv('BASH_BIN','bash'),'-c',cmd],
                         text=True,cwd=ROOT).split(), ['1152MiB','2304MiB','4736MiB'])

    def test_failure_after_activation(self):
        for fail in ['mkswap', 'swapon', 'systemctl']:
            self.fail = fail
            with self.assertRaises(RuntimeError):
                self.q['install'](self.state)
            self.assertFalse(self.active or self.swap.exists() or self.cfg.exists())
            self.assertEqual(self.tuning, '60')
            self.assertEqual(self.tab.read_bytes(), self.original)
            self.state.unlink()

    def test_idempotent_and_reversible(self):
        self.q['install'](self.state)
        self.q['install'](self.state)
        self.assertTrue(self.active)
        self.assertEqual(self.tuning, '15')
        self.assertEqual(self.tab.read_bytes(), self.original+self.q['line'])
        self.tab.write_bytes(self.tab.read_bytes()+b'# retained\n')
        self.q['undo'](self.state)
        self.q['undo'](self.state)
        self.assertEqual(self.tuning, '60')
        self.assertEqual(self.tab.read_bytes(), self.original+b'# retained\n')
        self.assertFalse(self.swap.exists() or self.active or self.cfg.exists())

    def test_keep_existing(self):
        self.swap.write_bytes(b'other')
        self.q['install'](self.state)
        self.assertEqual(self.swap.read_bytes(), b'other')
        self.assertFalse(self.state.exists())
