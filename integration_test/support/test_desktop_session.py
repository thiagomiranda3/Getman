"""Exercise real cancellation and short-lived stand-ins without opening a GUI."""
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest.mock import patch

import run_with_watchdog
import desktop_session as session

SUPPORT = Path(__file__).resolve().parent
WATCHDOG = SUPPORT / 'run_with_watchdog.py'


def wait_for(predicate, limit=5):
    deadline = time.monotonic() + limit
    while not predicate():
        if time.monotonic() >= deadline:
            raise AssertionError('Timed out waiting for fixture process')
        time.sleep(.025)


class DesktopSessionTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        temp = patch('tempfile.gettempdir', return_value=directory.name)
        temp.start()
        self.addCleanup(temp.stop)

    def test_getman_scan_handles_renamed_bundles_and_spaces_without_reading_args(self):
        listing = (' 411 /Applications/Getman.app/Contents/MacOS/Getman\n'
                   ' 412 /tmp/perf copy.app/Contents/MacOS/getman\n'
                   ' 413 /tmp/getman/Contents/MacOS/getman_helper\n'
                   ' 414 /tmp/getman/performance/python3\n'
                   ' 415 getman\n')
        with patch.object(sys, 'platform', 'darwin'), \
                patch('subprocess.check_output', return_value=listing) as read:
            self.assertEqual(session.running_getman(), [411, 412, 415])
            self.assertEqual(read.call_args[0][0][-1], 'pid=,comm=')

    def test_no_launch_or_signal_if_an_app_is_already_open(self):
        with patch.object(session, 'running_getman', return_value=[123]), \
                patch.dict(os.environ, GETMAN_TEST_WINDOW='1'), \
                patch('subprocess.Popen') as spawn, patch('os.killpg') as signal_group, \
                patch('sys.stderr'):
            self.assertEqual(run_with_watchdog.main(), 1)
        spawn.assert_not_called()
        signal_group.assert_not_called()

    def test_sessions_exclude_each_other_even_before_a_window_exists(self):
        with patch.object(session, 'running_getman', return_value=[]):
            with session.exclusive_getman():
                with self.assertRaisesRegex(RuntimeError, 'Another'):
                    with session.exclusive_getman():
                        self.fail('The second session must stay closed')
            with session.exclusive_getman():
                pass

    def test_unexpected_app_after_run_fails_the_check_without_signalling_it(self):
        with patch.object(session, 'running_getman', side_effect=[[], [414]]), \
                patch('os.killpg') as signal_group:
            with self.assertRaisesRegex(RuntimeError, '414'):
                with session.exclusive_getman():
                    pass
        signal_group.assert_not_called()

    def test_flutter_foreground_request_cannot_launch_or_reopen_the_bundle(self):
        bundle = self.root / 'debug build' / 'getman.app'
        env = dict(os.environ, GETMAN_TEST_APP=str(bundle), GETMAN_TEST_WINDOW='1')
        for ready in [False, True]:
            if ready:
                bundle.mkdir(parents=True)
            # This fixture is an empty directory. Never call Launch Services.
            subprocess.run([SUPPORT / 'macos_test_bin' / 'open', bundle],
                           env=env, check=True, timeout=3)

    def test_desktop_shell_owns_power_assertion_fixture_and_flutter(self):
        # Substitute both commands at the CLI boundary. No native build,
        # launch or real sleep assertion is allowed in this test.
        import socket
        from urllib.request import urlopen
        runner = SUPPORT.parent / 'run_scripts_macos.sh'
        report = self.root / 'fixture'
        fake = self.root / 'fvm'
        fake.write_text(r"""#!/bin/bash
set -eu
[[ $1 == flutter && $2 == test && $3 == fake.dart && $POWER == owned ]]
[[ $(command -v open) == "$PWD/integration_test/support/macos_test_bin/open" ]]
[[ $GETMAN_TEST_APP == "$PWD/build/macos/Build/Products/Debug/getman.app" ]]
[[ $GETMAN_TEST_WINDOW == 1 ]]
for flag in "$@"; do
  case "$flag" in
    --dart-define=SCRIPT_FIXTURE_BASE_URL=*) echo "${flag#*=http://127.0.0.1:}" >"$REPORT" ;;
  esac
done
exec /bin/sleep 30
""")
        power = self.root / 'caffeinate'
        power.write_text('#!/bin/bash\n[[ $1 == -di ]] || exit 3\nshift\nPOWER=owned exec "$@"\n')
        ps = self.root / 'ps'
        ps.write_text('#!/bin/bash\n[[ $1 == -xww ]] && exit 0\nexec /bin/ps "$@"\n')
        for script in (fake, power, ps):
            script.chmod(0o755)
        env = dict(os.environ, REPORT=str(report), TMPDIR=str(self.root),
                   PATH=str(self.root) + os.pathsep + os.environ['PATH'])
        with subprocess.Popen(['bash', runner, 'fake.dart'], env=env) as watchdog:
            try:
                wait_for(lambda: report.exists() and report.read_text().strip())
                port = int(report.read_text())
                with urlopen(f'http://127.0.0.1:{port}/login', timeout=2) as response:
                    self.assertEqual(response.status, 200)
            finally:
                watchdog.terminate()
            self.assertEqual(watchdog.wait(timeout=8), 124)
        with self.assertRaises(OSError):
            socket.create_connection(('127.0.0.1', port), timeout=1)

    def test_performance_exception_reaps_child_and_restores_handlers(self):
        previous = signal.getsignal(signal.SIGTERM)
        with self.assertRaisesRegex(RuntimeError, 'measurement'):
            with session.owned_process([sys.executable, '-c', 'import time;time.sleep(20)']) as process:
                self.assertNotEqual(os.getpgrp(), os.getpgid(process.pid))
                raise RuntimeError('measurement failed')
        self.assertIsNotNone(process.poll())
        self.assertEqual(signal.getsignal(signal.SIGTERM), previous)

    def exercise(self, action, expected):
        # Independent file locks let the test wait until the grandchild
        # really exits, even on CI hosts that are slow to reap zombies.
        import fcntl
        ready = self.root / 'ready'
        marker = self.root / 'live'
        grandchild = """
import fcntl, os, pathlib, signal, sys, time
if sys.argv[3] == 'stubborn':
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
with open(sys.argv[1], 'w') as handle:
    fcntl.flock(handle, fcntl.LOCK_EX)
    pathlib.Path(sys.argv[2]).write_text(str(os.getpid()))
    time.sleep(20)
"""
        parent = """
import pathlib, subprocess, sys, time
subprocess.Popen([sys.executable, '-c', *sys.argv[1:]])
while not pathlib.Path(sys.argv[3]).exists():
    time.sleep(.01)
if sys.argv[4] == 'error':
    sys.exit(7)
if sys.argv[4] not in ('success', 'stubborn'):
    time.sleep(20)
"""
        env = dict(os.environ, GETMAN_TEST_WINDOW='0', E2E_WATCHDOG_SECONDS=(
            '2' if action == 'timeout' else '12'))
        command = [sys.executable, '-B', WATCHDOG, sys.executable, '-c', parent,
                   grandchild, marker, ready, str(action)]
        with subprocess.Popen(command, env=env) as watchdog:
            try:
                wait_for(ready.exists)
                if isinstance(action, signal.Signals):
                    watchdog.send_signal(action)
                self.assertEqual(watchdog.wait(timeout=9), expected)
                with marker.open() as handle:
                    def released():
                        try:
                            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
                            return True
                        except BlockingIOError:
                            return False
                    wait_for(released, 1)
            finally:
                if watchdog.poll() is None:
                    watchdog.terminate()

    def test_success_reaps_descendants_after_group_leader_exits(self):
        self.exercise('success', 0)

    def test_failure_preserves_status_and_reaps_descendants(self):
        self.exercise('error', 7)

    def test_timeout_and_cancellation_reap_the_group(self):
        self.exercise('timeout', 124)

    def test_term_while_waiting(self):
        self.exercise(signal.SIGTERM, 124)

    def test_interrupt_while_waiting(self):
        self.exercise(signal.SIGINT, 124)

    def test_hangup_while_waiting(self):
        self.exercise(signal.SIGHUP, 124)

    def test_kill_escalation_when_a_descendant_ignores_termination(self):
        self.exercise('stubborn', 0)


if __name__ == '__main__':
    unittest.main()
