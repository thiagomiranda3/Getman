"""Carry CI outcomes separately from optional PR diagnostics. Python stdlib only."""
import json
import os
import re
import sys
from pathlib import Path


LABELS = {
    "codegen": "build_runner",
    "analyze": "flutter analyze",
    "architecture_lint": "architecture_lint",
    "lint_fixtures": "lint fixtures",
    "bloc_lint": "bloc_lint",
    "format": "dart format",
    "test": "flutter test",
}
JOBS = {"analysis": tuple(key for key in LABELS if key != "test"), "tests": ("test",)}
TAIL_BYTES = 8000


def coverage(path):
    """Use the exclusions from tool/coverage.sh. Coverage is informational."""
    found = hit = 0
    skip = False
    with path.open(encoding="utf-8", errors="replace") as data:
        for line in data:
            key, _, value = line.rstrip().partition(":")
            if key == "SF":
                skip = (value.endswith((".g.dart", "update_gate_io.dart", "dio_adapter_config_io.dart"))
                        or "/domain/repositories/" in value or Path(value).name == "main.dart")
            elif not skip and key in {"LF", "LH"} and value.isdecimal() and len(value) < 20:
                if key == "LF":
                    found += int(value)
                else:
                    hit += int(value)
    return f"{100 * hit / found:.1f}%  ({hit}/{found} lines)" if found else "n/a"


def tail(path):
    with path.open("rb") as log:
        log.seek(max(0, log.seek(0, os.SEEK_END) - TAIL_BYTES))
        text = log.read(TAIL_BYTES).decode("utf-8", errors="ignore")
    # Keep the job output bounded even if a tool produced binary data.
    text = re.sub(r"[\x00-\x08\x0b\x0c\x0e-\x1f]", "", text)
    return text


def record(job, env, root):
    gates = {key: env.get(key.upper(), "") for key in JOBS[job]}
    outputs = {
        "results": {"sha": env["GITHUB_SHA"], "gates": gates},
        "passed": all(value == "success" for value in gates.values()),
    }
    if env["GITHUB_EVENT_NAME"] == "pull_request":
        details = {}
        for key, status in gates.items():
            path = root / f"{key}.log"
            if status == "failure" and path.is_file() and not path.is_symlink():
                details[key] = tail(path)
        lcov = root / "coverage/lcov.info"
        if job == "tests" and lcov.is_file() and not lcov.is_symlink() and not lcov.parent.is_symlink():
            details["coverage"] = coverage(lcov)
        outputs["details"] = details
    return outputs


def read_object(text):
    try:
        value = json.loads(text)
    except ValueError:
        return {}
    return value if isinstance(value, dict) else {}


def summary(env):
    pr = env["GITHUB_EVENT_NAME"] == "pull_request"
    passed = {}
    details = {}
    failed_jobs = []
    for job, keys in JOBS.items():
        prefix = job.upper()
        if env.get(prefix + "_JOB") != "success":
            failed_jobs.append(job)
        result = read_object(env.get(prefix + "_RESULTS", ""))
        gates = result.get("gates")
        if result.get("sha") != env["GITHUB_SHA"] or not isinstance(gates, dict):
            gates = {}
        for key in keys:
            passed[key] = gates.get(key) == "success"
        if pr and gates:
            data = read_object(env.get(prefix + "_DETAILS", ""))
            for key in keys:
                if isinstance(data.get(key), str):
                    details[key] = data[key]
            if job == "tests" and isinstance(data.get("coverage"), str):
                details["coverage"] = data["coverage"]
    ok = not failed_jobs and all(passed.values())
    if pr:
        write_comment(env, ok, passed, failed_jobs, details)
    return {"passed": ok}


def write_comment(env, ok, passed, failed_jobs, details):
    number = env["PR_NUMBER"]
    if not re.fullmatch("[1-9][0-9]*", number):
        raise ValueError("Expected a pull request number")
    lines = ["## 🟢 CI — all checks passed" if ok else "## 🔴 CI — some checks failed",
             "", "| Check | Result |", "| :--- | :--- |"]
    for key, name in LABELS.items():
        note = " (codegen up to date)" if key == "codegen" else ""
        status = "✅ Passed" if passed[key] else "❌ Failed"
        lines.append(f"| `{name}`{note} | {status} |")
    lines.append("")
    for job in failed_jobs:
        if all(passed[key] for key in JOBS[job]):
            lines.extend([f"The {job} job did not finish successfully.", ""])
    if "coverage" in details:
        lines.extend([f"**Coverage (filtered):** {details['coverage']}", ""])
    for key, name in LABELS.items():
        if not passed[key] and key in details:
            # A log snippet must not close its own Markdown code block.
            snippet = details[key].replace("```", "'''")
            lines.extend([f"<details><summary>📄 <code>{name}</code> output</summary>",
                          "", "```", snippet, "```", "</details>", ""])
    url = f"{env['GITHUB_SERVER_URL']}/{env['GITHUB_REPOSITORY']}/actions/runs/{env['GITHUB_RUN_ID']}"
    lines.append(f"_Updated for `{env['GITHUB_SHA'][:7]}` · [view run]({url})_")
    target = Path(env["RUNNER_TEMP"]) / "ci-summary"
    target.mkdir(exist_ok=True)
    (target / "number.txt").write_text(number, encoding="ascii")
    (target / "comment.md").write_text("\n".join(lines) + "\n", encoding="utf-8")


def run(step, env, root):
    outputs = summary(env) if step == "summary" else record(step, env, root)
    with open(env["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        for key, value in outputs.items():
            output.write(f"{key}={json.dumps(value, ensure_ascii=False)}\n")


if __name__ == "__main__":
    run(sys.argv[1], os.environ, Path.cwd())
