"""Host-side sampling for disposable desktop sessions. No system-wide sampling."""
import os
import subprocess
import time


def process_snapshot(pid):
    if type(pid) is not int or pid < 1:
        raise ValueError('Expected a child PID')
    line = subprocess.check_output(
        ['ps', '-p', str(pid), '-o', 'time=,rss='],
        env=dict(os.environ, LC_ALL='C'), text=True, timeout=5,
    )
    return parse_process(line, time.monotonic_ns())


def parse_process(line, now):
    duration, rss = line.split()
    # Darwin ps uses minutes:seconds.hundredths. Some hosts include hours
    # and a day count on longer runs. RSS from ps is in KiB.
    days, _, clock = duration.rpartition('-')
    elapsed = 0
    for field in clock.split(':'):
        elapsed = elapsed * 60 + float(field)
    return dict(time_ns=now, cpu_seconds=elapsed + int(days or 0) * 86400,
                rss=int(rss) * 1024)


def interval(before, after):
    wall = (after['time_ns'] - before['time_ns']) / 1e9
    cpu = after['cpu_seconds'] - before['cpu_seconds']
    if wall <= 0 or cpu < 0:
        raise ValueError('Non-monotonic process readings')
    return dict(wall_seconds=wall, cpu_seconds=round(cpu, 4),
                cpu_percent_of_one_core=round(100 * cpu / wall, 3),
                rss_before=before['rss'], rss_after=after['rss'])
