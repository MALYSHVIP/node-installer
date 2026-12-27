import importlib.machinery
from pathlib import Path
import types
loader=importlib.machinery.SourceFileLoader('watch',str(Path(__file__).resolve().parents[1]/'bin/remnanode-transport-watch'))
w=types.ModuleType('watch')
loader.exec_module(w)
w.TARGET='192.0.2.1'
w.ENTRY='192.0.2.2'
from unittest import TestCase,main
from unittest.mock import patch
from pathlib import Path
import tempfile,json
class SwedenCheck(TestCase):
 def setUp(self):
  self.tmp=tempfile.TemporaryDirectory()
  self.addCleanup(self.tmp.cleanup)
  d=Path(self.tmp.name)
  self.calls=[]
  def shell(*a,**kw):
   if a[1]=='is-enabled':return 'enabled'
   return 'active'
  self.flags=patch.multiple(w,STATE=d,FOLDER=d,run=shell,active=lambda:True,guarded=lambda:True,ready=lambda:True)
  self.flags.start();self.addCleanup(self.flags.stop)
  fast=patch.object(w.time,'sleep',lambda delay:None);fast.start();self.addCleanup(fast.stop)
  fake=patch.object(w.sp,'run',lambda a,**kw:self.calls.append(a));fake.start();self.addCleanup(fake.stop)
  (d/'config.json').write_text(json.dumps({'inbounds':[dict(protocol='shadowsocks',listen=w.TARGET,port=29742,settings={'network':'tcp,udp'})],'outbounds':[dict(sendThrough=w.TARGET)]}))
  (d/'firewall.nft').write_text('ip daddr '+w.TARGET+' th dport 29742 ip saddr != '+w.ENTRY+' counter drop')
 def test_live(self):
  w.exit_check();self.assertEqual(self.calls,[])
 def test_transient(self):
  with patch.object(w,'ready',side_effect=[False,True,True]):w.exit_check()
  self.assertEqual(self.calls,[])
 def test_fix_listener_and_rate_limit(self):
  with patch.object(w,'ready',side_effect=[False,False,True]):w.exit_check()
  with patch.object(w,'ready',return_value=False):self.assertRaisesRegex(RuntimeError,'cooldown',w.exit_check)
  self.assertEqual(self.calls,[['systemctl','restart',w.UNIT]])
 def test_stopped(self):
  with patch.object(w,'active',side_effect=[False,False,True]),patch.object(w,'run',side_effect=['enabled','inactive']):w.exit_check()
  self.assertEqual(self.calls,[['systemctl','start',w.UNIT]])
 def test_rule_only(self):
  with patch.object(w,'guarded',side_effect=[False,True,True]):w.exit_check()
  self.assertEqual(self.calls,[[str(w.FOLDER/'firewall')]])
 def test_policy_change(self):
  (w.FOLDER/'firewall.nft').write_text('different')
  self.assertRaises(RuntimeError,w.exit_check);self.assertEqual(self.calls,[])
 def test_disabled(self):
  with patch.object(w,'active',return_value=False),patch.object(w,'run',return_value='disabled'):
   self.assertRaises(RuntimeError,w.exit_check)
  self.assertEqual(self.calls,[])
 def test_failed_probe(self):
  with patch.object(w,'entry_check',side_effect=RuntimeError('exit IP check')):
   self.assertEqual(w.main('entry'),1)
  self.assertEqual(self.calls,[])
if __name__=='__main__':main()
