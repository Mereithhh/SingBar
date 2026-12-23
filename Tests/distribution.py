"""Offline release tests. Never use a real keychain, certificate or upload."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "tools/dist"))
import signing


FINGERPRINT = "A" * 40
TEAM = "AB12CD34EF"
PROFILE = "SingBar Test"
CERT = f"Developer ID Application: Test ({TEAM})"
INFO = f"""CodeDirectory v=20500 size=637 flags=0x10000(runtime) hashes=9+7
Authority={CERT}
TeamIdentifier={TEAM}
Timestamp=12 Dec 2025 at 9:04:06 AM
"""


class Distribution(unittest.TestCase):
    def test_package_refuses_fallback(self):
        with tempfile.TemporaryDirectory() as out:
            for flags, env, error in [
                (["--notarize"], {}, "SINGBAR_SIGN_IDENTITY"),
                (["--notarize"], {"SINGBAR_SIGN_IDENTITY": FINGERPRINT}, "SINGBAR_NOTARY_PROFILE"),
                ([], {"SINGBAR_SIGN_IDENTITY": FINGERPRINT}, "Use --notarize"),
                ([], {"SINGBAR_NOTARY_PROFILE": PROFILE}, "Use --notarize"),
                (["--notarise"], {}, "Use --notarize"),
            ]:
                result = subprocess.run(["/bin/bash", ROOT / "tools/dist/package.sh", *flags],
                                        env=dict(PATH=os.environ["PATH"], SINGBAR_DIST=out, **env),
                                        capture_output=True, text=True)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(error, result.stderr)
                self.assertFalse(list(Path(out).iterdir()))

    @patch.dict(os.environ, SINGBAR_SIGN_IDENTITY=FINGERPRINT.lower(), SINGBAR_NOTARY_PROFILE=PROFILE)
    @patch.object(signing, "read")
    def test_keychain_identity(self, read):
        read.return_value = f'  1) {FINGERPRINT} "{CERT}"\n  1 valid identities found\n'
        self.assertEqual(signing.credentials(), (FINGERPRINT, PROFILE, TEAM))
        for invalid in ("", read.return_value.replace("Application", "Installer"),
                        read.return_value.replace(FINGERPRINT, "B" * 40)):
            read.return_value = invalid
            with self.assertRaises(SystemExit):
                signing.credentials()

    @patch.object(signing, "read")
    def test_invalid_signature(self, read):
        for bad in ("Timestamp", TEAM, "runtime", "Developer ID Application"):
            read.return_value = INFO.replace(bad, "other")
            with self.assertRaises(SystemExit):
                signing.verify_signer(Path("SingBar.app"), TEAM, "x86_64")

    @patch.object(signing, "read", return_value=INFO)
    @patch.object(signing, "run")
    def test_inside_out(self, run, read):
        with tempfile.TemporaryDirectory() as root:
            app = Path(root) / "SingBar.app"
            helpers = app / "Contents/Helpers"
            helpers.mkdir(parents=True)
            main = app / "Contents/MacOS/SingBar"
            main.parent.mkdir()
            main.touch()
            for name in signing.HELPERS:
                (helpers / name).touch()
            signing.sign_app(app, FINGERPRINT, TEAM)
            calls = [c.args for c in run.call_args_list if "--sign" in c.args]
            self.assertEqual([args[-1] for args in calls],
                             [helpers / "SingTunnel", helpers / "SingWatch", helpers / "SingBarCore", app])
            self.assertTrue(all("runtime" in args and "--timestamp" in args for args in calls))
            self.assertEqual(read.call_count, 8)
            (helpers / "unknown").touch()
            with self.assertRaises(SystemExit):
                signing.sign_app(app, FINGERPRINT, TEAM)

    @patch.object(signing, "read", side_effect=[INFO, '{"status":"Accepted"}'])
    @patch.object(signing, "run", side_effect=[None, None, subprocess.CalledProcessError(1, "stapler")])
    def test_ticket_validation_must_pass(self, run, read):
        with self.assertRaises(subprocess.CalledProcessError):
            signing.notarize(Path("SingBar-macOS.dmg"), FINGERPRINT, PROFILE, TEAM)
        self.assertEqual(run.call_args.args[1:3], ("stapler", "validate"))

    @patch.object(signing, "read")
    @patch.object(signing, "run")
    def test_notarization_and_stapling(self, run, read):
        dmg = Path("SingBar-macOS.dmg")
        for reply in ('{"status":"Invalid"}', '{"status":"In Progress"}', '{}', 'bad json',
                      subprocess.CalledProcessError(1, "notarytool")):
            run.reset_mock()
            read.side_effect = [INFO, reply]
            with self.assertRaises((SystemExit, ValueError, subprocess.CalledProcessError)):
                signing.notarize(dmg, FINGERPRINT, PROFILE, TEAM)
            self.assertEqual(run.call_count, 1)
        run.reset_mock()
        read.side_effect = [INFO, '{"status":"Accepted"}']
        signing.notarize(dmg, FINGERPRINT, PROFILE, TEAM)
        self.assertIn("--wait", read.call_args.args)
        self.assertIn(PROFILE, read.call_args.args)
        self.assertEqual([c.args[1] for c in run.call_args_list],
                         ["--force", "stapler", "stapler", "--verify", "--assess"])
        self.assertEqual([c.args[2] for c in run.call_args_list[1:3]], ["staple", "validate"])


if __name__ == "__main__":
    unittest.main()
