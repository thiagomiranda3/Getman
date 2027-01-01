"""Own the test processes, watchdog and macOS loopback fixture together."""
from contextlib import contextmanager, nullcontext
from http.server import HTTPServer
import os
from pathlib import Path
import subprocess
import sys
import threading

from scripts_web_server import Handler

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tool' / 'scripting' / 'performance'))
from desktop_session import exclusive_getman, owned_process


@contextmanager
def macos_session():
    # Bind once. The server lives in this process and cannot outlive the run.
    with exclusive_getman(), HTTPServer(('127.0.0.1', 0), Handler) as server:
        thread = threading.Thread(target=server.serve_forever, args=(.1,), daemon=True)
        thread.start()
        try:
            yield [f'--dart-define=SCRIPT_FIXTURE_BASE_URL=http://127.0.0.1:{server.server_port}']
        finally:
            server.shutdown()
            thread.join()


def main():
    seconds = int(os.environ.get('E2E_WATCHDOG_SECONDS', '240'))
    desktop = os.environ.get('GETMAN_TEST_WINDOW') == '1'
    try:
        with (macos_session() if desktop else nullcontext([])) as flags:
            with owned_process([*sys.argv[1:], *flags]) as process:
                return process.wait(timeout=seconds)
    except (subprocess.TimeoutExpired, KeyboardInterrupt):
        return 124
    except RuntimeError as error:
        sys.stderr.write(f'{error}\n')
        return 1


if __name__ == '__main__':
    sys.exit(main())
