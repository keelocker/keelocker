"""Sign KeeLocker and verify the distribution selected for packaging or publication."""
import argparse
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tarfile
import uuid

ROOT = Path(__file__).resolve().parent.parent
ENTITLEMENTS = ROOT / "KeeLocker/KeeLocker.entitlements"


def run(*command):
    # Verification also runs from the publisher, which has unrelated credentials.
    env = {k: v for k, v in os.environ.items() if k not in ("SPARKLE_PRIVATE_KEY", "GH_TOKEN")}
    return subprocess.run(list(map(str, command)), check=True, env=env, stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE if "--display" in command else None)


def identity():
    mode = os.environ.get("KEELOCKER_DISTRIBUTION", "adhoc")
    name = os.environ.get("KEELOCKER_SIGN_IDENTITY", "")
    if mode == "adhoc":
        if name or os.environ.get("KEELOCKER_NOTARY_PROFILE") or os.environ.get("KEELOCKER_SIGN_KEYCHAIN"):
            raise ValueError("Apple signing settings require KEELOCKER_DISTRIBUTION=developer-id")
        return "-"
    if mode != "developer-id":
        raise ValueError("Expected adhoc or developer-id distribution")
    if not re.fullmatch(r"Developer ID Application: .+ \([A-Z0-9]{10}\)", name):
        raise ValueError("Set KEELOCKER_SIGN_IDENTITY to the full Developer ID Application name")
    return name


def keychain_args():
    path = os.environ.get("KEELOCKER_SIGN_KEYCHAIN")
    return ["--keychain", path] if path else []


def preflight(name):
    if name == "-":
        return
    if not os.environ.get("KEELOCKER_NOTARY_PROFILE", "").strip():
        raise ValueError("Set KEELOCKER_NOTARY_PROFILE for notarization")
    for tool in ("notarytool", "stapler"):
        run("xcrun", "--find", tool)
    keychain = os.environ.get("KEELOCKER_SIGN_KEYCHAIN")
    identities = run("security", "find-identity", "-v", "-p", "codesigning",
                     *([keychain] if keychain else [])).stdout.decode()
    if f'"{name}"' not in identities:
        raise ValueError("Developer ID Application identity unavailable")


def sparkle_components(framework):
    version = framework / "Versions/B"
    return (version / "XPCServices/Downloader.xpc", version / "XPCServices/Installer.xpc",
            version / "Autoupdate", version / "Updater.app", framework)


def sign(path, name, *, app=False, dmg=False):
    if path.is_symlink() or not path.exists():
        raise ValueError(f"Missing or linked signing target: {path}")
    options = ["--timestamp", *keychain_args()] if name != "-" else ["--timestamp=none"]
    if not dmg:
        options.extend(["--options", "runtime"])
    if app and name == "-":
        options.extend(["--entitlements", ENTITLEMENTS])
    run("codesign", "--force", "--sign", name, *options, path)


def verify_signature(path, name, arch=None):
    options = ["--arch", arch] if arch else []
    report = run("codesign", "--display", "--verbose=4", *options, path).stderr.decode()
    lines = report.splitlines()
    if arch and not re.search(r"^CodeDirectory .*flags=.*\([^)]*\bruntime\b", report, re.M):
        raise ValueError(f"Missing Hardened Runtime: {path}")
    if name == "-":
        if "Signature=adhoc" not in lines:
            raise ValueError(f"Expected ad-hoc signature: {path}")
    else:
        team = name.rsplit("(", 1)[1].rstrip(")")
        if (f"Authority={name}" not in lines or not re.search(r"^Timestamp=.+", report, re.M)
                or (arch and f"TeamIdentifier={team}" not in lines)):
            raise ValueError(f"Unexpected Developer ID or missing secure timestamp: {path}")
    return report


def verify_app(app, name):
    run("codesign", "--verify", "--deep", "--strict", app)
    contents = app / "Contents"
    components = sparkle_components(contents / "Frameworks/Sparkle.framework")
    archs = run("lipo", "-archs", contents / "MacOS/KeeLocker").stdout.decode().split()
    if not archs:
        raise ValueError("Missing app architectures")
    reports = []
    for path in (*components, contents / "Helpers/keelocker-browser-host", app):
        expected = plistlib.loads(ENTITLEMENTS.read_bytes()) if path == app and name == "-" else {}
        for arch in archs:
            report = verify_signature(path, name, arch)
            if path == app:
                reports.append(report)
            data = run("codesign", "--display", "--arch", arch, "--entitlements", "-", "--xml", path).stdout
            if (plistlib.loads(data) if data else {}) != expected:
                raise ValueError(f"Unexpected distribution entitlements: {path}")
    return "".join(reports)


