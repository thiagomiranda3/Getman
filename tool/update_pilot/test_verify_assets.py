"""The public release must match the CI build even after upload."""
from pathlib import Path
import tempfile
import unittest

from verify_assets import check_metadata, compare, expected_files


class AssetTest(unittest.TestCase):
    def test_exact_public_files_and_flags(self):
        for version, channel, count in [("v1.15.0", "stable", 7),
                                       ("v1.15.0-beta.2", "beta", 7),
                                       ("v1.15.0-rc.1", "preview", 5)]:
            files = expected_files(version, channel)
            self.assertEqual(len(files), count)
            info = dict(tagName=version, isDraft=False, isPrerelease=channel != "stable",
                        assets=[{"name": f.name} for f in files])
            check_metadata(info, version, channel, files)
            for change in [dict(tagName="v2.0.0"), dict(isDraft=True),
                           dict(isPrerelease=channel == "stable"),
                           dict(assets=info["assets"][:-1]),
                           dict(assets=info["assets"] + [{"name": "extra"}])]:
                with self.assertRaises(ValueError):
                    check_metadata({**info, **change}, version, channel, files)

    def test_reject_each_modified_asset(self):
        files = expected_files("v1.15.0", "stable")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for file in files:
                (root / file.parent).mkdir(exist_ok=True)
                (root / file).write_text(file.name)
                (root / file.name).write_text(file.name)
            compare(root, root, files)
            for file in files:
                for content in ("", "tampered"):
                    (root / file.name).write_text(content)
                    with self.assertRaises(ValueError):
                        compare(root, root, files)
                (root / file.name).write_text(file.name)
