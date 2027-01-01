"""Synthetic CI results. No Flutter SDK, network or repository token needed."""
import json
import tempfile
import unittest
from pathlib import Path

import checks


class ChecksTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(dir=Path(__file__).parent)
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.env = {
            "GITHUB_EVENT_NAME": "pull_request",
            "GITHUB_SHA": "a" * 40,
            "GITHUB_RUN_ID": "142",
            "GITHUB_SERVER_URL": "https://example.invalid",
            "GITHUB_REPOSITORY": "example/app",
            "PR_NUMBER": "51",
            "RUNNER_TEMP": str(self.root),
        }
        for gate in checks.LABELS:
            self.env[gate.upper()] = "success"

    def run_step(self, step):
        output = self.root / "outputs"
        output.write_text("")
        self.env["GITHUB_OUTPUT"] = str(output)
        checks.run(step, self.env, self.root)
        rows = [line.split("=", 1) for line in output.read_text().split("\n") if line]
        self.assertEqual(len(rows), len(dict(rows)))
        return dict(rows)

    def workers(self):
        for job in ("analysis", "tests"):
            output = self.run_step(job)
            prefix = job.upper()
            self.env[prefix + "_JOB"] = "success" if output["passed"] == "true" else "failure"
            self.env[prefix + "_RESULTS"] = output["results"]
            self.env[prefix + "_DETAILS"] = output.get("details", "")

    def comment(self):
        return (self.root / "ci-summary" / "comment.md").read_text()

    def test_green_pr_uses_same_coverage_filter_and_publisher_contract(self):
        (self.root / "coverage").mkdir()
        paths = ["main.dart", "lib/main.dart", "lib/model.g.dart", "lib/domain/repositories/r.dart",
                 "lib/update_gate_io.dart", "lib/dio_adapter_config_io.dart"]
        (self.root / "coverage/lcov.info").write_text(
            "".join(f"SF:{path}\nLF:55\nLH:55\n" for path in paths)
            + "SF:lib/real.dart\nLF:8\nLH:6\n"
        )
        self.workers()
        self.assertEqual(self.run_step("summary")["passed"], "true")
        self.assertEqual((self.root / "ci-summary/number.txt").read_text(), "51")
        comment = self.comment()
        self.assertIn("75.0%  (6/8 lines)", comment)
        self.assertIn("all checks passed", comment)
        self.assertIn("actions/runs/142", comment)
        self.assertEqual(comment.count("✅ Passed"), 7)
        self.assertNotIn("<details>", comment)

    def test_missing_skipped_cancelled_and_failed_results_are_not_success(self):
        for gate in checks.LABELS:
            for outcome in ("", "skipped", "cancelled", "failure"):
                with self.subTest(gate=gate, outcome=outcome):
                    self.env[gate.upper()] = outcome
                    self.workers()
                    self.assertIn("failure", (self.env["ANALYSIS_JOB"], self.env["TESTS_JOB"]))
                    # A successful job alone cannot hide a missing or failed gate.
                    self.env.update(ANALYSIS_JOB="success", TESTS_JOB="success")
                    self.assertEqual(self.run_step("summary")["passed"], "false")
                    self.assertIn("some checks failed", self.comment())
                    self.env[gate.upper()] = "success"

    def test_setup_failure_missing_worker_or_other_revision_is_red(self):
        self.workers()
        for key, values in (
            ("ANALYSIS_JOB", ("", "skipped", "failure", "cancelled")),
            ("TESTS_JOB", ("", "skipped", "failure", "cancelled")),
            ("ANALYSIS_RESULTS", ("", "[]", "bad json")),
            ("TESTS_RESULTS", ("", "{}")),
            ("GITHUB_SHA", ("b" * 40,)),
        ):
            original = self.env[key]
            for value in values:
                with self.subTest(key=key, value=value):
                    self.env[key] = value
                    self.assertEqual(self.run_step("summary")["passed"], "false")
                    self.assertIn("some checks failed", self.comment())
            self.env[key] = original

    def test_only_failure_tails_cross_jobs_as_data(self):
        self.env.update(TEST="failure", ANALYZE="failure")
        (self.root / "analyze.log").write_text("old" + "z" * 8100 + "\nlast analyzer line")
        (self.root / "test.log").write_text("flaky fixture\npassed=true\n``````\nend")
        (self.root / "codegen.log").write_text("successful output")
        self.workers()
        self.assertEqual(self.run_step("summary")["passed"], "false")
        comment = self.comment()
        self.assertIn("last analyzer line", comment)
        self.assertIn("flaky fixture", comment)
        self.assertNotIn("old", comment)
        self.assertNotIn("successful output", comment)
        self.assertEqual(comment.count("<details>"), 2)
        self.assertEqual(comment.count("```"), 4)
        self.assertNotIn("flaky fixture", self.env["TESTS_RESULTS"])
        self.assertTrue(json.loads(self.env["TESTS_DETAILS"]))

    def test_all_tails_fit_the_comment_even_with_non_ascii_or_binary_output(self):
        for gate in checks.LABELS:
            self.env[gate.upper()] = "failure"
            (self.root / f"{gate}.log").write_bytes(b"\xff" + ("ƛ" * 4000 + "end").encode())
        self.workers()
        self.assertEqual(self.run_step("summary")["passed"], "false")
        self.assertEqual(self.comment().count("<details>"), 7)
        self.assertLess(len(self.comment().encode()), 65536)

    def test_redacted_diagnostics_cannot_block_or_change_the_verdict(self):
        self.env["ANALYZE"] = "failure"
        self.workers()
        self.env["ANALYSIS_DETAILS"] = "***"
        self.assertEqual(self.run_step("summary")["passed"], "false")
        self.assertIn("flutter analyze", self.comment())

    def test_partial_rerun_reuses_success_only_for_the_same_commit(self):
        self.env["TEST"] = "failure"
        self.workers()
        self.assertEqual(self.run_step("summary")["passed"], "false")
        self.env.update(TEST="success", GITHUB_RUN_ATTEMPT="2")
        second = self.run_step("tests")
        self.env.update(TESTS_RESULTS=second["results"], TESTS_DETAILS="", TESTS_JOB="success")
        self.assertEqual(self.run_step("summary")["passed"], "true")

    def test_push_sends_no_logs_and_writes_no_pr_files(self):
        self.env.update(GITHUB_EVENT_NAME="push", TEST="failure")
        (self.root / "test.log").write_text("synthetic diagnostics")
        self.workers()
        self.assertEqual(self.env["TESTS_DETAILS"], "")
        self.assertNotIn("synthetic diagnostics", self.env["TESTS_RESULTS"])
        self.assertEqual(self.run_step("summary")["passed"], "false")
        self.env["TEST"] = "success"
        self.workers()
        self.assertEqual(self.run_step("summary")["passed"], "true")
        self.assertFalse((self.root / "ci-summary").exists())

    def test_pr_number_must_be_a_single_positive_integer(self):
        self.workers()
        self.env["PR_NUMBER"] = "51\nnumber=33"
        with self.assertRaises(ValueError):
            self.run_step("summary")
