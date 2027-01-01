"""Summarize a native run and optionally check the Apple Silicon release budgets.

Reads only runner checkpoints. Keep the ordinal samples for auditability, omit
machine-local paths and derive every paired duration before taking percentiles.
"""
import argparse
import json
import math
from pathlib import Path
from statistics import median


# Calibrated for arm64 release on M3 Max with a warm filesystem. These are
# local comparison guardrails, not a service-level promise across devices.
STARTUP = {
    0: dict(launch_ms=600, workspace_ms=180, resident_mib=230, peak_mib=300),
    500: dict(launch_ms=780, workspace_ms=230, resident_mib=400, peak_mib=490),
}
MIB = 1024 ** 2
SAMPLES = dict(
    new_tab_frame=19, tab_ready=20, url_frame=30, send_frame=30, result_frame=30,
    cancel_frame=3, resize_frame=16, document_frame=1, search_frame=1,
    document_edit_frame=10, dense_send_frame=2, dense_result_frame=2,
    response_search_frame=1, response_refresh_frame=1,
)
# Fixed limits for the documented fixture, checked separately for each theme.
# Keep the full sample distribution to diagnose slow frames even on a pass.
MEDIAN_MS = dict(
    tab_ready=50, url_frame=50, result_frame=80, cancel_frame=80, resize_frame=100,
    search_frame=500, document_edit_frame=50, response_search_frame=200,
    response_refresh_frame=250,
)


def stats(values):
    numbers = list(values)
    if not numbers or not all(math.isfinite(v) and v >= 0 for v in numbers):
        raise ValueError('Missing or invalid sample')
    ordered = sorted(numbers)
    return dict(count=len(numbers), median=round(median(numbers), 3),
                p95=round(ordered[math.ceil(len(ordered) * .95) - 1], 3),
                maximum=round(ordered[-1], 3))


def frame_stats(frames):
    return {name + '_ms': stats(f[name + '_us'] / 1000 for f in frames)
            for name in ('build', 'raster', 'total')}


def one(reports, event):
    matches = [r for r in reports if r['event'] == event]
    if len(matches) != 1:
        raise ValueError(f'Expected one {event} event, found {len(matches)}')
    return matches[0]


def startup(run):
    sample = one(run['reports'], 'startup')
    done = one(run['reports'], 'done')
    return dict(
        launch_ms=(run['launch_to_dart_us'] + sample['workspace_frame_us']) / 1000,
        first_raster_ms=(run['launch_to_dart_us'] + sample['first_frame_us']) / 1000,
        workspace_ms=sample['workspace_frame_us'] / 1000,
        resident_mib=sample['rss'] / MIB,
        peak_mib=done['peak_rss'] / MIB,
    )


def session(run):
    reports = run['reports']
    start = one(reports, 'session_start')
    exercise = one(reports, 'session')
    if exercise['tabs'] != 20 or len(exercise['samples_us']['send_frame']) != 30:
        raise ValueError('Incomplete session exercise')
    idle = {}
    for hidden in (False, True):
        selected = [r for r in reports if r.get('hidden') is hidden]
        beginning = one(selected, 'idle_begin')
        end = one(selected, 'idle_end')
        info = end['process']
        idle['hidden' if hidden else 'visible'] = {
            'start': beginning['lifecycle'], 'end': end['lifecycle'],
            'frames': end['frames'], 'wall_seconds': round(info['wall_seconds'], 2),
            'cpu_percent_of_one_core': info['cpu_percent_of_one_core'],
            'rss_mib': round(info['rss_after'] / MIB, 2),
        }
    result = dict(
        theme=start['theme'], scale=start['scale'],
        lifecycle=[start['lifecycle'], exercise['lifecycle']],
        actions_ms={key: stats(v / 1000 for v in values)
                    for key, values in exercise['samples_us'].items()},
        frames=frame_stats(exercise['frames']),
        resident_mib=round(exercise['rss'] / MIB, 2),
        idle=idle,
    )
    samples = [r for r in reports if r['event'] == 'soak']
    if samples:
        result['soak'] = soak(samples)
    return result


