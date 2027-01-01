"""Native release telemetry and budget checks using synthetic samples."""
import json
import unittest

from session_metrics import interval, parse_process
from session_report import check_startup, session, soak, stats, summarize


def launch(count, index=1):
    return dict(mode='startup', complete=True, foreground=True, executable='/tmp/getman',
                variables={'TABS': count, 'SAMPLE': index}, launch_to_dart_us=300000,
                reports=[dict(event='startup', first_frame_us=24000, workspace_frame_us=120000,
                              rss=180 * 1024**2), dict(event='done', peak_rss=220 * 1024**2)])


def checkpoint():
    return dict(complete=True, runs=[launch(count, i) for count in (0, 500) for i in range(10)],
                revision='synthetic', machine='test', harness_sha256={},
                app=dict(executable='/tmp/getman', bundle_bytes=1))


class TestSessionMetrics(unittest.TestCase):
    def test_one_core_and_resident_memory(self):
        start = parse_process('  1:59.50  102400 ', 0)
        end = parse_process('  00:02:00.25  101376 ', 3000000000)
        sample = interval(start, end)
        self.assertEqual(sample['cpu_percent_of_one_core'], 25)
        self.assertEqual(sample['rss_after'], 99 * 1024**2)
        self.assertEqual(parse_process('1-01:00:01.50 14', 1)['cpu_seconds'], 90001.5)
        with self.assertRaises(ValueError):
            interval(end, start)

    def test_nearest_rank_without_outlier_removal(self):
        self.assertEqual(stats(range(1, 21)), dict(count=20, median=10.5, p95=19, maximum=20))
        for invalid in ([], [-1], [float('inf')], [float('nan')]):
            with self.assertRaises(ValueError):
                stats(invalid)

    def test_launch_is_paired_and_local_paths_are_excluded(self):
        source = checkpoint()
        source['runs'][0]['launch_to_dart_us'] = 450000
        source['runs'][0]['reports'][0]['workspace_frame_us'] = 100000
        source['runs'][1]['reports'][0]['workspace_frame_us'] = 190000
        report = summarize(source)
        self.assertNotIn('/tmp/', json.dumps(report))
        self.assertEqual(report['startup']['0']['launch_ms']['maximum'], 550)
        self.assertEqual(report['startup']['500']['first_raster_ms']['median'], 324)
        self.assertEqual(check_startup(report['startup']), [])

    def test_incomplete_or_ambiguous_launch_data_is_rejected(self):
        for mutation in (
                lambda s: s.update(complete=False),
                lambda s: s.update(runs=[]),
                lambda s: s['runs'][0].update(complete=False),
                lambda s: s['runs'][0].update(foreground=False),
                lambda s: s['runs'][0].update(executable='/different'),
                lambda s: s['runs'][0]['reports'].pop()):
            source = checkpoint()
            mutation(source)
            with self.assertRaises(ValueError):
                summarize(source)

    def test_startup_gate_rejects_regressions_and_missing_profiles(self):
        source = checkpoint()
        for row in source['runs']:
            if row['variables']['TABS'] == 0:
                row['reports'][0]['rss'] = 300 * 1024**2
            else:
                row['launch_to_dart_us'] = 900000
        failures = check_startup(summarize(source)['startup'])
        self.assertIn('0 tabs resident_mib', failures[0])
        self.assertIn('500 tabs launch_ms', failures[1])
        source['runs'].pop()
        self.assertIn('10 launches', check_startup(summarize(source)['startup'])[-1])
        self.assertEqual(len(check_startup({})), 2)

    def test_missing_idle_measurement_fails_the_session(self):
        sample = dict(event='session', tabs=20, samples_us={'send_frame': [20] * 30})
        with self.assertRaisesRegex(ValueError, 'idle_begin'):
            session({'reports': [dict(event='session_start'), sample]})

    def test_soak_uses_window_medians_and_checks_the_tab_count(self):
        rows = [dict(event='soak', elapsed_ms=t*1000, tabs=20, sends=t+30,
                     switches=t+20, iteration=t, samples_us={'send_frame':[15500]},
                     rss=(200 if t < 6500 else 204) * 1024**2, lifecycle='resumed')
                for t in range(0, 7201, 30)]
        rows[-1]['rss'] = 285 * 1024**2
        summary = soak(rows)
        self.assertEqual(summary['sends'], 7200)
        self.assertEqual(summary['growth_mib'], 4)
        self.assertEqual(summary['rss_mib']['maximum'], 285)
        self.assertEqual(summary['actions_ms']['send_frame']['median'], 15.5)
        self.assertIsNone(soak(rows[:3])['growth_mib'])
        rows[12]['tabs'] = 21
        with self.assertRaises(ValueError):
            soak(rows)


