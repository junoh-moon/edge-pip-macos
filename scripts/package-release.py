#!/usr/bin/env python3
"""Build the universal installer, app update and unpacked Edge extension."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import zipfile

root = Path(__file__).resolve().parents[1]
os.chdir(root)
def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)

def notarize(archive, product):
    run("xcrun", "notarytool", "submit", archive, "--wait",
        "--keychain", os.environ["EDGE_PIP_NOTARY_KEYCHAIN"], "--keychain-profile", "edge-pip-release")
    run("xcrun", "stapler", "staple", product)
    run("xcrun", "stapler", "validate", product)

developer_id = os.environ.get("EDGE_PIP_DEVELOPER_ID_SHA1")
if bool(developer_id) != bool(os.environ.get("EDGE_PIP_NOTARY_KEYCHAIN")):
    sys.exit("Configure Developer ID and notarization together.")

# Ignore non-source files in the checkout and compile an exact git archive below.
version = subprocess.check_output([sys.executable, "scripts/release-version.py"], text=True).strip()
if subprocess.check_output(["git", "status", "--porcelain", "--untracked-files=no"]).strip():
    sys.exit("Commit tracked changes before packaging.")
out = root / "build" / "releases" / version
out.mkdir(parents=True, exist_ok=True)
with tempfile.TemporaryDirectory(prefix="edge-pip-release-") as scratch:
    scratch = Path(scratch)
    archive = scratch / "source.tar"
    run("git", "archive", "--format=tar", "-o", archive, "HEAD")
    src = scratch / "src"
    src.mkdir()
    run("tar", "-xf", archive, "-C", src)
    env = os.environ.copy()
    env.pop("EDGE_PIP_SIGNING_SHA1", None)
    # Seven local development builds predate the first public commit.
    env.update(EDGE_PIP_BUILD_DIR="build", EDGE_PIP_ARCHS="arm64 x86_64",
               EDGE_PIP_RELEASE_VERSION=version, EDGE_PIP_BUILD_NUMBER=str(7 + int(version.split(".")[2])))
    run(src / "scripts/build.sh", cwd=src, env=env)
    volume = scratch / "volume"
    volume.mkdir()
    bundle = volume / "Edge PiP.app"
    shutil.copytree(src / "build/Edge PiP.app", bundle)
    run("codesign", "--verify", "--strict", "--deep", bundle)
    for binary in (bundle / "Contents/MacOS").iterdir():
        run("xcrun", "lipo", binary, "-verify_arch", "arm64", "x86_64")
    if developer_id:
        app_notary_zip = scratch / "notarize-app.zip"
        run("/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", bundle, app_notary_zip)
        notarize(app_notary_zip, bundle)
    (volume / "Applications").symlink_to("/Applications")
    shutil.copyfile(src / "Resources/Install.txt", volume / "Install.txt")
    dmg = out / f"Edge-PiP-{version}-macOS.dmg"
    run("hdiutil", "create", "-quiet", "-ov", "-fs", "HFS+", "-format", "UDZO",
        "-volname", "Edge PiP", "-srcfolder", volume, dmg)
    if developer_id:
        run("codesign", "--force", "--sign", developer_id, "--timestamp", dmg)
        notarize(dmg, dmg)
    run("hdiutil", "verify", "-quiet", dmg)

    update_zip = out / f"Edge-PiP-{version}-macOS-update.zip"
    run("/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", bundle, update_zip)
    with zipfile.ZipFile(update_zip) as check:
        if check.testzip() or "Edge PiP.app/Contents/MacOS/EdgePiP" not in check.namelist():
            sys.exit("Invalid app update archive.")
    if developer_id:
        unpacked = scratch / "check-update"
        run("/usr/bin/ditto", "-x", "-k", update_zip, unpacked)
        run("xcrun", "stapler", "validate", unpacked / bundle.name)

    extension = out / f"Edge-PiP-Controls-{version}.zip"
    controls = bundle / "Contents/Resources/EdgePiPControls"
    with zipfile.ZipFile(extension, "w") as dest:
        for file in sorted(controls.rglob("*")):
            if not file.is_file():
                continue
            entry = zipfile.ZipInfo(file.relative_to(controls).as_posix())
            entry.create_system = 3
            entry.external_attr = 0o100644 << 16
            dest.writestr(entry, file.read_bytes(), compress_type=zipfile.ZIP_DEFLATED)
    with zipfile.ZipFile(extension) as check:
        if check.testzip() or json.loads(check.read("manifest.json"))["version"] != version:
            sys.exit("Invalid extension package.")
    sums = [f"{hashlib.sha256(f.read_bytes()).hexdigest()}  {f.name}\n" for f in (dmg, extension, update_zip)]
    (out / "SHA256SUMS.txt").write_text("".join(sums))
print(out)