def soak(samples):
    if any(s['tabs'] != 20 for s in samples):
        raise ValueError('Unexpected tab count during soak')
    last = samples[-1]
    gaps = [b['elapsed_ms'] - a['elapsed_ms'] for a, b in zip(samples, samples[1:])]
    if samples[0]['iteration'] or any(gap <= 0 for gap in gaps):
        raise ValueError('Unexpected soak ordering')
    # Compare full post-warm-up and final ten-minute windows, not a single
    # initial or final reading at an arbitrary point in the GC cycle.
    after = [s['rss'] / MIB for s in samples if 600000 <= s['elapsed_ms'] < 1200000]
    end = [s['rss'] / MIB for s in samples if s['elapsed_ms'] > last['elapsed_ms'] - 600000]
    growth = None
    if last['elapsed_ms'] >= 1800000 and after and end:
        growth = round(median(end) - median(after), 2)
    actions = {}
    for sample in samples:
        for key, values in sample['samples_us'].items():
            actions.setdefault(key, []).extend(v / 1000 for v in values)
    return dict(
        duration_s=round(last['elapsed_ms'] / 1000, 2),
        longest_gap_s=round(max(gaps, default=0) / 1000, 2),
        checkpoints=len(samples), lifecycle=sorted({s['lifecycle'] or 'unreported' for s in samples}),
        iterations=last['iteration'], sends=last['sends'] - samples[0]['sends'],
        switches=last['switches'] - samples[0]['switches'],
        rss_mib=stats(s['rss'] / MIB for s in samples),
        growth_mib=growth, actions_ms={k: stats(v) for k, v in actions.items()},
        resident_series=[[s['elapsed_ms'] // 1000, round(s['rss'] / MIB, 2)] for s in samples],
    )


def summarize(data):
    if not data.get('complete') or not data.get('runs') or any(
            not run.get('complete') for run in data['runs']):
        raise ValueError('Incomplete run. Preserve it as a diagnostic only.')
    startup_runs = {}
    trials = set()
    sessions = []
    for run in data['runs']:
        if run['mode'] == 'background_soak':
            reports = run['reports']
            start = one(reports, 'session_start')
            exercise = one(reports, 'session')
            one(reports, 'done')
            samples = [r for r in reports if r['event'] == 'soak']
            if (not samples or exercise['tabs'] != 20 or
                    len(exercise['samples_us']['send_frame']) != 30):
                raise ValueError('Incomplete background exercise')
            memory = soak(samples)
            # Explicit warm-up frames are unsuitable as a latency sample.
            del memory['actions_ms']
            sessions.append(dict(theme=start['theme'], mode=run['mode'], soak=memory))
            continue
        if run['mode'] not in ('session', 'startup'):
            continue
        if not run.get('foreground'):
            raise ValueError('The child never reached the foreground')
        if run['mode'] == 'session':
            sessions.append(session(run))
        else:
            trial = (run['executable'], run['variables']['TABS'], run['variables']['SAMPLE'])
            if trial in trials:
                raise ValueError('Duplicate startup sample')
            trials.add(trial)
            group = startup_runs.setdefault(str(run['variables']['TABS']), {})
            group.setdefault(run['executable'], []).append(startup(run))
    groups = {}
    for tab_count, builds in startup_runs.items():
        if len(builds) > 1:
            raise ValueError('Use a separate checkpoint per binary for budget checks')
        entries = next(iter(builds.values()))
        groups[tab_count] = {
            key: stats(row[key] for row in entries) for key in entries[0]
        }
    if not groups and not sessions:
        raise ValueError('No startup or session data')
    app = {k: v for k, v in data['app'].items() if k != 'executable'}
    return dict(revision=data['revision'], machine=data['machine'], app=app,
                hardware=data.get('hardware'), harness_sha256=data['harness_sha256'],
                startup=groups, sessions=sessions)


def check_startup(groups):
    failures = []
    for tabs, limits in STARTUP.items():
        sample = groups.get(str(tabs), {})
        for key, limit in limits.items():
            metric = sample.get(key)
            if not metric or metric['count'] < 10:
                failures.append(f'{tabs} tabs require 10 launches per build')
                break
            if metric['median'] > limit:
                failures.append(f'{tabs} tabs {key} median {metric["median"]} > {limit}')
    return failures


def check_interactive(sessions):
    if not sessions:
        return ['Missing session']
    failures = []
    for row in sessions:
        label = row['theme']
        if row.get('mode') == 'background_soak':
            failures.append(f'{label}: background memory cannot measure interactive latency')
            continue
        if row['lifecycle'] != ['resumed', 'resumed']:
            failures.append(f'{label}: session lost foreground')
        for name, count in SAMPLES.items():
            metric = row['actions_ms'].get(name)
            if not metric or metric['count'] != count:
                failures.append(f'{label}: {name} requires {count} samples')
            elif name in MEDIAN_MS and metric['median'] > MEDIAN_MS[name]:
                failures.append(f'{label}: {name} median {metric["median"]} > {MEDIAN_MS[name]} ms')
        for state, expected in [('visible', 'resumed'), ('hidden', 'hidden')]:
            idle = row['idle'][state]
            if (idle['start'] != expected or idle['end'] != expected or
                    idle['wall_seconds'] < 10):
                failures.append(f'{label}: invalid {state} interval')
        hidden = row['idle']['hidden']
        if hidden['frames'] > 1 or hidden['cpu_percent_of_one_core'] > 1:
            failures.append(f'{label}: unexpected hidden activity')
    return failures


def check_soak(sessions):
    if not sessions:
        return ['Missing soak']
    failures = []
    for row in sessions:
        label = row['theme']
        sample = row.get('soak')
        if not sample or sample['duration_s'] < 7200:
            failures.append(f'{label}: expected a two-hour soak')
            continue
        if (sample['checkpoints'] < 180 or sample['iterations'] < 1800 or
                sample.get('longest_gap_s', 0) > 90 or
                sample['sends'] != sample['iterations'] or
                sample['switches'] != sample['iterations']):
            failures.append(f'{label}: incomplete exercise or sampling gaps')
        growth = sample['growth_mib']
        if growth is None or growth > 64:
            failures.append(f'{label}: RSS growth {growth} MiB, expected at most 64 MiB')
    return failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('input', type=Path)
    parser.add_argument('--output', type=Path)
    parser.add_argument('--check-startup', action='store_true')
    parser.add_argument('--check-interactive', action='store_true')
    parser.add_argument('--check-soak', action='store_true')
    args = parser.parse_args()
    if args.output and args.output.resolve() == args.input.resolve():
        parser.error('Keep the original checkpoint')
    summary = summarize(json.loads(args.input.read_text()))
    formatted = json.dumps(summary, indent=2, allow_nan=False) + '\n'
    if args.output:
        args.output.write_text(formatted)
    else:
        print(formatted, end='')
    failures = []
    if args.check_startup:
        failures.extend(check_startup(summary['startup']))
    if args.check_interactive:
        failures.extend(check_interactive(summary['sessions']))
    if args.check_soak:
        failures.extend(check_soak(summary['sessions']))
    if failures:
        raise SystemExit('\n'.join(failures))


if __name__ == '__main__':
    main()