def sign_app(app, name):
    contents = app / "Contents"
    for component in sparkle_components(contents / "Frameworks/Sparkle.framework"):
        sign(component, name)
    sign(contents / "Helpers/keelocker-browser-host", name)
    sign(app, name, app=True)
    return verify_app(app, name)


def verify_dmg(dmg, name):
    if name == "-":
        return
    run("codesign", "--verify", "--strict", dmg)
    verify_signature(dmg, name)
    run("xcrun", "stapler", "validate", dmg)
    run("spctl", "--assess", "--type", "open", "--context", "context:primary-signature", dmg)


def record_notarization(directory, output, exit_code, *, submission_id=None, default_status="Unavailable"):
    try:
        response = json.loads(output or b"{}")
    except (ValueError, UnicodeError):
        response = {}
    if not isinstance(response, dict):
        response = {}
    status = response.get("status")
    if status not in ("Accepted", "Invalid", "Rejected", "In Progress", "Uploaded"):
        status = default_status
    report = {"status": status, "exit_code": exit_code}
    try:
        report["id"] = str(uuid.UUID(str(response.get("id"))))
    except ValueError:
        if submission_id:
            report["id"] = submission_id
    rendered = json.dumps(report, indent=2) + "\n"
    (directory / "notarization.json").write_text(rendered)
    print(rendered, flush=True)
    return report


def notarize(dmg):
    options = ["--keychain-profile", os.environ["KEELOCKER_NOTARY_PROFILE"], *keychain_args(),
               "--output-format", "json"]
    try:
        result = run("xcrun", "notarytool", "submit", dmg, *options)
    except subprocess.CalledProcessError as error:
        record_notarization(dmg.parent, error.stdout, error.returncode)
        raise
    submission = record_notarization(dmg.parent, result.stdout, result.returncode, default_status="Uploaded")
    identifier = submission.get("id")
    if not identifier:
        raise ValueError("Apple did not return a notarization submission ID")
    try:
        result = run("xcrun", "notarytool", "wait", identifier, *options, "--timeout", "40m")
    except subprocess.CalledProcessError as error:
        record_notarization(dmg.parent, error.stdout, error.returncode, submission_id=identifier)
        raise
    finished = record_notarization(dmg.parent, result.stdout, result.returncode, submission_id=identifier)
    if finished["status"] != "Accepted" or finished.get("id") != identifier:
        raise ValueError("Apple did not accept the DMG. Inspect notarization.json and the notary log.")


def unpack_app(archive, expected_commit):
    # Read the archive as data only. The app retains its framework symlinks.
    with tarfile.open(archive) as bundle:
        version = bundle.getmember("source-revision.txt")
        if not version.isfile() or version.size != 41 or not re.fullmatch(r"[0-9a-f]{40}", expected_commit):
            raise ValueError("Missing or invalid compiled app revision")
        if bundle.extractfile(version).read() != (expected_commit + "\n").encode():
            raise ValueError("Compiled app belongs to a different commit")
        app = bundle.getmember("KeeLocker.app")
        if not app.isdir():
            raise ValueError("Expected a compiled app bundle")
        members = bundle.getmembers()
        names = {entry.name for entry in members}
        if len(names) != len(members) or any(
            name != "source-revision.txt" and name != "KeeLocker.app" and not name.startswith("KeeLocker.app/")
            for name in names
        ):
            raise ValueError("Unexpected paths in compiled app archive")
        bundle.extractall(archive.parent, filter="data")


def finish_dmg(dmg, name):
    if name == "-":
        return
    sign(dmg, name, dmg=True)
    run("codesign", "--verify", "--strict", dmg)
    verify_signature(dmg, name)
    notarize(dmg)
    run("xcrun", "stapler", "staple", dmg)
    verify_dmg(dmg, name)
    run("spctl", "--assess", "--type", "execute", dmg.parent / "KeeLocker.app")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["preflight", "sparkle", "sign-app", "finish-dmg", "unpack-app"])
    parser.add_argument("path", nargs="?", type=Path)
    parser.add_argument("--commit")
    args = parser.parse_args()
    if args.action == "preflight":
        preflight(identity())
    elif not args.path:
        parser.error("A signing target is required")
    elif args.action == "unpack-app":
        if not args.commit:
            parser.error("--commit is required to unpack a compiled app")
        unpack_app(args.path, args.commit)
    elif args.action == "sparkle":
        # The local Xcode phase never uses distribution credentials.
        for target in sparkle_components(args.path):
            sign(target, "-")
        run("codesign", "--verify", "--deep", "--strict", args.path)
    elif args.action == "sign-app":
        print(sign_app(args.path, identity()))
    else:
        finish_dmg(args.path, identity())


if __name__ == "__main__":
    try:
        main()
    except (ValueError, tarfile.TarError, KeyError) as error:
        raise SystemExit(f"distribution: {error}") from None
