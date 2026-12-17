"""Regression tests for the Runner-only Xcode 27 Intel link adapter."""

from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
import link_media_kit_intel as adapter


class IntelLinkTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='Getman link ')
        self.addCleanup(directory.cleanup)
        root = Path(directory.name)
        objects = Path('Objects-normal/x86_64')
        self.app = (root / 'Runner.build/Release/Runner.build' / objects
                    / 'getman.LinkFileList')
        self.plugin = (root / 'media_kit_video.build/Release/media_kit_video-t.build'
                       / objects / 'media_kit_video.LinkFileList')
        self.app.parent.mkdir(parents=True)
        self.plugin.parent.mkdir(parents=True)
        self.original = 'before.o\n/path with spaces/media_kit_video.o\nafter.o\n'
        self.app.write_text(self.original)
        self.args = ['-target', 'x86_64-apple-macos12.0', '-filelist', str(self.app)]

    def test_original_swift_objects_keep_order_and_clang_status(self):
        objects = [self.plugin.parent / name for name in ['Texture.o', 'Plugin.o']]
        for obj in objects:
            obj.touch()
        self.plugin.write_text(''.join(f'{obj}\n' for obj in objects))

        def check_link(command):
            self.assertEqual(command[:-1], ['xcrun', 'clang'] + self.args[:-1])
            selected = Path(command[-1]).read_text().splitlines()
            self.assertEqual(selected, ['before.o', *map(str, objects), 'after.o'])
            return 23

        with patch.object(adapter.subprocess, 'call', side_effect=check_link) as clang:
            self.assertEqual(adapter.link(self.args), 23)
            self.assertFalse(Path(clang.call_args.args[0][-1]).exists())
        self.assertEqual(self.app.read_text(), self.original)

    def test_missing_input_stops_the_link(self):
        self.plugin.write_text('/nonexistent/Getman/Texture.o\n')
        with self.assertRaisesRegex(RuntimeError, 'Incomplete Swift objects'):
            adapter.link(self.args)

    def test_arm_and_unrelated_links_are_unchanged(self):
        with patch.object(adapter.subprocess, 'call') as clang:
            arm = ['-target', 'arm64-apple-macos12.0', *self.args[2:]]
            adapter.link(arm)
            clang.assert_called_once_with(['xcrun', 'clang', *arm])
            self.app.write_text('OtherPlugin.o\n')
            adapter.link(self.args)
            clang.assert_called_with(['xcrun', 'clang', *self.args])


if __name__ == '__main__':
    unittest.main()
