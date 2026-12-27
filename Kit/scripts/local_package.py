#!/usr/bin/env python3
"""Ad-hoc sign and package a built MoniLite.app for manual local use.

The input app is copied to a temporary staging directory and never modified.
The staged copy drops the Widgets extension and privileged SMC helper, keeps
only the Location entitlement for the app and the sandbox entitlement for
LaunchAtLogin, signs nested code inside-out without --deep or hardened runtime,
verifies the result, and writes MoniLite.app plus MoniLite.zip.
"""

from __future__ import annotations

import argparse
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

APP, ZIP = "MoniLite.app", "MoniLite.zip"
BUNDLE_ID, LAUNCH_ID = "com.dpcau.monilite", "com.dpcau.monilite.LaunchAtLogin"
FRAMEWORKS = ("Battery", "Bluetooth", "CPU", "Clock", "Disk", "GPU", "Kit", "Net", "RAM", "Remote", "Sensors")
REMOVED = ("Contents/PlugIns/WidgetsExtension.appex",
           "Contents/Library/LaunchServices/com.dpcau.monilite.SMC.Helper",
           "Contents/Library/LaunchDaemons/com.dpcau.monilite.SMC.Helper.plist")
STRIPPED_DIRS = ("Contents/PlugIns", "Contents/Library/LaunchServices", "Contents/Library/LaunchDaemons")
LICENSES = ("LICENSE", "LICENSE.txt", "Snappy-LICENSE.txt")
LOCATION, SANDBOX = "com.apple.security.personal-information.location", "com.apple.security.app-sandbox"
DROP_APP_KEYS = {"com.apple.security.application-groups", "com.apple.security.cs.disable-library-validation"}
APP_ENTITLEMENTS, LAUNCH_ENTITLEMENTS = {LOCATION: True}, {SANDBOX: True}
MACHO_MAGICS = {b"\xfe\xed\xfa\xce", b"\xce\xfa\xed\xfe", b"\xfe\xed\xfa\xcf", b"\xcf\xfa\xed\xfe",
                b"\xca\xfe\xba\xbe", b"\xbe\xba\xfe\xca", b"\xca\xfe\xba\xbf", b"\xbf\xba\xfe\xca"}
PNG_MAGIC = b"\x89PNG\r\n\x1a\n"
LAUNCH_REL = "Contents/Library/LoginItems/LaunchAtLogin.app"


class PackageError(RuntimeError):
    pass


def fail(message: str) -> None:
    raise PackageError(message)


def require(condition: bool, message: str) -> None:
    if not condition:
        fail(message)


def which(name: str) -> str:
    found = shutil.which(name)
    require(bool(found), f"required tool not found in PATH: {name}")
    return found


def run(args: list[object], what: str) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run([str(arg) for arg in args], text=True, capture_output=True)
    if proc.returncode:
        detail = "\n".join(part.strip() for part in (proc.stdout, proc.stderr) if part.strip())
        fail(f"{what} failed (exit {proc.returncode})" + (f":\n{detail}" if detail else ""))
    return proc


def read_plist(path: Path) -> dict:
    try:
        value = plistlib.loads(path.read_bytes())
    except Exception as error:
        fail(f"cannot read plist {path}: {error}")
    require(isinstance(value, dict), f"plist root is not a dictionary: {path}")
    return value


def write_plist(path: Path, value: dict) -> None:
    temporary = path.with_name(f".{path.name}.tmp-{os.getpid()}")
    try:
        temporary.write_bytes(plistlib.dumps(value, fmt=plistlib.FMT_XML, sort_keys=True))
        os.replace(temporary, path)
    except OSError as error:
        fail(f"cannot write plist {path}: {error}")


def inside(path: Path, root: Path) -> bool:
    try:
        path.relative_to(root)
        return True
    except ValueError:
        return False


def walk(root: Path):
    for directory, dirnames, filenames in os.walk(root, followlinks=False):
        base = Path(directory)
        for name in sorted(dirnames + filenames):
            yield base / name


