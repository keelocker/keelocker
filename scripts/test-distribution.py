#!/usr/bin/env python3
"""Offline macOS distribution tests. No private keys, Apple requests or release uploads."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
from unittest.mock import patch

sys.dont_write_bytecode = True
import distribution as dist

NAME = "Developer ID Application: Example (123456789A)"
SUBMISSION = "b319fb31-49b8-4b5a-8ec9-000948db1f4c"
DEVELOPER = {"KEELOCKER_DISTRIBUTION": "developer-id", "KEELOCKER_SIGN_IDENTITY": NAME,
             "KEELOCKER_NOTARY_PROFILE": "test-profile"}


class VersionTests(unittest.TestCase):
    def preflight(self, root=dist.ROOT, **settings):
        env = {key: value for key, value in os.environ.items()
               if not key.startswith("KEELOCKER_") and key != "RELEASE_TAG"}
        return subprocess.run(["bash", "scripts/release.sh", "preflight"], cwd=root, text=True,
                              capture_output=True, env=dict(env, **settings))

    def test_project_agrees_with_latest_changelog(self):
        result = self.preflight()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Distribution: adhoc", result.stdout)

    def test_build_and_label_are_independent_and_must_match_project(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "scripts").mkdir()
            for script in ("release.sh", "distribution.py"):
                shutil.copy(dist.ROOT / "scripts" / script, root / "scripts")
            project = root / "KeeLocker.xcodeproj/project.pbxproj"
            project.parent.mkdir()
            project.write_text("CURRENT_PROJECT_VERSION = 42;\nMARKETING_VERSION = 1.2.3;\n" * 2)
            (root / "CHANGELOG.md").write_text("## 1.2.3-beta.2, build 42\n")
            result = self.preflight(root)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("1.2.3-beta.2 (42)", result.stdout)
            self.assertIn("1.2.3-beta.2 (42)", self.preflight(root, RELEASE_TAG="v1.2.3-beta.2").stdout)
            mismatch = self.preflight(root, RELEASE_TAG="1.2.3-beta.3", KEELOCKER_RELEASE_LABEL="1.2.3-beta.3")
            self.assertIn("Release tag differs from changelog", mismatch.stderr)
            self.assertIn("differs from Xcode", self.preflight(root, KEELOCKER_BUILD_NUMBER="2").stderr)
            self.assertIn("differs from Xcode", self.preflight(root, KEELOCKER_RELEASE_LABEL="1.2.4").stderr)
            (root / "CHANGELOG.md").write_text("## 1.2.3-beta.1, build 41\n")
            self.assertIn("Changelog build differs", self.preflight(root).stderr)
            self.assertIn("1.2.3 (42)", self.preflight(root, KEELOCKER_RELEASE_LABEL="1.2.3").stdout)
            project.write_text(project.read_text() + "CURRENT_PROJECT_VERSION = 43;\n")
            self.assertIn("Inconsistent Xcode builds", self.preflight(root).stderr)


class RunnerTests(unittest.TestCase):
    def test_app_transfer_checks_revision_and_preserves_framework_links(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = root / "source"
            app = source / "KeeLocker.app"
            app.mkdir(parents=True)
            (app / "Current").symlink_to("B")
            (app / "B").mkdir()
            revision = source / "source-revision.txt"
            commit = "a" * 40
            revision.write_text(commit + "\n")
            archive = root / "app.tar"
            with tarfile.open(archive, "w") as bundle:
                bundle.add(revision, arcname=revision.name)
                bundle.add(app, arcname=app.name)
            with self.assertRaisesRegex(ValueError, "different commit"):
                dist.unpack_app(archive, "b" * 40)
            self.assertFalse((root / app.name).exists())
            dist.unpack_app(archive, commit)
            self.assertTrue((root / app.name / "Current").is_symlink())
            self.assertTrue((root / app.name / "Current").is_dir())

    def test_ephemeral_runner_cleans_up_on_success_and_failure(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            # Isolate PATH so these tests cannot use the host Keychain or Apple services.
            for tool in ("bash", "base64", "dirname", "mktemp", "rm", "touch"):
                (root / tool).symlink_to(shutil.which(tool))
            for name, body in {
                "openssl": "echo temporary",
                "security": 'echo "$1" >> operations',
                "xcrun": '[[ "$1 $2" == "notarytool store-credentials" ]] || exit 1',
            }.items():
                tool = root / name
                tool.write_text("#!/bin/bash\n" + body + "\n")
                tool.chmod(0o700)
            trusted = root / "trusted"
            trusted.mkdir()
            shutil.copy(dist.ROOT / "scripts/package-developer-id.sh", trusted)
            (root / "scripts").mkdir()
            (root / "scripts/release.sh").write_text("exit 99\n")
            (trusted / "release.sh").write_text("""
                [[ "$1" == package && "$2" == test.app ]] || exit 20
                [[ "$KEELOCKER_DISTRIBUTION" == developer-id && -n "$KEELOCKER_NOTARY_PROFILE" ]] || exit 21
                [[ -z "$DEVELOPER_ID_P12_PASSWORD$DEVELOPER_ID_P12_BASE64$NOTARY_KEY_BASE64" ]] || exit 22
                [[ -z "$NOTARY_KEY_ID$NOTARY_ISSUER_ID" ]] || exit 23
                touch packaged
                exit "$RESULT"
            """)
            settings = dict(DEVELOPER, GITHUB_ACTIONS="true", RUNNER_TEMP=temp, PATH=temp,
                            DEVELOPER_ID_P12_BASE64="YQ==", DEVELOPER_ID_P12_PASSWORD="fake-secret",
                            NOTARY_KEY_BASE64="Yg==", NOTARY_KEY_ID="test", NOTARY_ISSUER_ID="test")
            for code in (0, 12):
                result = subprocess.run(["/bin/bash", trusted / "package-developer-id.sh", "test.app"],
                                        cwd=temp, env=dict(settings, RESULT=str(code)), capture_output=True, text=True)
                self.assertEqual(result.returncode, code, result.stderr)
                self.assertNotIn("fake-secret", result.stdout + result.stderr)
                self.assertTrue((root / "packaged").is_file())
                (root / "packaged").unlink()
                self.assertEqual((root / "operations").read_text().splitlines()[-1], "delete-keychain")
                self.assertFalse(list(root.glob("keelocker-signing.*")))


class DistributionTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.dmg = Path(directory.name) / "test.dmg"
        self.dmg.touch()
        self.app = self.dmg.parent / "KeeLocker.app"
        self.contents = self.app / "Contents"
        for path in dist.sparkle_components(self.contents / "Frameworks/Sparkle.framework"):
            path.mkdir(parents=True, exist_ok=True)
        (self.contents / "Helpers").mkdir()
        (self.contents / "Helpers/keelocker-browser-host").touch()
        env = patch.dict(os.environ, DEVELOPER, clear=True)
        env.start()
        self.addCleanup(env.stop)
        commands = patch.object(dist, "run", side_effect=self.command)
        self.run_tool = commands.start()
        self.addCleanup(commands.stop)
        self.report = ("CodeDirectory v=20500 flags=0x10000(runtime)\n"
                       f"Authority={NAME}\nTeamIdentifier=123456789A\nTimestamp=now\n")
        self.status = "Accepted"
        self.entitlements = b""

    def command(self, *args):
        stdout = b""
        stderr = b""
        if args[0] == "lipo":
            stdout = b"x86_64 arm64"
        elif args[:3] == ("xcrun", "notarytool", "submit"):
            stdout = json.dumps({"id": SUBMISSION}).encode()
        elif args[:3] == ("xcrun", "notarytool", "wait"):
            stdout = json.dumps({"id": SUBMISSION, "status": self.status}).encode()
        elif "--entitlements" in args and "--display" in args:
            stdout = self.entitlements
        elif "--display" in args:
            stderr = self.report.encode()
        return subprocess.CompletedProcess(args, 0, stdout, stderr)

    def test_missing_invalid_or_conflicting_settings_fail_closed(self):
        for settings in ({"KEELOCKER_DISTRIBUTION": "unknown"}, {"KEELOCKER_DISTRIBUTION": ""},
                         {"KEELOCKER_DISTRIBUTION": "developer-id"}, {"KEELOCKER_SIGN_IDENTITY": NAME},
                         dict(DEVELOPER, KEELOCKER_SIGN_IDENTITY="-"),
                         dict(DEVELOPER, KEELOCKER_NOTARY_PROFILE=""), DEVELOPER):
            with self.subTest(settings=settings), patch.dict(os.environ, settings, clear=True), \
                 self.assertRaises(ValueError):
                dist.preflight(dist.identity())
        self.assertFalse(any("--sign" in c.args for c in self.run_tool.call_args_list))

    def test_developer_id_signs_inside_out_without_exception(self):
        dist.sign_app(self.app, dist.identity())
        commands = [c.args for c in self.run_tool.call_args_list if "--sign" in c.args]
        self.assertEqual([cmd[-1].name for cmd in commands],
                         ["Downloader.xpc", "Installer.xpc", "Autoupdate", "Updater.app",
                          "Sparkle.framework", "keelocker-browser-host", "KeeLocker.app"])
        for cmd in commands:
            self.assertIn(NAME, cmd)
            self.assertIn("--timestamp", cmd)
            self.assertIn("runtime", cmd)
            self.assertNotIn("--entitlements", cmd)
            self.assertNotIn("--deep", cmd)

    def test_adhoc_preserves_only_app_exception_without_apple_requests(self):
        with patch.dict(os.environ, {}, clear=True), patch.object(dist, "verify_app"):
            dist.sign_app(self.app, dist.identity())
            dist.finish_dmg(self.dmg, dist.identity())
        commands = [c.args for c in self.run_tool.call_args_list]
        self.assertTrue(all(c[0] == "codesign" and "-" in c and "--timestamp=none" in c for c in commands))
        self.assertEqual([c[-1] for c in commands if "--entitlements" in c], [self.app])

    def test_wrong_team_timestamp_runtime_or_exception_rejected(self):
        valid = self.report
        for field in ("TeamIdentifier", "Timestamp", "runtime", "Authority"):
            self.report = valid.replace(field, "missing")
            with self.subTest(field=field), self.assertRaises(ValueError):
                dist.verify_app(self.app, NAME)
        self.report = valid
        self.entitlements = dist.ENTITLEMENTS.read_bytes()
        with self.assertRaisesRegex(ValueError, "entitlements"):
            dist.verify_app(self.app, NAME)

    def test_accepted_dmg_is_stapled_and_assessed_after_submission(self):
        dist.finish_dmg(self.dmg, NAME)
        commands = [c.args for c in self.run_tool.call_args_list]
        self.assertIn(NAME, commands[0])
        submission = next(c for c in commands if "submit" in c)
        wait = next(c for c in commands if "wait" in c)
        self.assertIn(SUBMISSION, wait)
        self.assertIn("test-profile", submission)
        self.assertEqual([c[2] for c in commands if c[0] == "xcrun"], ["submit", "wait", "staple", "validate"])
        self.assertEqual([c[-1] for c in commands if c[0] == "spctl"], [self.dmg, self.app])

    def test_nonaccepted_zero_exit_never_staples(self):
        for status in ("Invalid", "In Progress", None):
            self.status = status
            with self.subTest(status=status), self.assertRaises(ValueError):
                dist.finish_dmg(self.dmg, NAME)
        self.assertFalse(any("staple" in c.args for c in self.run_tool.call_args_list))

    def test_failed_submission_preserves_only_safe_diagnostics(self):
        report = {"status": "Invalid",
                  "message": "This diagnostic field must not appear in the report"}

        def fail_submit(*args):
            if "wait" in args:
                raise subprocess.CalledProcessError(1, args, output=json.dumps(report).encode())
            return self.command(*args)

        self.run_tool.side_effect = fail_submit
        with self.assertRaises(subprocess.CalledProcessError):
            dist.finish_dmg(self.dmg, NAME)
        self.assertEqual(json.loads((self.dmg.parent / "notarization.json").read_text()),
                         {"id": SUBMISSION, "status": "Invalid", "exit_code": 1})
        self.assertFalse(any("staple" in c.args for c in self.run_tool.call_args_list))

    def test_apple_tool_errors_abort_packaging(self):
        for step in ("--sign", "submit", "staple", "validate", "spctl"):
            def fail(*args):
                if step in args:
                    raise subprocess.CalledProcessError(1, args)
                return self.command(*args)
            self.run_tool.side_effect = fail
            with self.subTest(step=step), self.assertRaises(subprocess.CalledProcessError):
                dist.finish_dmg(self.dmg, NAME)


if __name__ == "__main__":
    unittest.main()
