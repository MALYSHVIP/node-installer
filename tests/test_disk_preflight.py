"""Offline disk checks. No package, Docker or network access is needed."""
import os
from pathlib import Path
import shlex
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "setup-remnanode.sh"
SOURCE = SCRIPT.read_text()


class DiskPreflightTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="node disk ")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / "os-release").write_text("ID=ubuntu\n")
        (self.root / "comm").write_text("systemd\n")
        (self.root / "meminfo").write_text("MemTotal: 4194304 kB\nSwapTotal: 0 kB\n")

    def shell(self, code, success=True):
        prelude = f"""
source {shlex.quote(str(SCRIPT))}
T={shlex.quote(str(self.root))}
df() {{ echo called >> "$T/df"; return 1; }}
"""
        result = subprocess.run([os.environ.get("BASH_BIN", "bash"), "-c", prelude + code],
                                capture_output=True, text=True, timeout=15)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        self.assertFalse((self.root / "df").exists(), "df should not be invoked")
        return result

    def preflight(self, overrides="", success=True):
        # Exercise the actual preflight with a synthetic OS and no host changes.
        func = SOURCE[SOURCE.index("preflight_host() {"):SOURCE.index("print_plan() {")]
        for path in ("/etc/os-release", "/proc/1/comm", "/proc/meminfo"):
            func = func.replace(path, '"$T/' + Path(path).name + '"')
        return self.shell(func + r'''
NODE_ROOT="$T/node"
TLS_DIR="$T/tls"
STATE_DIR="$T/state"
BACKUP_ROOT="$T/backups"
mkdir -p "$BACKUP_ROOT" "$T/docker"
DEFER_DOCKER_START=0
uname() { if [[ "$1" == -m ]]; then echo x86_64; else echo 6.8.0; fi; }
systemctl() { return 1; }
timedatectl() { echo yes; }
ss() { :; }
docker() {
  [[ "$1" == info ]] || return 1
  echo "$T/docker"
}
python3() { return 127; }
root_blocks=1048576
backup_blocks=1048576
docker_device_id=1
stat() {
  local path="${!#}"
  case "$1:$3" in
    -f:'%a %S')
      case "$path" in
        /) echo "$root_blocks 4096" ;;
        "$BACKUP_ROOT") echo "$backup_blocks 4096" ;;
        "$T"|"$T/docker") echo "1048576 4096" ;;
        *) return 1 ;;
      esac ;;
    -L:%d)
      if [[ "$path" == "$T/docker" ]]; then echo "$docker_device_id"; else echo 1; fi ;;
    *) return 1 ;;
  esac
}
''' + overrides + "\npreflight_host\n", success)

    def test_statvfs_future_directory_with_spaces(self):
        result = self.shell('''
stat() { return 1; }
measure_filesystem "$T/future node/child" free_mb volume
echo "$free_mb $volume"
''')
        free, volume = map(int, result.stdout.strip().split())
        self.assertGreaterEqual(free, 0)
        self.assertEqual(volume, self.root.stat().st_dev)

    def test_stat_before_dependencies(self):
        self.assertIn("free=4096MiB", self.preflight().stdout)

    def test_real_stat_fallback(self):
        if os.uname().sysname != "Linux":
            self.skipTest("Linux stat syntax")
        result = self.shell('''
python3() { return 127; }
measure_filesystem "$T" free_mb volume
echo "$free_mb $volume"
''')
        free, volume = map(int, result.stdout.strip().split())
        self.assertGreaterEqual(free, 0)
        self.assertEqual(volume, self.root.stat().st_dev)

    def test_insufficient_space_and_rounding(self):
        for blocks, expected in ((0, 0), (393215, 1535)):
            with self.subTest(blocks=blocks):
                result = self.preflight(f"root_blocks={blocks}", False)
                self.assertIn(f"[ERROR] Недостаточно места: свободно {expected} MiB", result.stderr)
        self.assertIn("free=1536MiB", self.preflight("root_blocks=393216").stdout)

    def test_measuring_failure_is_not_zero_space(self):
        for command in ("return 1", "echo 'broken'", "echo '123 0'",
                        "echo '999999999999999999 4096'", "echo '999999 4096'; return 1"):
            with self.subTest(command=command):
                result = self.preflight("stat() { " + command + "; }", False)
                self.assertIn("[ERROR] Не удалось измерить свободное место для /.", result.stderr)
                self.assertNotIn("Недостаточно места", result.stderr)

    def test_shared_filesystem_reserve(self):
        self.assertIn("требуется около 1280 MiB",
                      self.preflight("backup_blocks=131072", False).stderr)
        self.assertIn("Preflight:", self.preflight("backup_blocks=131072\ndocker_device_id=2").stdout)
        result = self.preflight("docker_device_id=invalid", False)
        self.assertIn("[ERROR] Не удалось определить устройство", result.stderr)

    def test_maintenance_continues_if_usage_check_fails(self):
        # Expand the unquoted script heredoc just as the installer does.
        fragment = SOURCE.split('cat >"$MAINTENANCE_SCRIPT" <<EOF\n', 1)[1].split("\nEOF", 1)[0]
        check = fragment[fragment.index("if ! disk_used="):fragment.index("if ! docker inspect")]
        result = self.shell("cat >\"$T/check\" <<EOF\n" + check + "\nEOF\n" + '''
logger() { echo "$*"; }
python3() { return 1; }
source "$T/check"
echo continued
''')
        self.assertIn("could not measure root filesystem usage", result.stdout)
        self.assertIn("continued", result.stdout)
