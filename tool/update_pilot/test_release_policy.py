"""Exercise the tag and key boundary without creating tags or reading secrets."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

from release_policy import PUBLIC_KEY, main, release_channel


class ReleasePolicyTest(unittest.TestCase):
    def test_stable_build_requires_the_reviewed_public_key(self):
        for key in (None, "", "A" * 43 + "=", PUBLIC_KEY + "\n"):
            with self.subTest(key=key), self.assertRaises(ValueError):
                release_channel("v1.2.3", key)
        self.assertEqual(release_channel("v1.2.3", PUBLIC_KEY), "stable")
        self.assertEqual(release_channel("v1.2.3-dev.4", None), "preview")

    def test_numbered_betas_require_the_pinned_key(self):
        self.assertEqual(release_channel("v1.2.3-beta.10", PUBLIC_KEY), "beta")
        with self.assertRaises(ValueError):
            release_channel("v1.2.3-beta.10", None)
        for suffix in ("beta", "beta.0", "beta.01", "beta.1-dev", "BETA.2"):
            with self.assertRaises(ValueError):
                release_channel("v1.2.3-" + suffix, PUBLIC_KEY)

    def test_publisher_channel_cannot_override_flutter_sdk_channel(self):
        workflow = (Path(__file__).resolve().parents[2] / ".github/workflows/release.yml").read_text()
        # flutter-action reads CHANNEL from the job environment even when
        # 'with.channel' is explicitly stable.
        self.assertNotRegex(workflow, r"(?m)^ +CHANNEL:")
        self.assertIn("GETMAN_RELEASE_CHANNEL: ${{ needs.policy.outputs.channel }}", workflow)

    def test_rejects_ambiguous_tags_and_path_components(self):
        for value in ("1.2.3", "v01.2.3", "v1.2.3-", "v1.2.3/../x", "v1.2.3\n"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                release_channel(value, PUBLIC_KEY)

    @patch("release_policy.subprocess.run")
    def test_only_exact_tags_on_master_can_request_stable_signing(self, run):
        with tempfile.TemporaryDirectory() as folder:
            output = Path(folder) / "outputs"
            with patch.dict(os.environ, {
                "VERSION": "v1.2.3",
                "GITHUB_OUTPUT": str(output),
                "GETMAN_UPDATE_PUBLIC_KEY": PUBLIC_KEY,
                "GITHUB_EVENT_NAME": "push",
                "GITHUB_REF": "refs/heads/v1.2.3",
            }):
                with self.assertRaises(ValueError):
                    main()
                run.assert_not_called()
                os.environ["GITHUB_REF"] = "refs/tags/v1.2.3"
                run.side_effect = subprocess.CalledProcessError(1, "git")
                with self.assertRaises(subprocess.CalledProcessError):
                    main()
                self.assertFalse(output.exists())
                run.assert_called_once_with(
                    ["git", "merge-base", "--is-ancestor", "HEAD", "origin/master"],
                    check=True,
                )
                run.side_effect = None
                main()
                self.assertEqual(output.read_text(), f"channel=stable\npublic_key={PUBLIC_KEY}\n")


if __name__ == "__main__":
    unittest.main()