def regular_files(root: Path) -> list[Path]:
    found: list[Path] = []
    for directory, dirnames, filenames in os.walk(root, followlinks=False):
        base = Path(directory)
        dirnames[:] = [name for name in dirnames if not (base / name).is_symlink()]
        found.extend(base / name for name in filenames if (base / name).is_file() and not (base / name).is_symlink())
    return sorted(found, key=lambda path: (-len(path.parts), str(path)))


def macho(path: Path) -> bool:
    try:
        if path.is_symlink() or not path.is_file():
            return False
        with path.open("rb") as handle:
            return handle.read(4) in MACHO_MAGICS
    except OSError:
        return False


def executable(path: Path) -> bool:
    return not path.is_symlink() and path.is_file() and os.access(path, os.X_OK) and macho(path)


def nonempty(path: Path) -> bool:
    try:
        return not path.is_symlink() and path.is_file() and path.stat().st_size > 0
    except OSError:
        return False


def png(path: Path) -> bool:
    try:
        return nonempty(path) and path.read_bytes()[:8] == PNG_MAGIC
    except OSError:
        return False


def check_symlinks(app: Path) -> None:
    """Surviving staged symlinks may only point inside their own versioned framework."""
    frameworks = app.resolve() / "Contents" / "Frameworks"
    allowed = [frameworks / f"{name}.framework" for name in FRAMEWORKS]
    removed = [Path(relative) for relative in REMOVED]
    for path in walk(app):
        if not path.is_symlink():
            continue
        relative, target = path.relative_to(app), os.readlink(path)
        # Embedded extensions and helpers are deleted before signing. Xcode's real
        # WidgetsExtension contains nested framework symlinks, so validate every
        # surviving link after stripping instead of rejecting removed content.
        if any(inside(relative, root) for root in removed):
            continue
        require(not os.path.isabs(target), f"absolute symlink is not allowed: {relative} -> {target}")
        try:
            parent, resolved = path.parent.resolve(), (path.parent / target).resolve(strict=False)
        except (OSError, RuntimeError) as error:
            fail(f"invalid symlink {relative} -> {target}: {error}")
        owner = next((root for root in allowed if inside(parent, root)), None)
        require(owner is not None and inside(resolved, owner) and resolved.exists(),
                f"symlink must stay inside its versioned framework: {relative} -> {target}")


def read_entitlements(path: Path, kind: str) -> dict:
    require(not path.is_symlink() and path.is_file(), f"{kind} entitlements file does not exist: {path}")
    source = read_plist(path)
    if kind == "app":
        require(not any("team-identifier" in key.lower() for key in source), f"refusing team-bound app entitlement in {path}")
        unexpected = sorted(set(source) - {LOCATION} - DROP_APP_KEYS)
        require(not unexpected, f"unexpected app entitlement(s): {unexpected!r}")
        require(source.get(LOCATION) is True, f"{LOCATION} must be enabled in {path}")
        return dict(APP_ENTITLEMENTS)
    require(set(source) == {SANDBOX} and source.get(SANDBOX) is True,
            f"LaunchAtLogin must contain only {SANDBOX}=true: {path}")
    return dict(LAUNCH_ENTITLEMENTS)


def remove_path(path: Path) -> None:
    if path.is_symlink() or path.is_file():
        path.unlink()
    elif path.is_dir():
        shutil.rmtree(path)


def strip_components(app: Path) -> None:
    for relative in REMOVED:
        remove_path(app / relative)
    for relative in STRIPPED_DIRS:
        directory = app / relative
        if directory.is_dir() and not directory.is_symlink():
            try:
                directory.rmdir()
            except OSError:
                pass
    info_path = app / "Contents" / "Info.plist"
    require(not info_path.is_symlink() and info_path.is_file(), "app Contents/Info.plist is not a regular file")
    for path in walk(app):
        if path.name != "Info.plist":
            continue
        relative = path.relative_to(app)
        require(not path.is_symlink() and path.is_file(), f"Info.plist is not a regular file: {relative}")
        info = read_plist(path)
        if path == info_path:
            info.pop("SMPrivilegedExecutables", None)
            info["MoniLiteUpdateChannel"] = "preview"
        if info.get("TeamId") not in (None, ""):
            info["TeamId"] = ""
        write_plist(path, info)


