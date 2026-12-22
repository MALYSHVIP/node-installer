#!/usr/bin/env python3
"""Exercise real controlling terminals and sudo's relay, without installing a node."""
import fcntl
import os
from pathlib import Path
import pty
import re
import select
import shlex
import subprocess
import tempfile
import termios
import time
import unittest

REPO = Path(__file__).resolve().parents[1]


class TerminalTests(unittest.TestCase):
    def exercise(self, sudo, slow=True, ending=b'\r'):
        with tempfile.TemporaryDirectory(prefix='installer-terminal-') as directory:
            root = Path(directory)
            fixture = root / 'fixture.sh'
            fixture.write_text('''#!/usr/bin/env bash
source ''' + shlex.quote(str(REPO / 'setup-remnanode.sh')) + '''
load_saved_state() {
    XHTTP_DOMAIN_INPUT=stale.example.org
    MASKED_BBR_DOMAIN_INPUT=stale.example.org
    ENABLE_XHTTP=0
    ENABLE_MASKED_BBR=1
    XHTTP_TCP_PORT=17890
    XHTTP_PATH=/old/
    XHTTP_SOCKET=/dev/shm/old.socket
    ENABLE_BBR=0
    PUBLIC_UDP_PORTS=""
}
detect_legacy_xhttp() { exit 70; }
validate_existing_compose_overrides() { :; }
detect_existing_secret() { exit 71; }
validate_secret_payload() { :; }
validate_panel_ips_strict() { :; }
preflight_host() { :; }
print_plan() { :; }
PROMPT_TIMEOUT=10
create_backup() {
[[ "$PANEL_IPS" == 192.0.2.10 ]]
[[ "$XHTTP_DOMAIN" == node.example.com && -z "$MASKED_BBR_DOMAIN" ]]
[[ "$ENABLE_BBR$EXPECT_HYSTERIA$ENABLE_XHTTP$ENABLE_MASKED_BBR" == 1110 ]]
[[ -z "$XHTTP_TCP_PORT" && "$XHTTP_PATH" == /stable-in-443/ && "$XHTTP_SOCKET" == /dev/shm/xrxh-stable.socket ]]
port_in_csv 443 "$PUBLIC_TCP_PORTS"
port_in_csv 80 "$PUBLIC_TCP_PORTS"
port_in_csv 443 "$PUBLIC_UDP_PORTS"
[[ "$SECRET_VALUE" =~ ^A+$ && ${#SECRET_VALUE} == ''' + str(128 if slow else 8192) + ''' && -z "$PROMPT_VALUE" ]]
# A real child/pipeline must own a usable terminal after the questions.
python3 -c 'import os,termios; assert os.tcgetpgrp(0)==os.getpgrp(); t=termios.tcgetattr(0); termios.tcsetattr(0,termios.TCSANOW,t); print("TTY_PIPELINE_OK")' | tee /dev/null
echo TERMINAL_TEST_OK
exit 0
}
run_install
exit 72
''')
            bootstrap = (REPO / 'install.sh').read_text()
            marker = 'if [[ -z "${BASH_SOURCE[0]:-}"'
            pos = bootstrap.index(marker)
            bootstrap = bootstrap[:pos] + ('\n' if sudo else '\nneed_root() { :; }\n') + 'download_installer() { cp ' + shlex.quote(str(fixture)) + ' "$TMP_FILE"; }\n' + bootstrap[pos:]
            boot = root / 'bootstrap.sh'
            boot.write_text(bootstrap)
            master, slave = pty.openpty()
            def child_terminal():
                os.setsid()
                fcntl.ioctl(0, termios.TIOCSCTTY, 0)
            command = 'cat ' + shlex.quote(str(boot)) + ' | ' + ('sudo -n ' if sudo else '') + 'env PANEL_IP=192.0.2.10 bash'
            process = subprocess.Popen(['bash', '--noprofile', '--norc', '-i'], stdin=slave, stdout=slave, stderr=slave,
                                       preexec_fn=child_terminal, close_fds=True)
            os.close(slave)
            os.write(master, (command + '; exit $?\r').encode())
            answers = [value + ending for value in [b'NODE.EXAMPLE.COM', b'SECRET_KEY="' + b'A' * (128 if slow else 8192) + b'"']]
            output = b''
            answered = 0
            deadline = time.monotonic() + 25
            try:
                while time.monotonic() < deadline:
                    ready, _, _ = select.select([master], [], [], .1)
                    if ready:
                        try:
                            part = os.read(master, 65536)
                        except OSError:
                            break
                        if not part:
                            break
                        output += part
                        prompts = len(re.findall(rb'\[INPUT\]', output))
                        while answered < prompts and answered < len(answers):
                            if slow:
                                for byte in answers[answered][:-1]:
                                    os.write(master, bytes([byte]))
                                    time.sleep(.015)
                                # Require visible feedback before the operator presses Enter.
                                visible = b'NODE.EXAMPLE.COM' if not answered else b'A' * 16
                                until = time.monotonic() + 3
                                while visible not in output and time.monotonic() < until:
                                    if select.select([master], [], [], .1)[0]:
                                        output += os.read(master, 65536)
                                self.assertIn(visible, output)
                                os.write(master, ending)
                            else:
                                os.write(master, answers[answered])
                            answered += 1
                    if process.poll() is not None and not ready:
                        break
                if process.poll() is None:
                    process.kill()
                process.wait(timeout=5)
                self.assertEqual(process.returncode, 0, output.decode(errors='replace'))
                self.assertEqual(answered, len(answers), output.decode(errors='replace'))
                self.assertEqual(output.count(b'[INPUT]'), 2)
                self.assertIn(b'A' * 16, output.split(b'[INPUT]')[-1])
                self.assertNotIn(b'A' * 16, output.split(b'TTY_PIPELINE_OK')[-1])
                self.assertNotIn(b'stale.example.org', output)
                self.assertIn(b'TERMINAL_TEST_OK', output)
                self.assertIn(b'TTY_PIPELINE_OK', output)
                self.assertEqual(output.count(b'NODE.EXAMPLE.COM'), 1, output.decode(errors='replace'))
            finally:
                if process.poll() is None:
                    process.kill(); process.wait()
                os.close(master)

    def test_slow_cr_interactive_pipe(self):
        self.exercise(False)

    @unittest.skipUnless(os.geteuid() == 0, 'sudo relay test requires isolated root test runner')
    def test_slow_cr_interactive_sudo_relay(self):
        self.exercise(True)

    def test_bulk_lf_pipe(self):
        self.exercise(False, slow=False, ending=b'\n')

    @unittest.skipUnless(os.geteuid() == 0, 'sudo relay test requires root')
    def test_bulk_lf_sudo_relay(self):
        self.exercise(True, slow=False, ending=b'\n')


if __name__ == '__main__':
    unittest.main()
