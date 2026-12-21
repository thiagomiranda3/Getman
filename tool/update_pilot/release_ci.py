"""Require successful master push workflows for the exact release commit."""
import json
import os
import re
import subprocess
import time

REPO = "thiagomiranda3/Getman"
REPO_ID = 1150758595
OWNER_ID = 4466443
REQUIRED = {
    "ci.yml": {
        "Analyze, Lint & Test",
        "Build (web smoke)",
        "Secret scan (gitleaks)",
        "OSV-Scanner (dependency vulnerabilities)",
    },
    "scripting-native.yml": {
        f"QuickJS and release ({platform})" for platform in ("linux", "windows", "macos")
    },
}


def api(path):
    return json.loads(subprocess.check_output(
        ["gh", "api", f"repos/{REPO}/actions/{path}"], text=True, timeout=30
    ))


def passed(workflow, sha):
    # Filter before selecting the newest run. Never fall back to an earlier
    # success if a new push or rerun is pending or failed.
    runs = api(f"workflows/{workflow}/runs?event=push&branch=master&head_sha={sha}&per_page=1")["workflow_runs"]
    if not runs:
        return False
    run = runs[0]
    if (run["event"] != "push" or run["head_branch"] != "master" or
            run["head_sha"] != sha or run["path"] != f".github/workflows/{workflow}" or
            run["repository"]["id"] != REPO_ID or run["head_repository"]["id"] != REPO_ID):
        raise ValueError(f"Unexpected source for {workflow}")
    if run["status"] != "completed":
        return False
    if run["conclusion"] != "success":
        raise ValueError(f"{workflow} run {run['id']} did not pass")
    jobs = api(f"runs/{run['id']}/jobs?filter=latest&per_page=100")["jobs"]
    for name in REQUIRED[workflow]:
        matches = [job for job in jobs if job["name"] == name]
        if len(matches) != 1:
            raise ValueError(f"Expected one result for {name}")
        job = matches[0]
        if (job["run_id"] != run["id"] or job["head_sha"] != sha or
                job["status"] != "completed" or job["conclusion"] != "success"):
            raise ValueError(f"Required job did not pass: {name}")
    print(f"Verified {workflow} run {run['id']} for {sha}", flush=True)
    return True


def wait_for_ci(sha, timeout=45 * 60):
    if not re.fullmatch("[0-9a-f]{40}", sha):
        raise ValueError("Invalid commit SHA")
    deadline = time.monotonic() + timeout
    while True:
        pending = [name for name in REQUIRED if not passed(name, sha)]
        if not pending:
            return
        if time.monotonic() >= deadline:
            raise TimeoutError(f"No passing master CI for {sha}: {pending}")
        print(f"Waiting for master checks on {sha}: {pending}", flush=True)
        time.sleep(30)


def verify_source(env):
    if env["GITHUB_REPOSITORY_ID"] != str(REPO_ID) or env["GITHUB_REPOSITORY"] != REPO:
        raise ValueError("Unexpected repository")
    if env["GITHUB_EVENT_NAME"] == "push":
        if (env["GITHUB_REF"] != "refs/tags/" + env["VERSION"] or
                env["GITHUB_REF_PROTECTED"] != "true" or
                env["GITHUB_ACTOR_ID"] != str(OWNER_ID) or
                env["GITHUB_TRIGGERING_ACTOR"] != REPO.split("/")[0]):
            raise ValueError("Expected a protected version tag created by the owner")
    elif env["GITHUB_EVENT_NAME"] != "workflow_dispatch" or env["GITHUB_REF"] != "refs/heads/master":
        raise ValueError("Expected a master rehearsal or protected tag push")
    sha = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    if sha != env["GITHUB_SHA"]:
        raise ValueError("Unexpected checkout")
    subprocess.run(["git", "merge-base", "--is-ancestor", sha, "origin/master"], check=True)
    return sha


if __name__ == "__main__":
    wait_for_ci(verify_source(os.environ))
