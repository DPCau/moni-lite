#!/usr/bin/env python3
"""Verify that Moni Lite and its SMC helper authorize each other for the same Apple team.

This is a local, offline check used by `make verify` and the release workflow. It reads
the built artifacts only; it never contacts the network or the keychain.

Checks:
  1. The main app's Info.plist `SMPrivilegedExecutables` requirement for the helper pins
     `certificate leaf[subject.OU]` (the Apple Team ID) at the top level of the
     requirement, so both alternative certificate clauses are restricted to that team.
  2. The helper binary's embedded `__TEXT,__info_plist` `SMAuthorizedClients` requirement
     for the main app pins the same top-level team clause.
  3. Both teams are non-empty and identical (and match --expected-team when given).
  4. Unless --allow-unsigned is passed, `codesign` reports the same non-empty
     TeamIdentifier for the app bundle and for the helper binary.

Exit status is 0 only when every check passes.
"""

from __future__ import annotations

import argparse
import plistlib
import re
import struct
import subprocess
import sys
from pathlib import Path

APP_BUNDLE_ID = "com.dpcau.monilite"
HELPER_BUNDLE_ID = "com.dpcau.monilite.SMC.Helper"
HELPER_RELATIVE_PATH = "Contents/Library/LaunchServices/com.dpcau.monilite.SMC.Helper"
HELPER_PLIST_PATH = "Contents/Info.plist"

_TEAM = r'(?:"(?P<quoted>[^"]*)"|(?P<bare>[A-Za-z0-9]+))'
_CERT_ALTERNATIVES = (
    r"\(certificate leaf\[field\.1\.2\.840\.113635\.100\.6\.1\.9\] /\* exists \*/ "
    r"or certificate 1\[field\.1\.2\.840\.113635\.100\.6\.2\.6\] /\* exists \*/ "
    r"and certificate leaf\[field\.1\.2\.840\.113635\.100\.6\.1\.13\] /\* exists \*/\)"
)


class CheckError(Exception):
    pass


def _normalize(requirement: str) -> str:
    return " ".join(requirement.split())


def _team_pattern(identifier: str) -> re.Pattern[str]:
    return re.compile(
        r'anchor apple generic and identifier "'
        + re.escape(identifier)
        + r'" and certificate leaf\[subject\.OU\] = '
        + _TEAM
        + r" and "
        + _CERT_ALTERNATIVES
    )


def extract_team(requirement: str, identifier: str, role: str) -> str:
    """Return the top-level team clause of a requirement, or raise CheckError."""
    normalized = _normalize(requirement)
    match = _team_pattern(identifier).fullmatch(normalized)
    if match is None:
        raise CheckError(
            f"{role}: requirement for {identifier} is not the expected team-bound form: {normalized}"
        )
    team = match.group("quoted") if match.group("quoted") is not None else match.group("bare")
    if not team:
        raise CheckError(
            f"{role}: requirement for {identifier} has an empty team clause; "
            "an unsigned build must not accept any team (and cannot authorize the helper)"
        )
    return team


def read_app_plist(path: Path) -> dict:
    if not path.is_file():
        raise CheckError(f"missing app Info.plist: {path}")
    try:
        with path.open("rb") as handle:
            return plistlib.load(handle)
    except Exception as exc:  # plistlib raises several exception types
        raise CheckError(f"cannot parse {path}: {exc}") from exc


