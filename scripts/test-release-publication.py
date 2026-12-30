#!/usr/bin/env python3
"""Release workflow and publication regressions; no GitHub writes."""
from pathlib import Path
import hashlib
import importlib.util
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
import xml.etree.ElementTree as ET
import zipfile
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("publication", ROOT / "scripts/publish-update.py")
publication = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publication)


class WorkflowTests(unittest.TestCase):
    def test_only_explicit_dispatch_can_start_publication(self):
        trigger = (ROOT / ".github/workflows/release.yml").read_text().split("\njobs:", 1)[0]
        self.assertRegex(trigger, r"(?m)^  workflow_dispatch:")
        self.assertNotRegex(trigger, r"(?m)^  release:")

    def resolve(self, *, pages=None, tag="", refresh=False, attempt=1, error=None):
        # Run the actual pre-checkout Bash step against fake paginated GitHub responses.
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        self.assertIn("ref: refs/tags/${{ steps.release.outputs.tag }}", workflow)
        step = workflow.split("id: release\n", 1)[1].split("\n      - name:", 1)[0]
        script = textwrap.dedent(step.split("run: |\n", 1)[1])
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            gh = directory / "gh"
            gh.write_text('#!/bin/bash\n'
                          '[[ "$*" == "api --paginate --slurp repos/test/repo/releases?per_page=100" ]] || exit 2\n'
                          'touch queried\n'
                          'printf "%s\\n" "$PAGES"\n')
            gh.chmod(0o700)
            env = dict(PATH=temp + os.pathsep + os.environ["PATH"], PAGES=json.dumps(pages),
                       TAG=tag, REFRESH_CHANNELS=str(refresh).lower(), GITHUB_RUN_ATTEMPT=str(attempt),
                       GITHUB_REPOSITORY="test/repo", GITHUB_ENV="env", GITHUB_OUTPUT="output")
            result = subprocess.run(["bash", "-eo", "pipefail", "-c", script], cwd=temp,
                                    env=env, capture_output=True, text=True)
            self.assertEqual((directory / "queried").exists(), pages is not None)
            if error:
                self.assertNotEqual(result.returncode, 0)
                self.assertIn(error, result.stdout + result.stderr)
                self.assertFalse((directory / "output").exists())
                self.assertFalse((directory / "env").exists())
                return
            self.assertEqual(result.returncode, 0, result.stderr)
            output = (directory / "output").read_text()
            self.assertRegex(output, r"^tag=[^\n]+\n$")
            selected = output.removeprefix("tag=").strip()
            self.assertEqual((directory / "env").read_text(), f"RELEASE_TAG={selected}\n")
            return selected

    def test_only_draft_can_be_on_later_page(self):
        published = {"draft": False, "prerelease": True, "tag_name": "0.1.0-beta.5"}
        draft = {"draft": True, "tag_name": "v0.1.0-beta.6"}
        self.assertEqual(self.resolve(pages=[[published], [draft]]), draft["tag_name"])

    def test_no_draft_or_multiple_drafts_stop_before_checkout(self):
        self.resolve(pages=[[{"draft": False}]], error="No draft")
        self.resolve(pages=[[{"draft": True}], [{"draft": True}]], error="Multiple drafts")

    def test_explicit_tag_bypasses_draft_discovery(self):
        self.assertEqual(self.resolve(tag="0.1.0"), "0.1.0")
        self.assertEqual(self.resolve(tag="v0.1.0", refresh=True), "v0.1.0")
        self.assertEqual(self.resolve(tag="0.1.0", attempt=2), "0.1.0")

    def test_retries_cannot_autoselect_another_draft(self):
        self.resolve(refresh=True, error="published release tag")
        self.resolve(attempt=2, error="original tag")

    def test_invalid_tags_never_reach_workflow_outputs(self):
        self.resolve(tag="refs/heads/main", error="Invalid release tag")
        self.resolve(pages=[[{"draft": True, "tag_name": "0.1.0\nOTHER=value"}]],
                     error="Invalid release tag")


