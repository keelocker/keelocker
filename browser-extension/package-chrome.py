#!/usr/bin/env python3
"""Build a reproducible unpacked Chromium extension ZIP for a KeeLocker release."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile


def package(output, label):
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.-]+)?", label):
        raise ValueError("Expected a release label without the v prefix")
    output.mkdir(parents=True, exist_ok=True)
    archive = output / f"KeeLocker-Chromium-{label}.zip"
    # Never include files left behind in an unpacked development installation.
    with tempfile.TemporaryDirectory() as staging:
        subprocess.run(["node", str(Path(__file__).with_name("build.mjs")), "chrome"],
                       env=dict(os.environ, KEELOCKER_EXTENSION_OUTPUT=staging,
                                KEELOCKER_RELEASE_LABEL=label), check=True)
        chrome = Path(staging) / "chrome"
        if not (chrome / "manifest.json").is_file():
            raise ValueError("Chrome build is missing its manifest")
        with zipfile.ZipFile(archive, "w") as bundle:
            for file in sorted(chrome.rglob("*")):
                if file.is_file():
                    # Fixed timestamps and stored bytes keep retries identical across runners.
                    entry = zipfile.ZipInfo(file.relative_to(chrome).as_posix())
                    entry.external_attr = 0o100644 << 16
                    bundle.writestr(entry, file.read_bytes())
    return archive


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--label", required=True)
    args = parser.parse_args()
    print(package(args.output, args.label))