def macho_section(data: bytes, segname: str, sectname: str) -> bytes | None:
    """Return the raw bytes of a Mach-O section from a thin slice, or None."""
    if len(data) < 28:
        raise CheckError("Mach-O slice is too small")
    le_magic = struct.unpack_from("<I", data, 0)[0]
    be_magic = struct.unpack_from(">I", data, 0)[0]
    if le_magic in (0xFEEDFACF, 0xFEEDFACE):
        endian, is_64 = "<", le_magic == 0xFEEDFACF
    elif be_magic in (0xFEEDFACF, 0xFEEDFACE):
        endian, is_64 = ">", be_magic == 0xFEEDFACF
    else:
        raise CheckError("not a Mach-O file")

    ncmds = struct.unpack_from(endian + "I", data, 16)[0]
    offset = 32 if is_64 else 28
    for _ in range(ncmds):
        if offset + 8 > len(data):
            raise CheckError("truncated Mach-O load commands")
        cmd, cmdsize = struct.unpack_from(endian + "II", data, offset)
        if cmdsize < 8:
            raise CheckError("invalid Mach-O load command size")
        if is_64 and cmd == 0x19:  # LC_SEGMENT_64
            nsects = struct.unpack_from(endian + "I", data, offset + 64)[0]
            section_base = offset + 72
            for index in range(nsects):
                section = section_base + index * 80
                name = data[section : section + 16].rstrip(b"\0").decode("ascii", "replace")
                segment = data[section + 16 : section + 32].rstrip(b"\0").decode("ascii", "replace")
                if name == sectname and segment == segname:
                    size = struct.unpack_from(endian + "Q", data, section + 40)[0]
                    file_offset = struct.unpack_from(endian + "I", data, section + 48)[0]
                    return data[file_offset : file_offset + size]
        elif not is_64 and cmd == 0x1:  # LC_SEGMENT
            nsects = struct.unpack_from(endian + "I", data, offset + 48)[0]
            section_base = offset + 56
            for index in range(nsects):
                section = section_base + index * 68
                name = data[section : section + 16].rstrip(b"\0").decode("ascii", "replace")
                segment = data[section + 16 : section + 32].rstrip(b"\0").decode("ascii", "replace")
                if name == sectname and segment == segname:
                    size = struct.unpack_from(endian + "I", data, section + 36)[0]
                    file_offset = struct.unpack_from(endian + "I", data, section + 40)[0]
                    return data[file_offset : file_offset + size]
        offset += cmdsize
    return None


def macho_slices(data: bytes) -> list[bytes]:
    if len(data) < 8:
        raise CheckError("binary is too small to be a Mach-O file")
    magic = struct.unpack_from(">I", data, 0)[0]
    if magic == 0xCAFEBABE:  # FAT_MAGIC
        count = struct.unpack_from(">I", data, 4)[0]
        slices = []
        for index in range(count):
            _, _, offset, size, _ = struct.unpack_from(">iiIII", data, 8 + index * 20)
            slices.append(data[offset : offset + size])
        return slices
    if magic == 0xCAFEBABF:  # FAT_MAGIC_64
        count = struct.unpack_from(">I", data, 4)[0]
        slices = []
        for index in range(count):
            _, _, offset, size, _, _ = struct.unpack_from(">iiQQII", data, 8 + index * 32)
            slices.append(data[offset : offset + size])
        return slices
    return [data]


def read_helper_embedded_plist(path: Path) -> dict:
    if not path.is_file():
        raise CheckError(f"missing helper binary: {path}")
    data = path.read_bytes()
    payloads = []
    for index, slice_data in enumerate(macho_slices(data)):
        section = macho_section(slice_data, "__TEXT", "__info_plist")
        if section is None:
            raise CheckError(f"{path}: Mach-O slice {index} has no __TEXT,__info_plist section")
        payloads.append(section)
    if not payloads:
        raise CheckError(f"{path}: no Mach-O slices found")
    for other in payloads[1:]:
        if other != payloads[0]:
            raise CheckError(f"{path}: embedded __info_plist differs between Mach-O slices")
    try:
        return plistlib.loads(payloads[0])
    except Exception as exc:
        raise CheckError(f"{path}: cannot parse embedded __info_plist: {exc}") from exc


def codesign_team_identifier(path: Path) -> str | None:
    proc = subprocess.run(
        ["/usr/bin/codesign", "-dv", "--verbose=4", str(path)],
        capture_output=True,
        text=True,
    )
    output = f"{proc.stderr or ''}{proc.stdout or ''}"
    if "not signed at all" in output:
        return None
    match = re.search(r"^TeamIdentifier=(.+)$", output, re.MULTILINE)
    if match is None:
        return None
    value = match.group(1).strip()
    return value or None


