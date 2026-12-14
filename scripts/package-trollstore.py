#!/usr/bin/env python3
"""Package the project's own App and Widget for TrollStore with minimal entitlements."""
import pathlib
import plistlib
import shutil
import subprocess
import sys
import tempfile

GROUP = "group.com.example.cainiaopackages"
TEAM = "CAINIAO001"  # Stable project-local signing prefix, not an Apple-issued team.
APP_ID = "com.example.cainiaopackages"
WIDGET_ID = APP_ID + ".widget"


def read_plist(path):
    with path.open("rb") as stream:
        return plistlib.load(stream)


def sign(bundle, expected_id, work):
    info = read_plist(bundle / "Info.plist")
    if info.get("CFBundleIdentifier") != expected_id or info.get("CainiaoAppGroup") != GROUP:
        raise RuntimeError("Unexpected bundle identifier or App Group: " + str(bundle))
    executable = bundle / info["CFBundleExecutable"]
    if not executable.is_file():
        raise RuntimeError("Missing executable: " + str(executable))
    identity = TEAM + "." + expected_id
    entitlements = {
        "application-identifier": identity,
        "com.apple.developer.team-identifier": TEAM,
        "com.apple.security.application-groups": [GROUP],
        "keychain-access-groups": [identity],
    }
    path = work / (expected_id + ".plist")
    path.write_bytes(plistlib.dumps(entitlements))
    subprocess.run(["ldid", "-S" + str(path), str(executable)], check=True)
    actual = plistlib.loads(subprocess.check_output(["ldid", "-e", str(executable)]))
    if actual != entitlements:
        raise RuntimeError("Signed entitlements differ from expected: " + expected_id)
    print("Verified entitlements:", expected_id)


def main():
    if len(sys.argv) != 3:
        raise SystemExit("Usage: package-trollstore.py APP_PATH OUTPUT_TIPA")
    source = pathlib.Path(sys.argv[1]).resolve()
    output = pathlib.Path(sys.argv[2]).resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="cainiao-tipa-") as directory:
        work = pathlib.Path(directory)
        payload = work / "Payload"
        payload.mkdir()
        app = payload / source.name
        shutil.copytree(source, app, symlinks=True)
        widget = app / "PlugIns" / "CainiaoPackagesWidget.appex"
        if not widget.is_dir():
            raise RuntimeError("Widget extension is missing")
        # The current project has only these two executable targets.
        # Fail closed if another embedded code bundle is introduced.
        for item in app.rglob("*"):
            if item.is_dir() and item.suffix in (".appex", ".app", ".framework", ".xpc") and item != widget:
                raise RuntimeError("Unexpected embedded code bundle: " + str(item))
            if item.is_file() and item.suffix == ".dylib":
                raise RuntimeError("Unexpected embedded dynamic library: " + str(item))
        sign(widget, WIDGET_ID, work)
        sign(app, APP_ID, work)
        if output.exists():
            output.unlink()
        subprocess.run(["zip", "-qry", str(output), "Payload"], cwd=work, check=True)
        subprocess.run(["unzip", "-tq", str(output)], check=True)
        # Verify the actual packaged binaries, not only the staging directory.
        verify = work / "verify"
        subprocess.run(["unzip", "-q", str(output), "-d", str(verify)], check=True)
        for bundle in (app, widget):
            original = bundle / read_plist(bundle / "Info.plist")["CFBundleExecutable"]
            packaged = verify / original.relative_to(work)
            if original.read_bytes() != packaged.read_bytes():
                raise RuntimeError("Packaged executable differs: " + str(packaged))
    print("Created", output)


if __name__ == "__main__":
    main()