def verify_layout(app: Path) -> None:
    require(not app.is_symlink() and app.is_dir(), f"app is not a real directory: {app}")
    check_symlinks(app)
    for relative in STRIPPED_DIRS:
        path = app / relative
        require(not path.exists() and not path.is_symlink(), f"stripped component directory remains: {relative}")
    contents, info_path = app / "Contents", app / "Contents" / "Info.plist"
    require(not contents.is_symlink() and contents.is_dir(), "invalid app Contents directory")
    require(not info_path.is_symlink() and info_path.is_file(), "invalid app Contents/Info.plist")
    info = read_plist(info_path)
    for key, value in {"CFBundleIdentifier": BUNDLE_ID, "CFBundleDisplayName": "Moni Lite", "CFBundleExecutable": "MoniLite"}.items():
        require(info.get(key) == value, f"{key} is {info.get(key)!r}, expected {value!r}")
    require(info.get("CFBundleName") in (None, "MoniLite"), f"unexpected CFBundleName: {info.get('CFBundleName')!r}")
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        value = info.get(key)
        require(isinstance(value, str) and bool(value) and "$(" not in value, f"{key} is missing or unresolved")
    require("SMPrivilegedExecutables" not in info, "staged app still contains SMPrivilegedExecutables")
    require(info.get("TeamId") in (None, ""), f"staged app contains a non-empty TeamId: {info.get('TeamId')!r}")
    require(executable(contents / "MacOS" / "MoniLite"), "main executable is missing, not executable, or not Mach-O")

    frameworks = contents / "Frameworks"
    require(not frameworks.is_symlink() and frameworks.is_dir(), "Contents/Frameworks is missing")
    expected = {f"{name}.framework" for name in FRAMEWORKS}
    found = {path.name for path in frameworks.iterdir() if path.name.endswith(".framework")}
    require(found == expected, f"framework set mismatch: missing={sorted(expected - found)!r}, extra={sorted(found - expected)!r}")
    for path in walk(app):
        relative, name = path.relative_to(app).as_posix(), path.name
        require(not name.endswith((".appex", ".xpc")), f"unexpected app extension or XPC remains: {relative}")
        require(not (name.endswith(".app") and relative != LAUNCH_REL), f"unexpected nested app bundle: {relative}")
        require(not (name.endswith(".framework") and (path.parent != frameworks or name not in expected)), f"unexpected nested framework: {relative}")
        require(name not in {"SMPrivilegedExecutables", "SMAuthorizedClients"}, f"unexpected privileged helper metadata: {relative}")
        if name == "Info.plist" and path != info_path:
            nested = read_plist(path)
            require(not ({"SMPrivilegedExecutables", "SMAuthorizedClients"} & set(nested)), f"nested Info.plist has privileged metadata: {relative}")
            require(nested.get("TeamId") in (None, ""), f"nested Info.plist has a non-empty TeamId: {relative}")

    for name in FRAMEWORKS:
        bundle, versions = frameworks / f"{name}.framework", frameworks / f"{name}.framework" / "Versions"
        current, top_level = versions / "Current", bundle / name
        require(not bundle.is_symlink() and bundle.is_dir() and not versions.is_symlink() and versions.is_dir()
                and current.is_symlink() and top_level.is_symlink(), f"{name}.framework is not a versioned framework")
        try:
            current_resolved, binary = current.resolve(), current / name
            binary_resolved = binary.resolve()
        except (OSError, RuntimeError) as error:
            fail(f"{name}.framework has invalid version links: {error}")
        require(current_resolved.parent == versions.resolve() and inside(current_resolved, versions.resolve()),
                f"{name}.framework Versions/Current escapes the framework")
        require(executable(binary) and inside(binary_resolved, bundle.resolve()), f"{name}.framework executable is invalid")
        require(top_level.resolve() == binary_resolved, f"{name}.framework top-level binary link is invalid")
        nested_info = current / "Resources" / "Info.plist"
        require(not nested_info.is_symlink() and nested_info.is_file()
                and read_plist(nested_info).get("CFBundleIdentifier") == f"{BUNDLE_ID}.{name}",
                f"{name}.framework Info.plist or CFBundleIdentifier is invalid")

    launch = app / LAUNCH_REL
    launch_info_path = launch / "Contents" / "Info.plist"
    require(not launch.is_symlink() and launch.is_dir(), "LaunchAtLogin bundle is missing")
    require(not launch_info_path.is_symlink() and launch_info_path.is_file(), "LaunchAtLogin Info.plist is missing")
    launch_info = read_plist(launch_info_path)
    require(launch_info.get("CFBundleIdentifier") == LAUNCH_ID and launch_info.get("CFBundleExecutable") == "LaunchAtLogin",
            "LaunchAtLogin bundle identity is invalid")
    require(launch_info.get("LSBackgroundOnly") is True, "LaunchAtLogin must remain LSBackgroundOnly")
    require(executable(launch / "Contents" / "MacOS" / "LaunchAtLogin"), "LaunchAtLogin executable is invalid")

    resources = contents / "Resources"
    require(not resources.is_symlink() and resources.is_dir(), "Contents/Resources is missing")
    require(executable(resources / "smc"), "required SMC resource is missing or invalid: Contents/Resources/smc")
    for name in LICENSES:
        require(nonempty(resources / "Licenses" / name), f"bundled license is missing or empty: {name}")
    for name in ("MenuBarIcon.png", "MenuBarIcon@2x.png"):
        require(png(resources / name), f"menu bar icon resource is missing or invalid: {name}")
    candidates = [resources / "Assets.car", resources / "MoniLite.icon" / "icon.json", *resources.glob("*.icns")]
    for key in ("CFBundleIconFile", "CFBundleIconName"):
        value = info.get(key)
        if isinstance(value, str) and value.strip():
            value = value.strip()
            candidates += [resources / value, resources / f"{value}.icns", resources / f"{value}.car", resources / f"{value}.icon" / "icon.json"]
    require(any(nonempty(path) and inside(path.resolve(), resources.resolve()) for path in candidates),
            "compiled app icon resource is missing")


