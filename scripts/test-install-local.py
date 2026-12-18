"""Offline installer checks. No login session, personal keychain or installed copy is used."""
from dataclasses import replace
import os
from pathlib import Path
from contextlib import redirect_stderr
import io
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

import install_local as local


class LocalInstallTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.app = self.root / "staged/iTools.app"
        self.destination = self.root / "applications/iTools.app"
        self.backups = self.root / "backups"
        self.log = self.root / "lifecycle"
        self.helper = self.root / "test-helper"
        self.helper.write_text('''#!/bin/sh
cd "$(dirname "$0")"
echo "$1" >> lifecycle
if [ "$1" = quit ]; then
    [ ! -e refuseQuit ] || exit 2
    echo running
elif [ -f failLaunch ] && [ -e "$2/Contents/Resources/new" ]; then
    if [ -e failRollback ]; then touch refuseQuit; fi
    exit 3
fi
''')
        self.helper.chmod(0o700)
        for app, version, build, marker in [(self.app, "0.0.0", "67", "new"),
                                             (self.destination, "0.18.2", "66", "old")]:
            contents = app / "Contents"
            (contents / "MacOS").mkdir(parents=True)
            (contents / "Resources").mkdir()
            (contents / "Resources" / marker).touch()
            shutil.copy("/usr/bin/true", contents / "MacOS/ITools")
            (contents / "Info.plist").write_bytes(plistlib.dumps({
                "CFBundleIdentifier": "app.itools.mac", "CFBundleExecutable": "ITools",
                "CFBundlePackageType": "APPL", "CFBundleVersion": build,
                "CFBundleShortVersionString": version
            }))
            subprocess.run(["codesign", "--force", "--sign", "-", app], capture_output=True, check=True)
        self.old = local.inspect(self.destination)
        self.new = local.inspect(self.app)

    def install(self):
        # The trust gate is exercised separately. Use real signed files for transfer/rollback.
        with patch.object(local, "check_permissions") as permissions:
            local.install(self.app, self.destination, self.old, self.new, self.helper, self.backups)
            permissions.assert_called_once_with(self.destination)

    def test_signature_guard(self):
        self.assertFalse(self.old.requirement)
        fixed = replace(self.new, requirement="certificate A")
        local.compare(None, fixed, False)
        local.compare(replace(self.old, requirement="certificate A"), fixed, False)
        for old in (self.old, replace(self.old, requirement="certificate B")):
            with self.assertRaisesRegex(ValueError, "--allow-signature-change"):
                local.compare(old, fixed, False)
            local.compare(old, fixed, True)
        with self.assertRaisesRegex(ValueError, "固定签名"):
            local.compare(fixed, self.new, True)
        self.assertFalse(self.log.exists())

    def test_replace_and_backup(self):
        self.install()
        self.assertEqual(local.inspect(self.destination), self.new)
        self.assertFalse((self.destination / "Contents/Resources/old").exists())
        self.assertEqual(self.log.read_text(), "quit\nlaunch\n")
        archive, = self.backups.glob("*.zip")
        with ZipFile(archive) as backup:
            self.assertIn("iTools.app/Contents/Resources/old", backup.namelist())

    def test_quit_refused(self):
        (self.root / "refuseQuit").touch()
        with self.assertRaises(subprocess.CalledProcessError):
            self.install()
        self.assertEqual(local.inspect(self.destination), self.old)
        self.assertEqual(self.log.read_text(), "quit\n")

    def test_rollback(self):
        (self.root / "failLaunch").touch()
        with self.assertRaises(subprocess.CalledProcessError):
            self.install()
        self.assertEqual(local.inspect(self.destination), self.old)
        self.assertEqual(self.log.read_text(), "quit\nlaunch\nquit\nlaunch\n")

    def test_refused_rollback_retains_original(self):
        (self.root / "failLaunch").touch()
        (self.root / "failRollback").touch()
        diagnostic = io.StringIO()
        with redirect_stderr(diagnostic), self.assertRaises(subprocess.CalledProcessError):
            self.install()
        original, = self.destination.parent.glob(".itools-install-*/previous.bundle")
        archive, = self.backups.glob("*.zip")
        self.assertEqual(local.inspect(original), self.old)
        self.assertIn(str(original), diagnostic.getvalue())
        self.assertIn(str(archive), diagnostic.getvalue())
        self.assertEqual(self.log.read_text(), "quit\nlaunch\nquit\n")

    def test_unexpected_destination(self):
        link = self.root / "link.app"
        link.symlink_to(self.destination)
        with self.assertRaisesRegex(ValueError, "符号链接"):
            local.inspect(link)
        self.old = replace(self.old, build=999)
        with self.assertRaisesRegex(ValueError, "变化"):
            self.install()
        self.assertFalse(self.log.exists())

    def test_reject_untrusted_inputs(self):
        for tag in ("../v0.18.0", "origin/master", "v01.0.0", "--version"):
            with self.assertRaises(ValueError):
                local.tagged_source(tag, self.root / "source")
        for extra in ({"SIGN_IDENTITY": "-"}, {"ALLOW_ADHOC_SIGNING": "1"}):
            with patch.dict(os.environ, extra), patch("sys.argv", ["install-local.sh", "--check"]), \
                    patch.object(local, "build") as build, self.assertRaises(SystemExit):
                local.main()
            build.assert_not_called()


if __name__ == "__main__":
    unittest.main(verbosity=2, buffer=True)
