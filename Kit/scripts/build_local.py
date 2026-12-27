#!/usr/bin/env python3
"""Build a credential-free local MoniLite.app and hand it to local_package.py.

The working tree is copied to a temporary directory first so the Xcode build
phase that rewrites Widgets/Supporting Files/Info.plist cannot touch the
repository. The Xcode build runs in Release with signing disabled and an empty
Team ID; the packaging step then strips privileged/Widgets components and
ad-hoc signs the app. Nothing is installed, launched, opened, or notarized.
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

APP_NAME = "MoniLite.app"
IGNORED_COPY_NAMES = (".git", ".agents", ".DS_Store", "__pycache__", "build", "DerivedData", "Pods",
                      "Carthage", "create-dmg", "leveldb-source", "web", "*.xcarchive", "*.dmg", "dSYMs.zip")
XCODE_SETTINGS = (
    # A Release package must support both Mac architectures, regardless of the build host.
    "ONLY_ACTIVE_ARCH=NO", "ARCHS=arm64 x86_64",
    "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_ALLOWED[sdk=macosx*]=NO",
    "CODE_SIGNING_REQUIRED=NO", "CODE_SIGNING_REQUIRED[sdk=macosx*]=NO",
    "CODE_SIGN_IDENTITY=", "CODE_SIGN_IDENTITY[sdk=macosx*]=",
    "CODE_SIGN_STYLE=Manual", "CODE_SIGN_ENTITLEMENTS=", "CODE_SIGN_ENTITLEMENTS[sdk=macosx*]=",
    "DEVELOPMENT_TEAM=", "DEVELOPMENT_TEAM[sdk=macosx*]=",
    "PROVISIONING_PROFILE_SPECIFIER=", "PROVISIONING_PROFILE_SPECIFIER[sdk=macosx*]=",
)


class BuildError(RuntimeError):
    pass


def xcodebuild_version(xcodebuild: str) -> str:
    proc = subprocess.run([xcodebuild, "-version"], text=True, capture_output=True)
    if proc.returncode:
        detail = "\n".join(part for part in (proc.stdout.strip(), proc.stderr.strip()) if part)
        raise BuildError(
            "A full Xcode installation is required to run xcodebuild (the Command Line Tools alone "
            "cannot build this project).\nSelect Xcode with `xcode-select`/Xcode.app and retry."
            + (f"\n{detail}" if detail else "")
        )
    return proc.stdout.strip()


def package_built_app(repo_root: Path, built_app: Path, output_dir: Path) -> None:
    packager = repo_root / "Kit" / "scripts" / "local_package.py"
    if not packager.is_file():
        raise BuildError(f"packaging script is missing: {packager}")
    command = [
        sys.executable, "-B", str(packager), "--app", str(built_app), "--output-dir", str(output_dir),
        "--app-entitlements", str(repo_root / "Stats" / "Supporting Files" / "Stats.entitlements"),
        "--launch-entitlements", str(repo_root / "LaunchAtLogin" / "LaunchAtLogin.entitlements"),
    ]
    print("==> Packaging and ad-hoc signing the local app bundle")
    if subprocess.run(command).returncode:
        raise BuildError("local packaging failed")


def build_app(xcodebuild: str, source_copy: Path, derived_data: Path) -> Path:
    command = [
        xcodebuild, "-project", "Stats.xcodeproj", "-scheme", "Stats", "-configuration", "Release",
        "-destination", "platform=macOS", "-derivedDataPath", str(derived_data), "build", *XCODE_SETTINGS,
    ]
    print("==> Running Release xcodebuild with signing disabled and an empty Team ID in an isolated source copy")
    if subprocess.run(command, cwd=source_copy).returncode:
        raise BuildError("xcodebuild failed")
    product = derived_data / "Build" / "Products" / "Release" / APP_NAME
    if product.is_symlink() or not product.is_dir():
        raise BuildError(f"xcodebuild finished but did not produce {product}")
    return product


def parse_args(argv: list[str]) -> argparse.Namespace:
    repo = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo-root", default=str(repo), help="checkout root (default: inferred from this script)")
    parser.add_argument("--output-dir", default=str(repo / "build" / "local"), help="directory for MoniLite.app and MoniLite.zip")
    args = parser.parse_args(argv)
    args.repo_root = Path(args.repo_root).resolve()
    args.output_dir = Path(args.output_dir).resolve()
    return args


def main(argv: list[str]) -> int:
    args = parse_args(argv)
    repo_root, output_dir = args.repo_root, args.output_dir
    try:
        if not (repo_root / "Stats.xcodeproj").is_dir():
            raise BuildError(f"not a Moni Lite checkout (Stats.xcodeproj missing): {repo_root}")
        xcodebuild = shutil.which("xcodebuild")
        if not xcodebuild:
            raise BuildError("xcodebuild was not found in PATH; install full Xcode to build this project")
        version = xcodebuild_version(xcodebuild)
        if version:
            print(version.splitlines()[0])
        with tempfile.TemporaryDirectory(prefix="monilite-local-build.") as temp:
            temp_root = Path(temp)
            source_copy, derived_data = temp_root / "src", temp_root / "DerivedData"
            print(f"==> Copying working tree into isolated build directory: {source_copy}")
            shutil.copytree(repo_root, source_copy, symlinks=True, ignore=shutil.ignore_patterns(*IGNORED_COPY_NAMES))
            built_app = build_app(xcodebuild, source_copy, derived_data)
            package_built_app(repo_root, built_app, output_dir)
    except (BuildError, OSError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    print(
        "\nLocal package ready (ad-hoc signed, no Developer ID):\n"
        f"  app: {output_dir / APP_NAME}\n  zip: {output_dir / 'MoniLite.zip'}\n"
        "The Xcode build step ran with signing disabled; the final app is ad-hoc signed (no Developer ID).\n"
        "It does not include the privileged SMC helper (fan control) or the desktop Widgets extension.\n"
        "Nothing was installed, launched or opened. Quit Moni Lite and copy MoniLite.app to\n"
        "~/Applications or /Applications. Only if you trust the build and unmodified source and macOS\n"
        "treats it as an unidentified developer (not malware/damage), follow the system prompt under\n"
        "System Settings > Privacy & Security."
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