def macho_files(root: Path) -> list[Path]:
    return [path for path in regular_files(root) if macho(path)]


def signing_targets(app: Path) -> list[tuple[Path, str | None, dict, bool]]:
    """Return standalone Mach-O targets and bundle targets in inside-out order."""
    frameworks = app / "Contents" / "Frameworks"
    targets: list[tuple[Path, str | None, dict, bool]] = []
    covered: list[Path] = []
    for name in FRAMEWORKS:
        bundle = frameworks / f"{name}.framework"
        main_binary = (bundle / "Versions" / "Current" / name).resolve()
        targets += [(path, None, {}, False) for path in macho_files(bundle) if path.resolve() != main_binary]
        targets.append((bundle, f"{BUNDLE_ID}.{name}", {}, True))
        covered.append(bundle.resolve())
    launch = app / LAUNCH_REL
    launch_binary = (launch / "Contents" / "MacOS" / "LaunchAtLogin").resolve()
    targets += [(path, None, {}, False) for path in macho_files(launch) if path.resolve() != launch_binary]
    targets.append((launch, LAUNCH_ID, LAUNCH_ENTITLEMENTS, True))
    covered.append(launch.resolve())
    app_binary = (app / "Contents" / "MacOS" / "MoniLite").resolve()
    for path in macho_files(app):
        resolved = path.resolve()
        if resolved != app_binary and not any(inside(resolved, root) for root in covered):
            targets.append((path, None, {}, False))
    targets.append((app, BUNDLE_ID, APP_ENTITLEMENTS, True))
    return targets


