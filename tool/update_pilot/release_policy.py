"""Classify a Getman release before building or exposing the signing environment."""
import os
import re
import subprocess
from pathlib import Path

# Independent of GitHub variables. Changing the trust anchor requires code review.
PUBLIC_KEY = "5ehse5httLBuFfR3+8mKT4ZajAj7mXWSs+hb6Psbj6Y="
NUMBER = r"(?:0|[1-9][0-9]{0,8})"
TAG = re.compile(rf"v{NUMBER}\.{NUMBER}\.{NUMBER}(-[A-Za-z0-9]+(?:[.-][A-Za-z0-9]+)*)?")


def release_channel(version, public_key):
    match = TAG.fullmatch(version)
    if not match:
        raise ValueError("Invalid version label")
    suffix = match.group(1)
    if suffix and not re.fullmatch(r"-beta\.[1-9][0-9]{0,8}", suffix):
        if suffix.lower().startswith("-beta"):
            raise ValueError("Use a numbered beta such as -beta.1")
        return "preview"
    if public_key != PUBLIC_KEY:
        raise ValueError("Missing or unexpected Getman release public key")
    return "beta" if suffix else "stable"


def main():
    version = os.environ["VERSION"]
    channel = release_channel(version, os.environ.get("GETMAN_UPDATE_PUBLIC_KEY"))
    event = os.environ["GITHUB_EVENT_NAME"]
    if event == "push":
        if os.environ["GITHUB_REF"] != f"refs/tags/{version}":
            raise ValueError("Expected an exact tag ref")
        if channel != "preview":
            subprocess.run(
                ["git", "merge-base", "--is-ancestor", "HEAD", "origin/master"],
                check=True,
            )
    elif event != "workflow_dispatch":
        raise ValueError("Unsupported release event")
    with Path(os.environ["GITHUB_OUTPUT"]).open("a", encoding="utf-8") as output:
        print(f"channel={channel}", file=output)
        if channel != "preview":
            print(f"public_key={PUBLIC_KEY}", file=output)


if __name__ == "__main__":
    main()
