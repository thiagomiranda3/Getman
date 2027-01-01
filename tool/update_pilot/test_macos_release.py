"""Reject mismatched Sparkle feeds and preserve the Getman sandbox."""
import base64
import json
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

import macos_release as release


class MacOSReleaseTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.runner = self.root / "macos/Runner"
        self.runner.mkdir(parents=True)
        self.info = self.runner / "Info.plist"
        self.info.write_bytes(plistlib.dumps({"CFBundleName": "getman"}))
        self.entitlements = self.runner / "Release.entitlements"
        self.permissions = {"com.apple.security.app-sandbox": True,
                            "com.apple.security.files.bookmarks.app-scope": True}
        self.entitlements.write_bytes(plistlib.dumps(self.permissions))

    def test_stable_configures_trust_without_granting_download_consent(self):
        release.configure(self.root, "stable")
        info = plistlib.loads(self.info.read_bytes())
        self.assertEqual(info["SUPublicEDKey"], release.PUBLIC_KEY)
        self.assertEqual(info["SUFeedURL"], release.FEED)
        for name in ("SURequireSignedFeed", "SUVerifyUpdateBeforeExtraction",
                     "SURequireFeedBundleIdentifier", "SUEnableInstallerLauncherService"):
            self.assertIs(info[name], True)
        self.assertIs(info["SUAutomaticallyUpdate"], False)
        self.assertIs(info["SUEnableAutomaticChecks"], False)
        self.assertEqual(info["SUSignedFeedFailureExpirationInterval"], 0)
        permissions = plistlib.loads(self.entitlements.read_bytes())
        for k, v in self.permissions.items():
            self.assertEqual(permissions[k], v)
        self.assertEqual(len(permissions["com.apple.security.temporary-exception.mach-lookup.global-name"]), 2)
        release.configure(self.root, "stable")
        self.assertEqual(permissions, plistlib.loads(self.entitlements.read_bytes()))
        self.assertEqual(json.loads((self.root / "build/macos-update/defines.json").read_text()),
                         {"GETMAN_SPARKLE": True})

    def test_beta_and_preview_do_not_follow_the_stable_feed(self):
        before = self.info.read_bytes(), self.entitlements.read_bytes()
        for channel in ("beta", "preview"):
            release.configure(self.root, channel)
            self.assertEqual((self.info.read_bytes(), self.entitlements.read_bytes()), before)
            self.assertEqual(json.loads((self.root / "build/macos-update/defines.json").read_text()),
                             {"GETMAN_SPARKLE": False})
        with self.assertRaises(ValueError):
            release.configure(self.root, "unknown")

    def test_refuses_unsandboxed_or_local_test_distribution(self):
        self.entitlements.write_bytes(plistlib.dumps({"com.apple.security.app-sandbox": False}))
        with self.assertRaises(ValueError):
            release.configure(self.root, "stable")
        self.entitlements.write_bytes(plistlib.dumps(self.permissions))
        self.info.write_bytes(plistlib.dumps({"FlutterUpdateKitLocalTesting": True}))
        with self.assertRaises(ValueError):
            release.configure(self.root, "stable")

    def feed(self):
        archive = self.root / release.archive_name("v1.38.1")
        archive.write_bytes(b"archived application")
        doc = ET.Element("rss")
        channel = ET.SubElement(doc, "channel")
        ET.SubElement(channel, release.SPARKLE + "bundleIdentifier").text = release.IDENTIFIER
        item = ET.SubElement(channel, "item")
        ET.SubElement(item, release.SPARKLE + "version").text = "99"
        ET.SubElement(item, release.SPARKLE + "shortVersionString").text = "1.38.1"
        enclosure = ET.SubElement(item, "enclosure", {
            "url": release.REPOSITORY + "/releases/download/v1.38.1/" + archive.name,
            "length": str(archive.stat().st_size),
            release.SPARKLE + "edSignature": base64.b64encode(bytes(64)).decode(),
        })
        return doc, channel, item, enclosure, archive

    def test_feed_binds_version_build_archive_size_and_application(self):
        changes = [lambda c, i, e: e.set("url", "https://example.org/getman.zip"),
                   lambda c, i, e: e.set("length", "1"),
                   lambda c, i, e: e.set(release.SPARKLE + "edSignature", ""),
                   lambda c, i, e: setattr(i.find(release.SPARKLE + "version"), "text", "98"),
                   lambda c, i, e: setattr(i.find(release.SPARKLE + "shortVersionString"), "text", "1.38.0"),
                   lambda c, i, e: setattr(c.find(release.SPARKLE + "bundleIdentifier"), "text", "another.app"),
                   lambda c, i, e: ET.SubElement(c, "item"),
                   lambda c, i, e: ET.SubElement(i, "enclosure"),
                   lambda c, i, e: ET.SubElement(i, release.SPARKLE + "deltas")]
        for mutate in changes:
            doc, channel, item, enclosure, archive = self.feed()
            file = self.root / "appcast.xml"
            ET.ElementTree(doc).write(file)
            release.check_feed(file, archive, "v1.38.1", "99")
            mutate(channel, item, enclosure)
            ET.ElementTree(doc).write(file)
            with self.assertRaises(ValueError):
                release.check_feed(file, archive, "v1.38.1", "99")

    def test_nonstable_tags_cannot_publish_to_the_stable_feed(self):
        for tag in ("1.38.1", "v01.38.1", "v1.38.1-beta.1", "v1.38.1/../evil", "v1.38.1\n"):
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                release.archive_name(tag)

    def test_absent_key_leaves_the_feed_unpublished(self):
        out = self.root / "build/macos/installers"
        out.mkdir(parents=True)
        (out / release.archive_name("v1.38.1")).write_bytes(b"archive")
        with patch.object(release, "check_bundle", return_value="99"), patch.dict(
                "os.environ", {}, clear=True), patch.object(release.subprocess, "run") as command:
            with self.assertRaisesRegex(ValueError, "Missing Sparkle signing key"):
                release.sign(self.root, "v1.38.1")
            command.assert_not_called()
        self.assertFalse((out / "appcast.xml").exists())

    def test_bundle_comparison_keeps_framework_links_bytes_and_execute_permissions(self):
        import shutil
        before = self.root / "before.app"
        framework = before / "Contents/Frameworks/Example.framework"
        version = framework / "Versions/A"
        version.mkdir(parents=True)
        executable = version / "Example"
        executable.write_bytes(b"application bytes")
        executable.chmod(0o755)
        (framework / "Versions/Current").symlink_to("A")
        (framework / "Example").symlink_to("Versions/Current/Example")
        after = self.root / "after.app"
        shutil.copytree(before, after, symlinks=True)
        baseline = release.bundle_contents(before)
        self.assertEqual(release.bundle_contents(after), baseline)
        target = after / executable.relative_to(before)
        target.write_bytes(b"different bytes")
        self.assertNotEqual(release.bundle_contents(after), baseline)
        target.write_bytes(executable.read_bytes())
        target.chmod(0o644)
        self.assertNotEqual(release.bundle_contents(after), baseline)
        target.chmod(0o755)
        link = after / (framework / "Example").relative_to(before)
        link.unlink()
        link.symlink_to("Versions/A/Example")
        self.assertNotEqual(release.bundle_contents(after), baseline)


if __name__ == "__main__":
    unittest.main()