def sign_app(app: Path, app_entitlements: Path, launch_entitlements: Path) -> None:
    codesign, entitlements = which("codesign"), {LAUNCH_ID: launch_entitlements, BUNDLE_ID: app_entitlements}
    for path, identifier, _, is_bundle in signing_targets(app):
        command: list[object] = [codesign, "--force", "--sign", "-", "--timestamp=none"]
        if is_bundle and identifier in entitlements:
            command += ["--entitlements", entitlements[identifier]]
        command.append(path)
        run(command, f"codesign {path}")


def signature_output(codesign: str, path: Path) -> str:
    proc = subprocess.run([codesign, "-dvvv", str(path)], text=True, capture_output=True)
    output = f"{proc.stdout}{proc.stderr}"
    require(proc.returncode == 0, f"codesign cannot inspect {path}:\n{output.strip()}")
    return output


def is_adhoc_output(output: str, identifier: str | None = None) -> bool:
    if "Signature=adhoc" not in output or "TeamIdentifier=not set" not in output or re.search(r"(?m)^Authority=", output):
        return False
    flags = re.findall(r"flags=0x[0-9a-fA-F]+\(([^)]*)\)", output)
    if not flags or any("runtime" in item.lower() for item in flags):
        return False
    if identifier is not None:
        match = re.search(r"(?m)^Identifier=(.+)$", output)
        return bool(match and match.group(1).strip() == identifier)
    return True


def signature_entitlements(codesign: str, path: Path) -> dict:
    proc = subprocess.run([codesign, "-d", "--entitlements", "-", "--xml", str(path)], text=True, capture_output=True)
    require(proc.returncode == 0, f"codesign cannot read entitlements for {path}: {proc.stderr.strip()}")
    text = proc.stdout.strip()
    if not text:
        return {}
    try:
        value = plistlib.loads(text.encode("utf-8"))
    except Exception as error:
        fail(f"codesign returned malformed entitlements for {path}: {error}")
    require(isinstance(value, dict), f"codesign returned non-dictionary entitlements for {path}")
    return value


def verify_app(app: Path, app_entitlements: dict, launch_entitlements: dict) -> None:
    verify_layout(app)
    codesign = which("codesign")
    for path, identifier, entitlements, is_bundle in signing_targets(app):
        command: list[object] = [codesign, "--verify"] + (["--deep"] if is_bundle else []) + ["--strict", path]
        run(command, f"verify signature for {path}")
        require(is_adhoc_output(signature_output(codesign, path), identifier), f"unexpected signature for {path}")
        require(signature_entitlements(codesign, path) == entitlements, f"entitlements changed for {path}")


def verify_zip(zip_path: Path, app_entitlements: dict, launch_entitlements: dict) -> None:
    run([which("unzip"), "-t", zip_path], f"test ZIP {zip_path}")
    with tempfile.TemporaryDirectory(prefix="monilite-local-zip.") as temp:
        run([which("ditto"), "-x", "-k", zip_path, temp], f"extract ZIP {zip_path}")
        verify_app(Path(temp) / APP, app_entitlements, launch_entitlements)


def previous_local_package(app: Path) -> bool:
    if app.is_symlink() or not app.is_dir():
        return False
    try:
        verify_layout(app)
        codesign = which("codesign")
        launch = app / LAUNCH_REL
        if signature_entitlements(codesign, app) != APP_ENTITLEMENTS:
            return False
        if signature_entitlements(codesign, launch) != LAUNCH_ENTITLEMENTS:
            return False
        run([codesign, "--verify", "--deep", "--strict", app], "verify previous local package")
        return is_adhoc_output(signature_output(codesign, app), BUNDLE_ID)
    except (PackageError, OSError):
        return False


