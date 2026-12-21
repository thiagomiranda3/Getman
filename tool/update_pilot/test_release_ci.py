"""Exercise the automatic signing boundary without a real tag or private key."""
import unittest
from unittest.mock import patch

import release_ci as ci


SHA = "a" * 40
TAG = {
    "GITHUB_REPOSITORY": ci.REPO, "GITHUB_REPOSITORY_ID": str(ci.REPO_ID),
    "GITHUB_EVENT_NAME": "push", "GITHUB_REF": "refs/tags/v1.16.0",
    "GITHUB_REF_PROTECTED": "true", "VERSION": "v1.16.0",
    "GITHUB_ACTOR_ID": str(ci.OWNER_ID), "GITHUB_TRIGGERING_ACTOR": "thiagomiranda3",
    "GITHUB_SHA": SHA,
}


def result(workflow):
    run = dict(id=1, path=f".github/workflows/{workflow}", event="push",
               head_sha=SHA, head_branch="master", status="completed", conclusion="success",
               repository={"id": ci.REPO_ID}, head_repository={"id": ci.REPO_ID})
    jobs = [dict(name=name, run_id=1, head_sha=SHA, status="completed", conclusion="success")
            for name in sorted(ci.REQUIRED[workflow])]
    return [{"workflow_runs": [run]}, {"jobs": jobs}]


class ReleaseCITest(unittest.TestCase):
    @patch("release_ci.subprocess.run")
    @patch("release_ci.subprocess.check_output", return_value=SHA + "\n")
    def test_owner_tag_and_master_rehearsal_only(self, _checkout, ancestry):
        self.assertEqual(ci.verify_source(TAG), SHA)
        ancestry.assert_called_once_with(
            ["git", "merge-base", "--is-ancestor", SHA, "origin/master"], check=True)
        self.assertEqual(ci.verify_source(dict(TAG, GITHUB_EVENT_NAME="workflow_dispatch",
                                               GITHUB_REF="refs/heads/master")), SHA)
        for change in [
            dict(GITHUB_REF="refs/heads/v1.16.0"), dict(GITHUB_REF="refs/tags/v1.16.1"),
            dict(GITHUB_ACTOR_ID="9"), dict(GITHUB_TRIGGERING_ACTOR="other"),
            dict(GITHUB_REF_PROTECTED="false"), dict(GITHUB_SHA="b" * 40),
            dict(GITHUB_REPOSITORY_ID="2"), dict(GITHUB_EVENT_NAME="pull_request"),
        ]:
            with self.subTest(change=change), self.assertRaises(ValueError):
                ci.verify_source({**TAG, **change})

    @patch("release_ci.api")
    def test_no_pr_other_commit_or_failed_run(self, api):
        for change in [
            dict(event="pull_request"), dict(event="workflow_dispatch"),
            dict(head_sha="b" * 40), dict(head_branch="feature"),
            dict(head_repository={"id": 2}), dict(path=".github/workflows/fake.yml"),
            dict(conclusion="failure"), dict(conclusion="cancelled"), dict(conclusion="skipped"),
        ]:
            runs, jobs = result("ci.yml")
            runs["workflow_runs"][0].update(change)
            api.side_effect = [runs, jobs]
            with self.subTest(change=change), self.assertRaises(ValueError):
                ci.passed("ci.yml", SHA)

    @patch("release_ci.api")
    def test_every_required_job_must_match_and_pass(self, api):
        for workflow in ci.REQUIRED:
            for change in [None, dict(conclusion="skipped"), dict(conclusion="failure"),
                           dict(head_sha="b" * 40), dict(run_id=2)]:
                runs, jobs = result(workflow)
                if change is None:
                    jobs["jobs"].pop()
                else:
                    jobs["jobs"][0].update(change)
                api.side_effect = [runs, jobs]
                with self.subTest(workflow=workflow, change=change), self.assertRaises(ValueError):
                    ci.passed(workflow, SHA)

    @patch("release_ci.time.sleep")
    @patch("release_ci.api")
    def test_wait_for_both_workflows_and_fail_closed_on_timeout(self, api, sleep):
        running = result("scripting-native.yml")[0]
        running["workflow_runs"][0].update(status="in_progress", conclusion=None)
        api.side_effect = [{"workflow_runs": []}, running, *result("ci.yml"),
                           *result("scripting-native.yml")]
        ci.wait_for_ci(SHA)
        sleep.assert_called_once_with(30)
        api.side_effect = [{"workflow_runs": []}, running]
        with self.assertRaises(TimeoutError):
            ci.wait_for_ci(SHA, timeout=0)