def verify(
    app_info_plist: Path,
    helper_binary: Path,
    expected_team: str | None,
    allow_unsigned: bool,
    app_bundle: Path | None,
) -> list[str]:
    lines: list[str] = []

    app_info = read_app_plist(app_info_plist)
    privileged = app_info.get("SMPrivilegedExecutables")
    if not isinstance(privileged, dict):
        raise CheckError(f"{app_info_plist}: missing SMPrivilegedExecutables dictionary")
    if HELPER_BUNDLE_ID not in privileged:
        raise CheckError(f"{app_info_plist}: SMPrivilegedExecutables has no {HELPER_BUNDLE_ID} entry")
    app_requirement = privileged[HELPER_BUNDLE_ID]
    if not isinstance(app_requirement, str):
        raise CheckError(f"{app_info_plist}: SMPrivilegedExecutables[{HELPER_BUNDLE_ID}] is not a string")
    app_team = extract_team(app_requirement, HELPER_BUNDLE_ID, "main app SMPrivilegedExecutables")
    lines.append(f"app SMPrivilegedExecutables team: {app_team}")

    helper_info = read_helper_embedded_plist(helper_binary)
    authorized = helper_info.get("SMAuthorizedClients")
    if not isinstance(authorized, list) or not authorized:
        raise CheckError(f"{helper_binary}: embedded Info.plist has no SMAuthorizedClients entries")
    helper_teams = {
        extract_team(entry, APP_BUNDLE_ID, "helper SMAuthorizedClients")
        for entry in authorized
        if isinstance(entry, str)
    }
    if not helper_teams:
        raise CheckError(f"{helper_binary}: SMAuthorizedClients has no usable string requirement")
    if len(helper_teams) != 1:
        raise CheckError(f"{helper_binary}: SMAuthorizedClients binds multiple teams: {sorted(helper_teams)}")
    helper_team = next(iter(helper_teams))
    lines.append(f"helper SMAuthorizedClients team:  {helper_team}")

    if app_team != helper_team:
        raise CheckError(
            f"team mismatch: main app pins {app_team!r} but helper authorizes {helper_team!r}"
        )

    plist_team = app_info.get("TeamId")
    if not isinstance(plist_team, str) or plist_team != app_team:
        raise CheckError(
            f"{app_info_plist}: TeamId is {plist_team!r}, expected the same team {app_team!r}"
        )
    lines.append(f"app Info.plist TeamId:             {plist_team}")

    if expected_team is not None:
        if not expected_team.strip():
            raise CheckError("--expected-team must be a non-empty Team ID")
        if app_team != expected_team:
            raise CheckError(f"team mismatch: artifacts bind {app_team!r}, expected {expected_team!r}")
        lines.append(f"expected team:                     {expected_team}")

    if not allow_unsigned:
        if app_bundle is None:
            raise CheckError("codesign verification needs --app (or pass --allow-unsigned)")
        for label, target in (("app", app_bundle), ("helper", helper_binary)):
            identifier = codesign_team_identifier(target)
            if identifier is None:
                raise CheckError(f"{label} is not signed with a team identifier: {target}")
            if identifier != app_team:
                raise CheckError(
                    f"{label} code signature TeamIdentifier {identifier!r} does not match {app_team!r}"
                )
            lines.append(f"{label} codesign TeamIdentifier:       {identifier}")

    return lines


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--app", type=Path, help="path to the built MoniLite.app bundle")
    parser.add_argument("--app-info-plist", type=Path, help="override path to the built app Info.plist")
    parser.add_argument("--helper", type=Path, help="override path to the helper binary")
    parser.add_argument("--expected-team", default=None, help="Team ID that both sides must bind")
    parser.add_argument(
        "--allow-unsigned",
        action="store_true",
        help="skip codesign TeamIdentifier checks (for static/local tests of unsigned binaries)",
    )
    args = parser.parse_args(argv)

    app_bundle: Path | None = args.app
    app_info_plist: Path | None = args.app_info_plist
    helper_binary: Path | None = args.helper
    if app_bundle is not None:
        app_info_plist = app_info_plist or app_bundle / HELPER_PLIST_PATH
        helper_binary = helper_binary or app_bundle / HELPER_RELATIVE_PATH
    if app_info_plist is None or helper_binary is None:
        parser.error("provide --app, or both --app-info-plist and --helper")
    if not args.allow_unsigned and app_bundle is None:
        parser.error("codesign verification needs --app (or pass --allow-unsigned)")

    try:
        lines = verify(app_info_plist, helper_binary, args.expected_team, args.allow_unsigned, app_bundle)
    except CheckError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    print("Team binding verified:")
    for line in lines:
        print(f"  {line}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