class TestInteractiveBudgets(unittest.TestCase):
    def test_ambiguous_samples_are_not_extra_trials(self):
        data = checkpoint()
        data['runs'][0] = data['runs'][1]
        with self.assertRaisesRegex(ValueError, 'Duplicate startup'):
            summarize(data)

    def test_interactive_gate_checks_all_actions_and_actual_backgrounding(self):
        from session_report import check_interactive, SAMPLES
        idle = {
            'hidden': dict(start='hidden', end='hidden', wall_seconds=20,
                           frames=0, cpu_percent_of_one_core=0),
            'visible': dict(start='resumed', end='resumed', wall_seconds=20,
                            frames=240, cpu_percent_of_one_core=10),
        }
        actions = {key: stats([12] * count) for key, count in SAMPLES.items()}
        row = dict(theme='test', lifecycle=['resumed', 'resumed'], idle=idle,
                   actions_ms=actions)
        self.assertEqual(check_interactive([row]), [])
        self.assertTrue(check_interactive([]))
        idle['hidden']['end'] = 'resumed'
        idle['visible']['wall_seconds'] = 2
        actions['document_edit_frame'] = stats([115] * 10)
        actions.pop('cancel_frame')
        failures = '\n'.join(check_interactive([row]))
        for term in ('hidden', 'visible', 'document_edit_frame', 'cancel_frame'):
            self.assertIn(term, failures)
        self.assertNotIn('send_frame', failures)

    def test_background_memory_cannot_stand_in_for_interactive_latency(self):
        from session_report import check_interactive, check_soak
        rows = [dict(event='soak', elapsed_ms=t*1000, tabs=20, sends=t//3+32,
                     switches=t//3+20, iteration=t//3, samples_us={},
                     rss=198 * 1024**2, lifecycle='hidden') for t in range(0, 7201, 30)]
        source = checkpoint()
        source['runs'] = [dict(mode='background_soak', complete=True,
                              reports=[dict(event='session_start', theme='classic'),
                                       dict(event='session', tabs=20,
                                            samples_us={'send_frame': [7]*30}),
                                       *rows, dict(event='done')])]
        summary = summarize(source)
        self.assertEqual(summary['startup'], {})
        sessions = summary['sessions']
        self.assertEqual(sessions[0]['mode'], 'background_soak')
        self.assertNotIn('actions_ms', sessions[0])
        self.assertNotIn('actions_ms', sessions[0]['soak'])
        self.assertTrue(check_interactive(sessions))
        self.assertEqual(check_soak(sessions), [])
        source['runs'][0]['reports'].pop()
        with self.assertRaises(ValueError):
            summarize(source)

    def test_missing_rounds_do_not_qualify_as_a_continuous_soak(self):
        from session_report import check_soak
        rows = [dict(event='soak', elapsed_ms=t*1000, tabs=20, sends=t//3+32,
                     switches=t//3+20, iteration=t//3, samples_us={},
                     rss=198 * 1024**2, lifecycle='resumed') for t in range(0, 7201, 30)]
        del rows[40:65]
        self.assertTrue(check_soak([dict(theme='classic', soak=soak(rows))]))

    def test_soak_requires_two_hours_and_two_comparable_memory_windows(self):
        from session_report import check_soak
        self.assertTrue(check_soak([]))
        self.assertTrue(check_soak([dict(theme='missing')]))
        soak_result = dict(duration_s=7201, sends=2317, switches=2317,
                           iterations=2317, growth_mib=12, checkpoints=231)
        row = dict(theme='classic', soak=soak_result)
        self.assertEqual(check_soak([row]), [])
        for change in [dict(duration_s=7199), dict(growth_mib=None),
                       dict(growth_mib=105), dict(sends=0), dict(switches=22),
                       dict(checkpoints=5)]:
            incomplete = dict(row, soak={**soak_result, **change})
            self.assertTrue(check_soak([incomplete]), change)