class DraftLookupTests(unittest.TestCase):
    def test_api_payload_uses_stdin_with_explicit_put_method(self):
        payload = {"branch": "updates", "sha": "old-blob", "content": "signed-feed"}
        result = subprocess.CompletedProcess([], 0, "{}", "")
        with patch.object(publication.subprocess, "run", return_value=result) as run:
            publication.gh_json("api", "repos/keelocker/keelocker/contents/appcast.xml", method="PUT", payload=payload)
        self.assertEqual(run.call_args.args[0][-4:], ["--method", "PUT", "--input", "-"])
        self.assertEqual(json.loads(run.call_args.kwargs["input"]), payload)

    def test_draft_lookup_uses_cli_and_subsequent_reads_use_database_id(self):
        result = subprocess.CompletedProcess([], 0, json.dumps({"databaseId": 42}), "")
        with patch.object(publication.subprocess, "run", return_value=result) as run:
            endpoint = publication.release_endpoint("keelocker/keelocker", "0.1.0-beta.3")
        self.assertEqual(endpoint, "repos/keelocker/keelocker/releases/42")
        self.assertEqual(run.call_args.args[0], ["gh", "release", "view", "0.1.0-beta.3",
                         "--repo", "keelocker/keelocker", "--json", "databaseId"])

    def test_incomplete_assets_block_publication(self):
        with self.assertRaises(ValueError):
            publication.asset_names({"assets": [{"name": "archive.dmg", "state": "starter"}]})


