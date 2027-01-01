"""Fresh-process release measurements; all reports checkpointed, no outlier removal."""
import argparse
import hashlib
import http.server
import itertools
import json
import os
from pathlib import Path
import platform
import queue
import subprocess
import sys
import tempfile
import threading
import time

from session_metrics import interval, process_snapshot

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripting' / 'performance'))
from foreground import activate_pid
from runner import Fixture, app_metadata


class Reports(Fixture):
    def do_GET(self):
        name = self.path.removeprefix('/')
        if name.startswith(('fixture/', 'slow/')):
            if name.startswith('slow/'):
                time.sleep(2)
            marker = f'run-{next(self.server.response_id)}-end'
            items = self.server.dense if name == 'fixture/dense' else self.server.items
            body = json.dumps({'marker': marker, 'items': items}).encode()
            self.send_response(200)
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(body)))
            self.end_headers()
            try:
                self.wfile.write(body)
            except (BrokenPipeError, ConnectionResetError):
                if not name.startswith('slow/'):
                    raise
            return
        if name not in ('client.pem', 'client.key'):
            self.send_error(404)
            return
        body = (self.server.credentials / name).read_bytes()
        self.send_response(200)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        value = json.loads(self.read_body())
        stamp = time.perf_counter_ns()
        if value['event'] in ('idle_begin', 'idle_end', 'soak'):
            # The app waits for this acknowledgement. Sample before letting
            # it resume or terminate so the PID still belongs to this run.
            value['snapshot'] = process_snapshot(self.server.app_pid)
        self.server.reports.put((stamp, value))
        self.send_response(204)
        self.send_header('Content-Length', '0')
        self.end_headers()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('executable')
    parser.add_argument('output')
    parser.add_argument('--runs', type=int, default=10)
    parser.add_argument('--revision', required=True)
    parser.add_argument('--counts', type=int, nargs='+', default=[0, 500])
    parser.add_argument('--skip-workloads', action='store_true')
    parser.add_argument('--baseline')
    parser.add_argument('--uploads', action='store_true')
    parser.add_argument('--typing', type=int, default=0, metavar='ROUNDS',
                        help='Run paired, fresh-session editor trials')
    parser.add_argument('--documents', action='store_true')
    parser.add_argument('--sample-editors', action='store_true')
    parser.add_argument('--session', action='store_true',
                        help='Run interactive sessions after the startup samples')
    parser.add_argument('--background-soak', action='store_true',
                        help='Memory only, using explicit frames without foreground activation')
    parser.add_argument('--idle-seconds', type=int, default=15)
    parser.add_argument('--soak-seconds', type=int, default=0,
                        help='Exercise each theme for this many extra seconds')
    parser.add_argument('--themes', nargs='+', default=['classic', 'matrix'])
    args = parser.parse_args()
    if args.background_soak:
        if (args.session or not args.soak_seconds or args.typing or args.documents or
                args.uploads or args.baseline or args.sample_editors):
            parser.error('--background-soak requires a positive duration and runs on its own')
        args.counts = []
    if args.session and 0 not in args.counts:
        parser.error('--session requires 0 in --counts')
    if not 1 <= args.idle_seconds <= 90 or args.soak_seconds < 0:
        parser.error('Idle must be 1-90 seconds and soak nonnegative')
    output = Path(args.output)
    result = {'revision': args.revision, 'machine': platform.platform(),
              'app': app_metadata(args.executable), 'runs': [],
              'scope': 'release; warm filesystem; synthetic data; real shell; loopback telemetry'}
    if args.background_soak:
        result['scope'] += '; background memory only; explicit Flutter frames'
    if sys.platform == 'darwin':
        result['hardware'] = {key: subprocess.check_output(['sysctl', '-n', key], text=True).strip()
                              for key in ('hw.memsize', 'hw.ncpu', 'machdep.cpu.brand_string')}
    if args.baseline:
        result['baseline_app'] = app_metadata(args.baseline)
    result['harness_sha256'] = {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                                for p in (Path(__file__).with_name(name) for name in
                                          ('run.py', 'app.dart', 'session.dart', 'session_metrics.py'))}
    logs = Path(tempfile.mkdtemp(prefix='getman-perf-logs-'))
    repo = Path(__file__).resolve().parents[2]
    result['source_sha256'] = {str(p.relative_to(repo)): hashlib.sha256(p.read_bytes()).hexdigest()
                               for p in sorted((repo / 'lib').rglob('*.dart'))}
    result['logs'] = str(logs)
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Reports)
    server.dense = ['needle'] * 8192
    server.response_id = itertools.count(1)
    server.items = [dict(id=i, label=f'Item {i}') for i in range(120)]
    server.reports = queue.Queue()
    server.credentials = logs
    subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes',
                    '-keyout', str(logs / 'client.key'), '-out', str(logs / 'client.pem'),
                    '-days', '1', '-subj', '/CN=getman-synthetic-benchmark'],
                   check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    threading.Thread(target=server.serve_forever, daemon=True).start()

    def checkpoint():
        # A reader can inspect a long-running session without observing a
        # half-written JSON file. Never lose an earlier checkpoint to a crash.
        with tempfile.NamedTemporaryFile('w', dir=output.parent, delete=False) as temp:
            json.dump(result, temp, indent=2)
        os.replace(temp.name, output)

    def launch(mode, executable=None, **variables):
        executable = executable or args.executable
        record = {'mode': mode, 'executable': executable, 'variables': variables, 'reports': []}
        result['runs'].append(record)
        checkpoint()
        env = dict(os.environ, GETMAN_PERF_URL=f'http://127.0.0.1:{server.server_port}', GETMAN_PERF_MODE=mode)
        env.update({f'GETMAN_PERF_{k}': str(v) for k, v in variables.items()})
        if args.background_soak:
            env['GETMAN_PERF_BACKGROUND'] = '1'
        launch_epoch_us = time.time_ns() // 1000
        start = time.perf_counter_ns()
        with (logs / f'{len(result["runs"])}-{mode}.log').open('wb') as log:
            proc = subprocess.Popen([executable], env=env, stdout=log, stderr=log)
            server.app_pid = proc.pid
            try:
                last_sample = None
                deadline = time.monotonic() + 120
                while True:
                    try:
                        stamp, report = server.reports.get(timeout=1)
                    except queue.Empty:
                        if proc.poll() is not None:
                            raise RuntimeError(f'App stopped without a final report ({proc.returncode})')
                        if time.monotonic() > deadline:
                            raise TimeoutError('No app report for 120 seconds')
                        continue
                    deadline = time.monotonic() + 120
                    if report.get('event') in ('idle_begin', 'idle_end', 'soak'):
                        now = report.pop('snapshot')
                        if last_sample and report['event'] != 'idle_begin':
                            report['process'] = interval(last_sample, now)
                        last_sample = None if report['event'] == 'idle_end' else now
                    report['host_elapsed_us'] = (stamp - start) // 1000
                    if 'entry_epoch_us' in report:
                        record['launch_to_dart_us'] = report['entry_epoch_us'] - launch_epoch_us
                    record['reports'].append(report)
                    checkpoint()
                    if args.sample_editors and report.get('name') == 'mtls_configure' and sum(p.get('name') == 'mtls_configure' for p in record['reports']) == 5:
                        def diagnostic():
                            time.sleep(2)
                            subprocess.run(['sample', str(proc.pid), '5', '-file', str(logs / 'editor-stacks.txt')], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                        threading.Thread(target=diagnostic, daemon=True).start()
                    if report['event'] == 'error':
                        raise RuntimeError(report['error'])
                    if report['event'] == 'first_frame':
                        if args.background_soak:
                            raise RuntimeError('Expected a background-capable build')
                        # Raster telemetry can precede AppKit launch readiness.
                        # Retry the activation request itself, not just isActive.
                        record['foreground'] = False
                        for attempt in range(5):
                            if activate_pid(proc.pid, timeout=.15):
                                record['foreground'] = True
                                break
                            time.sleep(.05)
                        record['foreground_attempts'] = attempt + 1
                        if not record['foreground']:
                            raise RuntimeError('Could not foreground measured process')
                    if report['event'] in ('seed', 'done', 'cleanup'):
                        break
                if proc.wait(timeout=15):
                    raise RuntimeError('App failed')
                record['complete'] = True
                checkpoint()
                return record
            finally:
                if proc.poll() is None:
                    proc.kill()
                    proc.wait()
    try:
        for count in args.counts:
            if args.runs == 0 and args.skip_workloads and not (
                    args.documents or args.uploads or args.typing):
                continue
            seeded = launch('seed', TABS=count)
            root = seeded['reports'][0]['directory']
            try:
                for i in range(args.runs):
                    variants = [args.baseline, args.executable] if args.baseline else [args.executable]
                    for executable in (variants if i % 2 == 0 else variants[::-1]):
                        launch('startup', executable=executable, STORAGE=root, TABS=count, SAMPLE=i)
                if count == 0:
                    for sample in range(args.typing):
                        builds = [args.baseline, args.executable] if args.baseline else [args.executable]
                        for executable in (builds if sample % 2 == 0 else builds[::-1]):
                            trial = launch('seed', TABS=0)['reports'][0]['directory']
                            try:
                                launch('typing', executable=executable, STORAGE=trial, SAMPLE=sample)
                            finally:
                                launch('cleanup', STORAGE=trial)
                if count == 0 and args.documents:
                    launch('documents', STORAGE=root)
                if count == 0 and args.uploads:
                    if args.baseline:
                        launch('uploads', executable=args.baseline, STORAGE=root)
                    launch('uploads', STORAGE=root)
                if count == 0 and not args.skip_workloads:
                    launch('workloads', STORAGE=root)
            finally:
                launch('cleanup', STORAGE=root)
        if args.session or args.background_soak:
            for theme in args.themes:
                trial = launch('seed', TABS=0)['reports'][0]['directory']
                try:
                    launch('background_soak' if args.background_soak else 'session',
                           STORAGE=trial, THEME=theme,
                           IDLE=args.idle_seconds, SOAK=args.soak_seconds)
                finally:
                    launch('cleanup', STORAGE=trial)
        result['complete'] = True
        checkpoint()
    except BaseException as error:
        result['failure'] = repr(error)
        checkpoint()
        raise
    finally:
        server.shutdown()


if __name__ == '__main__':
    main()
