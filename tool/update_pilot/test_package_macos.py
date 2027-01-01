"""Exercise the actual packaging loop with disposable command doubles."""
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import unittest

PACKAGE = Path(__file__).resolve().parents[1] / 'package_macos.sh'


class TestPackageMacOS(unittest.TestCase):
    def package(self, failure):
        with TemporaryDirectory(prefix="getman test ") as scratch:
            root = Path(scratch)
            doubles = {
                'codesign': 'exit 0',
                'lipo': 'exit 0',
                'ditto': 'mkdir -p "$4"',
                'sleep': 'echo "wait-$1" >> calls',
                'hdiutil': """
                    echo "$1" >> calls
                    if [ "$1" = create ]; then
                        case "$FAILURE" in
                            intel-retry|create-busy)
                                if [[ "${!#}" == *x86_64.dmg ]] &&
                                   [[ "$FAILURE" == create-busy || ! -e retried ]]; then
                                    touch retried
                                    echo 'hdiutil: create failed - Resource busy' >&2
                                    exit 7
                                fi
                                ;;
                            no-space)
                                echo 'hdiutil: create failed - No space left on device' >&2
                                exit 4
                                ;;
                        esac
                        exit 0
                    fi
                    if [ "$FAILURE" = verify-busy ] && [ ! -e retried ]; then
                        touch retried
                        echo 'hdiutil: verify failed - Resource busy' >&2
                        exit 1
                    fi
                    if [ "$FAILURE" = damaged ]; then
                        echo 'hdiutil: verify failed - checksum mismatch' >&2
                        exit 3
                    fi
                    if [[ "$FAILURE" == busy || ("$FAILURE" == transient && ! -f retried) ]]; then
                        touch retried
                        echo 'hdiutil: verify failed - Resource temporarily unavailable' >&2
                        exit 1
                    fi
                    echo "verified $2"
                """,
            }
            for command, body in doubles.items():
                script = root / command
                script.write_text('#!/bin/bash\nset -eu\n' + body + '\n')
                script.chmod(0o755)
            result = subprocess.run(
                ['bash', str(PACKAGE), 'v1.2.3'], cwd=root, capture_output=True,
                text=True, timeout=10,
                env=dict(os.environ, TMPDIR=scratch, FAILURE=failure,
                         PATH=scratch + os.pathsep + os.environ['PATH']),
            )
            return result, (root / 'calls').read_text().splitlines()

    def test_busy_intel_creation_retries_only_that_image_and_verifies_it(self):
        process, calls = self.package('intel-retry')
        self.assertEqual(process.returncode, 0, process.stderr)
        self.assertEqual(calls, ['create', 'verify', 'create', 'wait-1', 'create', 'verify'])
        for arch in ('arm64', 'x86_64'):
            self.assertIn(f'getman-v1.2.3-macos-{arch}.dmg', process.stdout)

    def test_persistent_creation_lock_cannot_reach_verification(self):
        process, calls = self.package('create-busy')
        self.assertEqual(process.returncode, 7)
        self.assertIn('Resource busy', process.stderr)
        self.assertEqual(calls, [
            'create', 'verify', 'create', 'wait-1', 'create', 'wait-2', 'create',
        ])

    def test_creation_failure_other_than_a_lock_is_final(self):
        process, calls = self.package('no-space')
        self.assertEqual(process.returncode, 4)
        self.assertIn('No space left on device', process.stderr)
        self.assertEqual(calls, ['create'])

    def test_busy_verify_retries_without_recreating_the_image(self):
        process, calls = self.package('verify-busy')
        self.assertEqual(process.returncode, 0, process.stderr)
        self.assertEqual(calls, ['create', 'verify', 'wait-1', 'verify', 'create', 'verify'])

    def test_transient_lock_verifies_both_without_recreating_images(self):
        process, calls = self.package('transient')
        self.assertEqual(process.returncode, 0, process.stderr)
        self.assertEqual(calls, ['create', 'verify', 'wait-1', 'verify', 'create', 'verify'])
        for arch in ('arm64', 'x86_64'):
            self.assertIn(f'getman-v1.2.3-macos-{arch}.dmg', process.stdout)

    def test_persistent_lock_aborts_before_next_image(self):
        process, calls = self.package('busy')
        self.assertEqual(process.returncode, 1)
        self.assertIn('Resource temporarily unavailable', process.stderr)
        self.assertEqual(calls, ['create', 'verify', 'wait-1', 'verify', 'wait-2', 'verify'])

    def test_real_corruption_fails_immediately_with_original_error(self):
        process, calls = self.package('damaged')
        self.assertEqual(process.returncode, 3)
        self.assertIn('checksum mismatch', process.stderr)
        self.assertEqual(calls, ['create', 'verify'])