def previous_local_zip(zip_path: Path) -> bool:
    if zip_path.is_symlink() or not zip_path.is_file():
        return False
    try:
        ditto = which("ditto")
    except PackageError:
        return False
    with tempfile.TemporaryDirectory(prefix="monilite-local-previous-zip.") as temp:
        check = subprocess.run([ditto, "-x", "-k", str(zip_path), temp], text=True, capture_output=True)
        return check.returncode == 0 and previous_local_package(Path(temp) / APP)


def prepare_output(output_dir: Path, source_app: Path) -> Path:
    require(not output_dir.is_symlink() and (not output_dir.exists() or output_dir.is_dir()), f"output path is not a directory: {output_dir}")
    output, source = output_dir.resolve(), source_app.resolve()
    require(not inside(output, source) and not inside(source, output), "output directory must not overlap the input app bundle")
    output.mkdir(parents=True, exist_ok=True)
    final_app, final_zip = output / APP, output / ZIP
    has_app = final_app.exists() or final_app.is_symlink()
    has_zip = final_zip.exists() or final_zip.is_symlink()
    require(not has_app or previous_local_package(final_app), f"refusing to overwrite unrelated existing app: {final_app}")
    require(not has_zip or (final_zip.is_file() and not final_zip.is_symlink() and has_app and previous_local_zip(final_zip)),
            f"refusing to overwrite unrelated existing ZIP: {final_zip}")
    return output


def package_app(source_app: Path, output_dir: Path, app_entitlements_source: Path, launch_entitlements_source: Path) -> tuple[Path, Path]:
    require(not source_app.is_symlink() and source_app.is_dir(), f"input app bundle does not exist or is not a directory: {source_app}")
    app_entitlements = read_entitlements(app_entitlements_source, "app")
    launch_entitlements = read_entitlements(launch_entitlements_source, "LaunchAtLogin")
    output, ditto = prepare_output(output_dir, source_app), which("ditto")
    with tempfile.TemporaryDirectory(prefix="monilite-local-package.") as temp:
        temp_root, staged = Path(temp), Path(temp) / APP
        run([ditto, source_app, staged], f"copy {source_app} into staging")
        check_symlinks(staged)
        strip_components(staged)
        verify_layout(staged)
        app_ent_file, launch_ent_file = temp_root / "app.entitlements", temp_root / "launch.entitlements"
        write_plist(app_ent_file, app_entitlements)
        write_plist(launch_ent_file, launch_entitlements)
        sign_app(staged, app_ent_file, launch_ent_file)
        verify_app(staged, app_entitlements, launch_entitlements)
        publish = Path(tempfile.mkdtemp(prefix=".monilite-local-publish-", dir=str(output)))
        try:
            published_app, published_zip = publish / APP, publish / ZIP
            run([ditto, staged, published_app], "stage signed app")
            run([ditto, "-c", "-k", "--keepParent", published_app, published_zip], "create local ZIP")
            verify_zip(published_zip, app_entitlements, launch_entitlements)
            for final in (output / APP, output / ZIP):
                if final.exists() or final.is_symlink():
                    remove_path(final)
            os.replace(published_app, output / APP)
            os.replace(published_zip, output / ZIP)
            return output / APP, output / ZIP
        finally:
            shutil.rmtree(publish, ignore_errors=True)


def main(argv: list[str]) -> int:
    repo = Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, help="path to the built MoniLite.app")
    parser.add_argument("--output-dir", default=str(repo / "build" / "local"), help="directory for MoniLite.app and MoniLite.zip")
    parser.add_argument("--app-entitlements", default=str(repo / "Stats" / "Supporting Files" / "Stats.entitlements"))
    parser.add_argument("--launch-entitlements", default=str(repo / "LaunchAtLogin" / "LaunchAtLogin.entitlements"))
    args = parser.parse_args(argv)
    try:
        app_path, zip_path = package_app(Path(args.app), Path(args.output_dir), Path(args.app_entitlements), Path(args.launch_entitlements))
    except (PackageError, OSError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1
    print(f"Local package created (ad-hoc signed, no Developer ID):\n  app: {app_path}\n  zip: {zip_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
