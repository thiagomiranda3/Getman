"""Serialize desktop tests and clean up the process group each one creates.

The macOS process list is a veto only. Never use a name, bundle or path to
select an app to quit. Measurements can use differently named .app copies.
"""
from contextlib import contextmanager
import fcntl
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time


def running_getman():
    if sys.platform != 'darwin':
        return []
    listing = subprocess.check_output(
        ['ps', '-xww', '-o', 'pid=,comm='], text=True, errors='replace')
    # comm contains the executable path, without the command line or environment.
    pids = []
    for line in listing.splitlines():
        fields = line.split(None, 1)
        if len(fields) == 2 and Path(fields[1]).name.casefold() == 'getman':
            pids.append(int(fields[0]))
    return pids


def require_idle():
    active = running_getman()
    if active:
        raise RuntimeError(f'Getman already running (PID {active}). '
                           'Desktop tests stopped. Existing apps were left alone.')


@contextmanager
def exclusive_getman():
    # Keep one stable lock file across checkouts. Unlinking a locked file
    # would let the next runner lock a different inode during cleanup.
    lock = Path(tempfile.gettempdir()) / f'getman-desktop-{os.getuid()}.lock'
    with os.fdopen(os.open(lock, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600), 'r+') as handle:
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError('Another Getman desktop test is active.') from None
        require_idle()
        try:
            yield
        finally:
            require_idle()


def _group_running(process):
    # Reap before probing. On macOS a group with only a zombie can report
    # EPERM, and on Linux an orphan can remain defunct until init reaps it.
    if process.poll() is None:
        return True
    try:
        os.killpg(process.pid, 0)
    except ProcessLookupError:
        return False
    except PermissionError:
        pass
    table = subprocess.check_output(['ps', '-x', '-o', 'pgid=,stat='], text=True)
    return any(group == str(process.pid) and not state.startswith('Z')
               for group, state in (row.split() for row in table.splitlines() if row.strip()))


def _finish(process):
    # A launcher can exit successfully with a live grandchild. Signal only
    # the session created by this Popen, and verify the group after escalation.
    for sig in (signal.SIGTERM, signal.SIGKILL):
        if not _group_running(process):
            break
        try:
            os.killpg(process.pid, sig)
        except ProcessLookupError:
            break
        except PermissionError:
            if _group_running(process):
                raise
            break
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline and _group_running(process):
            time.sleep(.05)
    process.wait(timeout=5)
    if _group_running(process):
        raise RuntimeError('A desktop test subprocess is still running.')


@contextmanager
def owned_process(command, **options):
    """Reap a private session on completion, timeout, cancellation or error."""
    process = None
    interrupted = False

    def interrupt(_sig, _frame):
        nonlocal interrupted
        interrupted = True
        # Do not unwind Popen before it returns the handle needed for cleanup.
        if process is not None:
            raise KeyboardInterrupt

    previous = {sig: signal.signal(sig, interrupt) for sig in
                (signal.SIGTERM, signal.SIGHUP, signal.SIGINT)}
    try:
        process = subprocess.Popen(command, start_new_session=True, **options)
        if interrupted:
            raise KeyboardInterrupt
        yield process
    finally:
        try:
            for sig in previous:
                signal.signal(sig, signal.SIG_IGN)
            if process is not None:
                _finish(process)
        finally:
            for sig, handler in previous.items():
                signal.signal(sig, handler)