class PublicationTests(unittest.TestCase):
    @staticmethod
    def build_extension(output, label):
        subprocess.run([sys.executable, str(ROOT / "browser-extension/package-chrome.py"),
                        "--output", str(output), "--label", label], check=True)
        return output / f"KeeLocker-Chromium-{label}.zip"

    @classmethod
    def setUpClass(cls):
        with tempfile.TemporaryDirectory() as staging:
            cls.extension = cls.build_extension(Path(staging), "0.1.0").read_bytes()

    def setUp(self):
        for check in ("verify_app", "verify_dmg"):
            mock = patch.object(publication.distribution, check)
            setattr(self, check, mock.start())
            self.addCleanup(mock.stop)
        settings = patch.dict(os.environ, {"KEELOCKER_DISTRIBUTION": "adhoc",
                                           "KEELOCKER_SIGN_IDENTITY": "", "KEELOCKER_NOTARY_PROFILE": "",
                                           "KEELOCKER_SIGN_KEYCHAIN": ""})
        settings.start()
        self.addCleanup(settings.stop)
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.directory = Path(self.temporary.name)
        self.local = self.directory / "build"
        (self.local / "KeeLocker.app/Contents").mkdir(parents=True)
        self.info = {"CFBundleVersion": "3", "CFBundleShortVersionString": "0.1.0",
                     "CFBundleIdentifier": "com.keelocker.desktop"}
        (self.local / "KeeLocker.app/Contents/Info.plist").write_bytes(plistlib.dumps(self.info))
        self.name = "KeeLocker-0.1.0-universal.dmg"
        self.zip_name = "KeeLocker-Chromium-0.1.0.zip"
        (self.local / self.zip_name).write_bytes(self.extension)
        self.identity = json.loads((ROOT / "browser-extension/identity.json").read_bytes())
        (self.local / self.name).write_bytes(b"new rebuild differs from previously uploaded archive")
        self.remote = {}
        self.release = {"id": 42, "tag_name": "v0.1.0", "draft": True, "prerelease": False,
                        "body": "Signed updates", "target_commitish": "reviewed"}
        self.latest = None
        self.fail_upload = None
        self.generated_archives = []
        self.generated_notes = []
        self.calls = []
        self.commit = "a" * 40
        self.tag_commit = self.commit

    def metadata(self):
        return dict(self.release, assets=[{"name": name, "state": "uploaded"} for name in self.remote])

    def gh(self, *args, **kwargs):
        self.calls.append(args)
        if args[:2] == ("release", "view"):
            return {"databaseId": 42}
        if "/releases/tags/" in args[1]:
            raise AssertionError("The REST tag lookup cannot retrieve drafts")
        if args[1].endswith("/latest"):
            return self.latest
        if "/git/ref/tags/" in args[1]:
            return {"object": {"type": "tag", "sha": "c" * 40}}
        if "/git/tags/" in args[1]:
            return {"object": {"type": "commit", "sha": self.tag_commit}}
        if kwargs.get("method") == "PATCH":
            self.calls.append(("record-distribution",))
            self.release.update(kwargs["payload"])
        return self.metadata()

    def run_command(self, command, **kwargs):
        self.calls.append(tuple(command))
        if command[0] == "gh":
            if command[2] == "download":
                name = command[command.index("--pattern") + 1]
                Path(command[command.index("--dir") + 1], name).write_bytes(self.remote[name])
            elif command[2] == "upload":
                file = Path(command[4])
                if self.fail_upload == file.name:
                    raise subprocess.CalledProcessError(1, command)
                if file.name in self.remote:
                    raise AssertionError("Attempted to overwrite an existing asset")
                self.remote[file.name] = file.read_bytes()
            elif command[2] == "edit":
                if set(self.remote) != {self.name, self.zip_name, "SHA256SUMS.txt", "appcast.xml"}:
                    raise AssertionError("Published incomplete release")
                self.release["draft"] = False
        elif command[0] == "hdiutil" and command[1] == "attach":
            mount = Path(command[command.index("-mountpoint") + 1])
            resources = mount / "KeeLocker.app/Contents/Resources"
            resources.mkdir(parents=True)
            (resources / "browser-identity.json").write_text(json.dumps(self.identity))
            (mount / "KeeLocker.app/Contents/Info.plist").write_bytes(plistlib.dumps(self.info))
        elif command[0] == "ditto":
            shutil.copytree(command[1], command[2])
        return subprocess.CompletedProcess(command, 0)

    def generate(self, directory, tools, event):
        self.assertFalse(list(directory.glob("*.zip")))
        archive = directory / self.name
        self.generated_archives.append(archive.read_bytes())
        self.generated_notes.append(event["release"]["body"])
        (directory / "appcast.xml").write_bytes(b"synthetic signed feed")

    def draft(self):
        return publication.Draft(self.release["tag_name"], self.commit, "3", os.environ["KEELOCKER_DISTRIBUTION"])

    def prepare(self):
        with patch.object(publication, "gh_json", side_effect=self.gh):
            return self.draft().prepare()

    def run_publish(self):
        draft = self.draft()
        publication.publish(self.local, self.directory / "tools", draft, draft.prepare())

    def publish(self):
        with patch.object(publication, "gh_json", side_effect=self.gh), \
             patch.object(publication.subprocess, "run", side_effect=self.run_command), \
             patch.object(publication.feed, "generate", side_effect=self.generate), \
             patch.object(publication.channels, "prepare"), \
             patch.object(publication.channels, "publish"), \
             patch.object(publication.feed, "verify"), \
             patch.object(publication.feed, "validate_feed", return_value="signature"):
            self.run_publish()

    def test_fresh_draft_is_published_only_after_all_assets_are_read_back(self):
        self.publish()
        self.assertFalse(self.release["draft"])
        edits = [i for i, call in enumerate(self.calls) if call[:3] == ("gh", "release", "edit")]
        downloads = [i for i, call in enumerate(self.calls) if call[:3] == ("gh", "release", "download")]
        self.assertEqual(len(edits), 1)
        self.assertEqual(len(downloads), 4)
        self.assertGreater(edits[0], max(downloads))
        expected = "".join(f"{hashlib.sha256(self.remote[name]).hexdigest()}  {name}\n"
                           for name in (self.name, self.zip_name))
        self.assertEqual(self.remote["SHA256SUMS.txt"], expected.encode())
        uploads = [i for i, call in enumerate(self.calls) if call[:3] == ("gh", "release", "upload")]
        self.assertLess(self.calls.index(("record-distribution",)), min(uploads))
        self.assertEqual(self.generated_notes, ["Signed updates"])

    def test_zip_only_retry_cannot_switch_to_adhoc(self):
        with patch.dict(os.environ, KEELOCKER_DISTRIBUTION="developer-id",
                        KEELOCKER_SIGN_IDENTITY="Developer ID Application: Example (123456789A)"):
            self.fail_upload = self.name
            with self.assertRaises(subprocess.CalledProcessError):
                self.publish()
        self.assertEqual(set(self.remote), {self.zip_name})
        self.fail_upload = None
        with self.assertRaisesRegex(ValueError, "distribution or candidate commit"):
            self.publish()
        self.assertTrue(self.release["draft"])
        self.assertEqual(set(self.remote), {self.zip_name})

    def test_prepare_rejects_moved_tag_and_legacy_assets_without_mode(self):
        self.remote[self.zip_name] = self.extension
        with self.assertRaisesRegex(ValueError, "no distribution record"):
            self.prepare()
        self.remote.clear()
        self.assertFalse(self.prepare())
        self.commit = "b" * 40
        with self.assertRaisesRegex(ValueError, "candidate commit"):
            self.prepare()

    def test_retry_can_publish_an_existing_dmg_without_a_local_app_or_image(self):
        self.assertFalse(self.prepare())
        self.remote[self.name] = b"already uploaded"
        (self.local / self.name).unlink()
        shutil.rmtree(self.local / "KeeLocker.app")
        self.assertTrue(self.prepare())
        self.publish()
        self.assertFalse(self.release["draft"])
        self.assertEqual(self.generated_archives, [b"already uploaded"])

    def test_tag_move_during_publication_keeps_the_release_draft(self):
        generate = self.generate

        def move_tag(*args):
            generate(*args)
            self.tag_commit = "b" * 40

        self.generate = move_tag
        with self.assertRaisesRegex(ValueError, "no longer points"):
            self.publish()
        self.assertTrue(self.release["draft"])

    def test_developer_id_retry_rechecks_uploaded_bytes_before_sparkle_or_upload(self):
        name = "Developer ID Application: Example (123456789A)"

        def reject(archive, identity):
            self.assertEqual(archive.read_bytes(), self.remote[self.name])
            self.assertEqual(identity, name)
            raise ValueError("missing ticket")

        self.verify_dmg.side_effect = reject
        with patch.dict(os.environ, KEELOCKER_DISTRIBUTION="developer-id", KEELOCKER_SIGN_IDENTITY=name):
            self.prepare()
            self.remote[self.name] = b"existing ad-hoc image"
            with self.assertRaisesRegex(ValueError, "missing ticket"):
                self.publish()
        self.assertFalse(self.generated_archives)
        self.assertTrue(self.release["draft"])
        self.assertEqual(set(self.remote), {self.name})

    def test_wrong_mounted_app_identity_stops_publication(self):
        self.verify_app.side_effect = ValueError("wrong signer")
        with self.assertRaisesRegex(ValueError, "wrong signer"):
            self.publish()
        self.assertFalse(self.remote)
        self.assertFalse(self.generated_archives)

    def test_chrome_zip_is_reproducible_with_manifest_at_root(self):
        archive = self.build_extension(self.directory, "1.2.3-beta.4")
        other = self.build_extension(self.local, "1.2.3-beta.4")
        self.assertEqual(archive.read_bytes(), other.read_bytes())
        with zipfile.ZipFile(archive) as bundle:
            manifest = json.loads(bundle.read("manifest.json"))
            self.assertEqual(manifest["version"], "1.2.3")
            self.assertEqual(manifest["version_name"], "1.2.3-beta.4")
            self.assertNotIn("browser_specific_settings", manifest)
            self.assertEqual(manifest["key"], self.identity["chromePublicKey"])
            self.assertIn(self.identity["nativeHost"].encode(), bundle.read("background.js"))
            for name in [manifest["action"]["default_popup"], "popup.js", "popup.css",
                         "connect.html", "connect.js", "connect.css", "content.js",
                         *manifest["icons"].values()]:
                self.assertTrue(bundle.read(name))

    def test_wrong_extension_identity_blocks_upload(self):
        self.identity["chromePublicKey"] = "different"
        with self.assertRaisesRegex(ValueError, "identity"):
            self.publish()
        self.assertTrue(self.release["draft"])
        self.assertFalse(self.remote)

    def test_wrong_native_host_blocks_upload(self):
        self.identity["nativeHost"] = "different"
        with self.assertRaisesRegex(ValueError, "native host"):
            self.publish()
        self.assertFalse(self.remote)

    def test_incomplete_zip_blocks_upload(self):
        archive = self.local / self.zip_name
        with zipfile.ZipFile(archive) as bundle:
            manifest = bundle.read("manifest.json")
        with zipfile.ZipFile(archive, "w") as bundle:
            bundle.writestr("manifest.json", manifest)
        with self.assertRaisesRegex(ValueError, "Incomplete"):
            self.publish()
        self.assertFalse(self.remote)

    def test_mismatched_existing_zip_stops_before_further_uploads(self):
        self.prepare()
        self.remote[self.zip_name] = b"another build"
        with self.assertRaisesRegex(ValueError, "differs from verified content"):
            self.publish()
        self.assertEqual(self.remote, {self.zip_name: b"another build"})
        self.assertTrue(self.release["draft"])

    def test_dmg_upload_failure_reuses_verified_zip(self):
        self.fail_upload = self.name
        with self.assertRaises(subprocess.CalledProcessError):
            self.publish()
        self.assertEqual(self.remote, {self.zip_name: self.extension})
        self.fail_upload = None
        self.publish()
        self.assertFalse(self.release["draft"])

    def test_feed_upload_failure_keeps_draft_and_rerun_uses_exact_existing_archive(self):
        self.fail_upload = "appcast.xml"
        with self.assertRaises(subprocess.CalledProcessError):
            self.publish()
        self.assertTrue(self.release["draft"])
        published_bytes = self.remote[self.name]
        (self.local / self.name).write_bytes(b"another rebuilt archive")
        self.fail_upload = None
        self.publish()
        self.assertEqual(self.remote[self.name], published_bytes)
        self.assertEqual(self.generated_archives[-1], published_bytes)
        self.assertFalse(self.release["draft"])

    def test_checksum_upload_failure_can_be_resumed(self):
        self.fail_upload = "SHA256SUMS.txt"
        with self.assertRaises(subprocess.CalledProcessError):
            self.publish()
        self.assertEqual(set(self.remote), {self.name, self.zip_name})
        self.fail_upload = None
        self.publish()
        self.assertFalse(self.release["draft"])

    def test_prerelease_is_published_without_replacing_latest(self):
        old_name = self.name
        self.name = "KeeLocker-0.1.0-beta.3-universal.dmg"
        self.zip_name = self.build_extension(self.local, "0.1.0-beta.3").name
        (self.local / old_name).rename(self.local / self.name)
        self.release.update(tag_name="0.1.0-beta.3", prerelease=True)
        self.publish()
        edit = next(call for call in self.calls if call[:3] == ("gh", "release", "edit"))
        self.assertIn("--latest=false", edit)
        self.assertFalse(self.release["draft"])

    def test_bad_existing_checksum_does_not_publish_or_replace_archive(self):
        self.prepare()
        self.remote[self.name] = b"already uploaded"
        self.remote["SHA256SUMS.txt"] = b"bad checksum"
        before = dict(self.remote)
        with self.assertRaises(ValueError):
            self.publish()
        self.assertEqual(before, self.remote)
        self.assertTrue(self.release["draft"])

    def test_an_existing_complete_feed_is_verified_and_reused(self):
        self.prepare()
        self.remote[self.name] = b"existing archive"
        digest = hashlib.sha256(self.remote[self.name]).hexdigest()
        self.remote[self.zip_name] = self.extension
        self.remote["SHA256SUMS.txt"] = (f"{digest}  {self.name}\n" +
                                         publication.checksum(self.local / self.zip_name)).encode()
        self.remote["appcast.xml"] = b"existing signed feed"
        self.publish()
        self.assertEqual(self.remote["appcast.xml"], b"existing signed feed")
        self.assertFalse(self.release["draft"])

    def test_metadata_change_during_upload_prevents_publication(self):
        original = self.generate
        def change(*args):
            original(*args)
            self.release["body"] = "changed notes"
        self.generate = change
        with self.assertRaises(ValueError):
            self.publish()
        self.assertTrue(self.release["draft"])
        self.assertFalse(self.remote)

    def test_channel_feed_publishes_only_after_release_readback(self):
        observed = []
        def publish_channels(*args):
            observed.append(self.release["draft"])
        with patch.object(publication.channels, "publish", side_effect=publish_channels):
            # Use the normal fixtures, but do not mask the channels.publish observer.
            with patch.object(publication, "gh_json", side_effect=self.gh), \
                 patch.object(publication.subprocess, "run", side_effect=self.run_command), \
                 patch.object(publication.feed, "generate", side_effect=self.generate), \
                 patch.object(publication.feed, "verify"), \
                 patch.object(publication.channels, "prepare", return_value={"content": b"signed"}):
                self.run_publish()
        self.assertEqual(observed, [False])

    def test_channel_preparation_failure_leaves_release_draft(self):
        with patch.object(publication.channels, "prepare", side_effect=ValueError("old build")), \
             patch.object(publication, "gh_json", side_effect=self.gh), \
             patch.object(publication.subprocess, "run", side_effect=self.run_command), \
             patch.object(publication.feed, "generate", side_effect=self.generate), \
             self.assertRaises(ValueError):
            self.run_publish()
        self.assertTrue(self.release["draft"])
        self.assertFalse(self.remote)

    def test_failed_channel_publication_can_retry_without_changing_release_assets(self):
        with patch.object(publication.channels, "publish", side_effect=RuntimeError("GitHub unavailable")), \
             patch.object(publication, "gh_json", side_effect=self.gh), \
             patch.object(publication.subprocess, "run", side_effect=self.run_command), \
             patch.object(publication.feed, "generate", side_effect=self.generate), \
             patch.object(publication.feed, "verify"), \
             patch.object(publication.channels, "prepare"), \
             self.assertRaises(RuntimeError):
            self.run_publish()
        self.assertFalse(self.release["draft"])
        before = dict(self.remote)
        with patch.object(publication, "gh_json", side_effect=self.gh), \
             patch.object(publication.subprocess, "run", side_effect=self.run_command), \
             patch.object(publication.feed, "verify"), \
             patch.object(publication.channels, "items", return_value={"stable": ET.fromstring(
                 '<item><enclosure url="https://github.com/keelocker/keelocker/releases/download/v0.1.0/archive.dmg"/></item>')}), \
             patch.object(publication.channels, "prepare"), \
             patch.object(publication.channels, "publish") as publish_channels:
            publication.refresh_channels(self.directory / "tools", "v0.1.0")
            publish_channels.assert_called_once()
        self.assertEqual(self.remote, before)

if __name__ == "__main__":
    unittest.main()
