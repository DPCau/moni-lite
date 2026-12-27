#!/usr/bin/env python3
"""Core isolated regression tests for the local build and packaging scripts.

Fixtures are real clang Mach-O bundles, signed/verified and zipped with the real system codesign,
ditto and unzip. xcodebuild is a PATH stub and the Makefile is only exercised with `make -n`
(never a real release). No network, keychain, install, launch, Finder or privileged action.
"""
from __future__ import annotations

import hashlib, json, os, plistlib, re, shlex, shutil, subprocess, sys, tempfile, unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
SCRIPTS = REPO / "Kit" / "scripts"
LOCAL_PACKAGE, BUILD_LOCAL = SCRIPTS / "local_package.py", SCRIPTS / "build_local.py"
APP_ENT, LAUNCH_ENT = REPO / "Stats/Supporting Files/Stats.entitlements", REPO / "LaunchAtLogin/LaunchAtLogin.entitlements"
APP, ZIP, BUNDLE_ID = "MoniLite.app", "MoniLite.zip", "com.dpcau.monilite"
APP_VERSION, APP_BUILD = "0.2.1", "3"
LAUNCH_REL, INFO_PATH = "Contents/Library/LoginItems/LaunchAtLogin.app", "Contents/Info.plist"
FRAMEWORKS = ("Battery", "Bluetooth", "CPU", "Clock", "Disk", "GPU", "Kit", "Net", "RAM", "Sensors")
PNG, VERSION_PLIST = b"\x89PNG\r\n\x1a\n" + b"fake-png", REPO / "Stats/Supporting Files/Info.plist"
WIDGET_VERSION_PLIST = REPO / "Widgets/Supporting Files/Info.plist"


def run(args, **kw):
    kw.setdefault("text", True)
    kw.setdefault("capture_output", True)
    return subprocess.run([str(a) for a in args], **kw)


def ok(args, **kw):
    proc = run(args, **kw)
    if proc.returncode:
        raise AssertionError(f"{args} failed ({proc.returncode})\n{proc.stdout}\n{proc.stderr}")
    return proc


def plist(path: Path, value: dict | None = None):
    if value is None:
        return plistlib.loads(path.read_bytes())
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(plistlib.dumps(value, fmt=plistlib.FMT_XML))


def snapshot(root: Path) -> dict[str, str]:
    out = {}
    for base, dirs, files in os.walk(root, followlinks=False):
        for path in (Path(base) / name for name in sorted(dirs + files)):
            if path.is_symlink():
                out[str(path.relative_to(root))] = "link:" + os.readlink(path)
            elif path.is_file():
                out[str(path.relative_to(root))] = "file:" + hashlib.sha256(path.read_bytes()).hexdigest()
    return out


def make_fixture(dest: Path, work: Path) -> Path:
    """Real unsigned MoniLite.app, including the widget/helper components the packager strips."""
    work.mkdir(parents=True, exist_ok=True)
    (work / "lib.c").write_text("int moni_dummy(void) { return 0; }\n")
    (work / "main.c").write_text("int main(void) { return 0; }\n")
    dylib, exe = work / "lib.dylib", work / "exe"
    ok(["clang", "-dynamiclib", "-o", dylib, work / "lib.c"])
    ok(["clang", "-o", exe, work / "main.c"])
    app, res = dest / APP, dest / APP / "Contents" / "Resources"
    (app / "Contents/MacOS").mkdir(parents=True)
    (res / "Licenses").mkdir(parents=True)
    shutil.copy2(exe, app / "Contents/MacOS/MoniLite")
    shutil.copy2(exe, res / "smc")
    for name in ("MenuBarIcon.png", "MenuBarIcon@2x.png"):
        (res / name).write_bytes(PNG)
    (res / "Assets.car").write_bytes(b"compiled-assets")
    for name in ("LICENSE", "LICENSE.txt", "Snappy-LICENSE.txt"):
        (res / "Licenses" / name).write_text("license\n")
    plist(app / INFO_PATH, {
        "CFBundleIdentifier": BUNDLE_ID, "CFBundleDisplayName": "Moni Lite", "CFBundleName": "MoniLite",
        "CFBundleExecutable": "MoniLite", "CFBundlePackageType": "APPL", "CFBundleIconName": "MoniLite",
        "CFBundleShortVersionString": APP_VERSION, "CFBundleVersion": APP_BUILD, "LSUIElement": True,
        "SMPrivilegedExecutables": {"com.dpcau.monilite.SMC.Helper": "anchor apple generic"}, "TeamId": "ABCDE12345",
    })
    for rel, data in (("PlugIns/WidgetsExtension.appex/Contents/Info.plist", b"widget"),
                      ("Library/LaunchServices/com.dpcau.monilite.SMC.Helper", b"helper"),
                      ("Library/LaunchDaemons/com.dpcau.monilite.SMC.Helper.plist", b"daemon")):
        path = app / "Contents" / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
    widget_fw = app / "Contents/PlugIns/WidgetsExtension.appex/Contents/Frameworks/Net.framework"
    (widget_fw / "Versions/A").mkdir(parents=True)
    os.symlink("A", widget_fw / "Versions/Current")
    os.symlink("Versions/Current/Net", widget_fw / "Net")
    for name in FRAMEWORKS:
        fw, version = app / "Contents/Frameworks" / f"{name}.framework", app / "Contents/Frameworks" / f"{name}.framework/Versions/A"
        (version / "Resources").mkdir(parents=True)
        shutil.copy2(dylib, version / name)
        plist(version / "Resources/Info.plist", {
            "CFBundleIdentifier": f"{BUNDLE_ID}.{name}", "CFBundleExecutable": name, "CFBundleName": name,
            "CFBundlePackageType": "FMWK", "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1",
            **({"TeamId": "$(DEVELOPMENT_TEAM)"} if name == "CPU" else {})})
        if name == "Kit":
            (version / "Libraries").mkdir()
            shutil.copy2(dylib, version / "Libraries/libNested.dylib")
        os.symlink("A", fw / "Versions/Current")
        os.symlink(f"Versions/Current/{name}", fw / name)
        os.symlink("Versions/Current/Resources", fw / "Resources")
    launch = app / LAUNCH_REL / "Contents"
    (launch / "MacOS").mkdir(parents=True)
    shutil.copy2(exe, launch / "MacOS/LaunchAtLogin")
    plist(launch / "Info.plist", {
        "CFBundleIdentifier": f"{BUNDLE_ID}.LaunchAtLogin", "CFBundleExecutable": "LaunchAtLogin",
        "CFBundleName": "LaunchAtLogin", "CFBundlePackageType": "APPL", "LSBackgroundOnly": True,
        "CFBundleShortVersionString": "1.0", "CFBundleVersion": "1"})
    return app


def signature_details(path: Path) -> str:
    proc = ok(["codesign", "-dvvv", path])
    return proc.stdout + proc.stderr


def entitlements(path: Path) -> dict:
    proc = ok(["codesign", "-d", "--entitlements", "-", "--xml", path])
    return plistlib.loads(proc.stdout.encode()) if proc.stdout.strip() else {}


class LocalPackageTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._tmp = tempfile.TemporaryDirectory(prefix="monilite-test.")
        cls.tmp = Path(cls._tmp.name)
        cls.template = make_fixture(cls.tmp / "template", cls.tmp / "toolchain")
        cls.app_ent, cls.launch_ent = cls.tmp / "app.ent", cls.tmp / "launch.ent"
        shutil.copy2(APP_ENT, cls.app_ent)
        shutil.copy2(LAUNCH_ENT, cls.launch_ent)

    @classmethod
    def tearDownClass(cls):
        cls._tmp.cleanup()

    def setUp(self):
        self._case = tempfile.TemporaryDirectory(prefix="monilite-case.")
        self.case = Path(self._case.name)

    def tearDown(self):
        self._case.cleanup()

    def fresh_app(self) -> Path:
        app = Path(tempfile.mkdtemp(prefix="in-", dir=self.case)) / APP
        shutil.copytree(self.template, app, symlinks=True)
        return app

    def package(self, app: Path, out: Path | None = None, app_ent: Path | None = None, launch_ent: Path | None = None):
        out = out or self.case / "out"
        proc = run([sys.executable, "-B", LOCAL_PACKAGE, "--app", app, "--output-dir", out,
                    "--app-entitlements", app_ent or self.app_ent, "--launch-entitlements", launch_ent or self.launch_ent])
        return proc, out

    def test_package_signs_verifies_and_leaves_input_untouched(self):
        app = self.fresh_app()
        before = snapshot(app)
        proc, out = self.package(app)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(snapshot(app), before, "input bundle changed")
        packaged, zip_path = out / APP, out / ZIP
        info = plist(packaged / INFO_PATH)
        self.assertEqual(info.get("CFBundleShortVersionString"), APP_VERSION)
        self.assertEqual(info.get("CFBundleVersion"), APP_BUILD)
        self.assertEqual(info.get("MoniLiteUpdateChannel"), "preview")
        self.assertNotIn("SMPrivilegedExecutables", info)
        self.assertEqual(info.get("TeamId"), "")
        for name in FRAMEWORKS:
            framework_info = plist(packaged / "Contents/Frameworks" / f"{name}.framework/Versions/Current/Resources/Info.plist")
            self.assertIn(framework_info.get("TeamId"), (None, ""), name)
        for rel in ("Contents/PlugIns", "Contents/Library/LaunchServices", "Contents/Library/LaunchDaemons"):
            self.assertFalse((packaged / rel).exists() or (packaged / rel).is_symlink(), rel)

        ok(["codesign", "--verify", "--deep", "--strict", "--verbose=2", packaged])
        for path, identifier, expected in (
                (packaged, BUNDLE_ID, {"com.apple.security.personal-information.location": True}),
                (packaged / LAUNCH_REL, f"{BUNDLE_ID}.LaunchAtLogin", {"com.apple.security.app-sandbox": True})):
            details = signature_details(path)
            self.assertIn("Signature=adhoc", details)
            self.assertIn("TeamIdentifier=not set", details)
            self.assertNotIn("\nAuthority=", details)
            self.assertNotIn("runtime", details.split("flags=", 1)[1].splitlines()[0])
            self.assertIn(f"Identifier={identifier}", details)
            self.assertEqual(entitlements(path), expected)
        for name in FRAMEWORKS:
            fw = packaged / "Contents/Frameworks" / f"{name}.framework"
            ok(["codesign", "--verify", "--strict", fw])
            self.assertIn("Signature=adhoc", signature_details(fw))
            self.assertEqual(entitlements(fw), {})
        for nested in ("Contents/Resources/smc", "Contents/Frameworks/Kit.framework/Versions/A/Libraries/libNested.dylib"):
            ok(["codesign", "--verify", "--strict", packaged / nested])
            self.assertIn("Signature=adhoc", signature_details(packaged / nested))

        ok(["unzip", "-t", zip_path])
        extracted = self.case / "unzipped"
        ok(["ditto", "-x", "-k", zip_path, extracted])
        ok(["codesign", "--verify", "--deep", "--strict", extracted / APP])
        for name in FRAMEWORKS:
            self.assertTrue((extracted / APP / "Contents/Frameworks" / f"{name}.framework/Versions/Current").is_symlink())

        smc = packaged / "Contents/Resources/smc"
        data = bytearray(smc.read_bytes())
        data[len(data) // 2] ^= 0xFF
        smc.write_bytes(bytes(data))
        self.assertNotEqual(run(["codesign", "--verify", "--deep", "--strict", packaged]).returncode, 0)

    def test_replaces_previous_output_and_keeps_unrelated_files(self):
        app, out = self.fresh_app(), self.case / "out"
        self.assertEqual(self.package(app, out)[0].returncode, 0)
        (out / "keep.txt").write_text("unrelated\n")
        proc, _ = self.package(app, out)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual((out / "keep.txt").read_text(), "unrelated\n")
        ok(["codesign", "--verify", "--deep", "--strict", out / APP])

    def test_rejects_bad_layout_symlinks_and_output_targets(self):
        edit = lambda a, rel, **kw: plist(a / rel, {**plist(a / rel), **kw})  # noqa: E731
        cases = [
            ("missing-framework", "framework set mismatch", lambda a: shutil.rmtree(a / "Contents/Frameworks/Net.framework")),
            ("wrong-id", "CFBundleIdentifier", lambda a: edit(a, INFO_PATH, CFBundleIdentifier="com.example.other")),
            ("missing-launch", "LaunchAtLogin bundle is missing", lambda a: shutil.rmtree(a / LAUNCH_REL)),
            ("appex-directory", "unexpected app extension", lambda a: (a / "Contents/Library/Extra.appex").mkdir()),
            ("leftover-helper", "stripped component directory remains",
             lambda a: (a / "Contents/Library/LaunchServices/other-helper").write_text("x")),
            ("missing-smc", "required SMC resource", lambda a: (a / "Contents/Resources/smc").unlink()),
            ("empty-license", "bundled license", lambda a: (a / "Contents/Resources/Licenses/LICENSE.txt").write_text("")),
            ("missing-menubar-icon", "menu bar icon resource", lambda a: (a / "Contents/Resources/MenuBarIcon@2x.png").unlink()),
            ("missing-app-icon", "compiled app icon resource", lambda a: (a / "Contents/Resources/Assets.car").unlink()),
            ("absolute-symlink", "absolute symlink is not allowed", lambda a: os.symlink("/etc/hosts", a / "Contents/Resources/escape")),
            ("framework-escape", "symlink must stay inside its versioned framework",
             lambda a: (a / "Contents/Frameworks/Kit.framework/Versions/Current").unlink() or os.symlink("../../../../..", a / "Contents/Frameworks/Kit.framework/Versions/Current")),
            ("stripped-parent-symlink", "symlink must stay inside its versioned framework",
             lambda a: shutil.rmtree(a / "Contents/PlugIns") or os.symlink("../Resources", a / "Contents/PlugIns")),
            ("outside-symlink", "symlink must stay inside its versioned framework",
             lambda a: os.symlink("Info.plist", a / "Contents/Resources/escape")),
        ]
        for name, expected, mutate in cases:
            with self.subTest(name=name):
                app = self.fresh_app()
                mutate(app)
                proc, _ = self.package(app, self.case / f"out-{name}")
                self.assertNotEqual(proc.returncode, 0, name)
                self.assertIn(expected, proc.stderr, name)

        app = self.fresh_app()
        proc, _ = self.package(app, app / "Contents/out")
        self.assertIn("must not overlap the input app bundle", proc.stderr)
        (self.case / "out-app" / APP).mkdir(parents=True)
        proc, _ = self.package(app, self.case / "out-app")
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("refusing to overwrite unrelated existing app", proc.stderr)
        zoom = self.case / "out-unrelated"
        (zoom / APP).mkdir(parents=True)
        (zoom / APP / "marker").write_text("not a moni lite package")
        proc, _ = self.package(app, zoom)
        self.assertIn("refusing to overwrite unrelated existing app", proc.stderr)
        zout = self.case / "out-zip"
        zout.mkdir()
        (zout / ZIP).write_text("not a moni lite zip")
        proc, _ = self.package(app, zout)
        self.assertIn("refusing to overwrite unrelated existing ZIP", proc.stderr)

    def test_entitlement_allowlist(self):
        app, base = self.fresh_app(), plist(self.app_ent)
        for name, value, expected in (
                ("team", {**base, "com.apple.developer.team-identifier": "ABCDE12345"}, "refusing team-bound app entitlement"),
                ("extra", {**base, "com.apple.security.cs.allow-jit": True}, "unexpected app entitlement"),
                ("noloc", {"com.apple.security.application-groups": ["X"]}, "must be enabled")):
            with self.subTest(name=name):
                path = self.case / f"{name}.ent"
                plist(path, value)
                proc, _ = self.package(app, self.case / f"out-{name}", app_ent=path)
                self.assertNotEqual(proc.returncode, 0, name)
                self.assertIn(expected, proc.stderr, name)
        empty = self.case / "empty.ent"
        plist(empty, {})
        proc, _ = self.package(app, self.case / "out-nosandbox", launch_ent=empty)
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("LaunchAtLogin must contain only", proc.stderr)


STUB = """#!/bin/sh
if [ "$#" -eq 1 ] && [ "$1" = "-version" ]; then
  [ "${STUB_FAIL_VERSION:-0}" = 1 ] && { echo "xcodebuild: error: tool requires Xcode" >&2; exit 1; }
  echo "Xcode 99.0"; echo "Build version 9999"; exit 0
fi
printf '%s\\n' "$PWD" > "$STUB_LOG.cwd"
printf '%s\\n' "$@" > "$STUB_LOG.args"
[ "${STUB_FAIL_BUILD:-0}" = 1 ] && { echo "stub build failed" >&2; exit 3; }
printf 'mutated-by-stub\\n' > "Widgets/Supporting Files/Info.plist"
DERIVED=""; PREV=""
for arg in "$@"; do
  [ "$PREV" = "-derivedDataPath" ] && DERIVED="$arg"
  PREV="$arg"
done
mkdir -p "$DERIVED/Build/Products/Release"
/usr/bin/ditto "$STUB_APP" "$DERIVED/Build/Products/Release/MoniLite.app"
exit 0
"""
POISON = '#!/bin/sh\necho "$0 $*" >> "$POISON_LOG"\nexit 1\n'


class BuildLocalTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls._tmp = tempfile.TemporaryDirectory(prefix="monilite-build-test.")
        cls.tmp = Path(cls._tmp.name)
        cls.fixture = make_fixture(cls.tmp / "fixture", cls.tmp / "toolchain")

    @classmethod
    def tearDownClass(cls):
        cls._tmp.cleanup()

    def setUp(self):
        self._case = tempfile.TemporaryDirectory(prefix="monilite-build-case.")
        self.case = Path(self._case.name)
        self.repo = self.case / "repo"
        (self.repo / "Stats.xcodeproj").mkdir(parents=True)
        (self.repo / "Stats.xcodeproj/project.pbxproj").write_text("// stub\n")
        (self.repo / "Stats/Supporting Files").mkdir(parents=True)
        shutil.copy2(APP_ENT, self.repo / "Stats/Supporting Files/Stats.entitlements")
        (self.repo / "LaunchAtLogin").mkdir()
        shutil.copy2(LAUNCH_ENT, self.repo / "LaunchAtLogin/LaunchAtLogin.entitlements")
        (self.repo / "Widgets/Supporting Files").mkdir(parents=True)
        self.sentinel = self.repo / "Widgets/Supporting Files/Info.plist"
        self.sentinel.write_text("original-sentinel\n")
        shutil.copytree(SCRIPTS, self.repo / "Kit/scripts", ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
        self.bin, self.log, self.poison = self.case / "bin", self.case / "stub", self.case / "poison.log"
        self.bin.mkdir()
        for name, body in [("xcodebuild", STUB)] + [(t, POISON) for t in ("open", "osascript", "xcrun", "security")]:
            (self.bin / name).write_text(body)
            (self.bin / name).chmod(0o755)

    def tearDown(self):
        self._case.cleanup()

    def build(self, out: Path, **env):
        environment = {**os.environ, "PATH": f"{self.bin}:{os.environ['PATH']}", "STUB_LOG": str(self.log),
                       "STUB_APP": str(self.fixture), "POISON_LOG": str(self.poison), **env}
        return run([sys.executable, "-B", BUILD_LOCAL, "--repo-root", self.repo, "--output-dir", out], env=environment)

    def test_stub_xcodebuild_builds_in_isolated_copy_without_credentials(self):
        out = self.case / "out"
        proc = self.build(out)
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        args = Path(str(self.log) + ".args").read_text().splitlines()
        for wanted in ("-scheme", "Stats", "-configuration", "Release", "-derivedDataPath", "build",
                       "ONLY_ACTIVE_ARCH=NO", "ARCHS=arm64 x86_64", "CODE_SIGNING_ALLOWED=NO",
                       "CODE_SIGNING_ALLOWED[sdk=macosx*]=NO", "CODE_SIGNING_REQUIRED=NO", "CODE_SIGNING_REQUIRED[sdk=macosx*]=NO",
                       "CODE_SIGN_IDENTITY=", "CODE_SIGN_STYLE=Manual", "CODE_SIGN_ENTITLEMENTS=", "CODE_SIGN_ENTITLEMENTS[sdk=macosx*]=",
                       "DEVELOPMENT_TEAM=", "DEVELOPMENT_TEAM[sdk=macosx*]=", "PROVISIONING_PROFILE_SPECIFIER=",
                       "PROVISIONING_PROFILE_SPECIFIER[sdk=macosx*]="):
            self.assertIn(wanted, args)
        cwd = Path(Path(str(self.log) + ".cwd").read_text().strip())
        self.assertNotEqual(cwd.resolve(), self.repo.resolve())
        self.assertFalse(cwd.exists(), "temporary source copy was not cleaned up")
        self.assertEqual(self.sentinel.read_text(), "original-sentinel\n")
        self.assertFalse(self.poison.exists(), "open/osascript/xcrun/security must not run")
        ok(["codesign", "--verify", "--deep", "--strict", out / APP])
        ok(["unzip", "-t", out / ZIP])

    def test_stub_failures_and_clt_only_do_not_publish(self):
        out = self.case / "out-fail"
        self.assertNotEqual(self.build(out, STUB_FAIL_BUILD="1").returncode, 0)
        self.assertFalse((out / APP).exists() or (out / ZIP).exists())
        out2 = self.case / "out-clt"
        proc = self.build(out2, STUB_FAIL_VERSION="1")
        self.assertNotEqual(proc.returncode, 0)
        self.assertIn("full Xcode installation is required", proc.stdout + proc.stderr)
        self.assertFalse((out2 / APP).exists() or (out2 / ZIP).exists())
        self.assertFalse(self.poison.exists())


class VersionConsistencyTests(unittest.TestCase):
    def test_product_versions_match_project_plists_and_fixture(self):
        app_info, widget_info = plist(VERSION_PLIST), plist(WIDGET_VERSION_PLIST)
        project = json.loads(ok(["plutil", "-convert", "json", "-o", "-", REPO / "Stats.xcodeproj/project.pbxproj"]).stdout)
        objects = project["objects"]
        main_debug = objects["9A141106229E721200D29793"]["buildSettings"]
        main_release = objects["9A141107229E721200D29793"]["buildSettings"]
        self.assertEqual(main_debug.get("MARKETING_VERSION"), APP_VERSION)
        self.assertEqual(main_release.get("MARKETING_VERSION"), APP_VERSION)
        self.assertEqual(app_info.get("CFBundleShortVersionString"), "$(MARKETING_VERSION)")
        self.assertEqual(app_info.get("CFBundleVersion"), APP_BUILD)
        self.assertEqual(widget_info.get("CFBundleShortVersionString"), APP_VERSION)
        self.assertEqual(widget_info.get("CFBundleVersion"), APP_BUILD)


class MakefileTests(unittest.TestCase):
    MAKE = shutil.which("make") or "/usr/bin/make"
    UNSAFE_ENV = {"MAKEFLAGS", "MFLAGS", "MAKEOVERRIDES", "GNUMAKEFLAGS", "MAKEFILES", "DEVELOPMENT_TEAM"}

    @classmethod
    def clean_env(cls, **extra):
        env = {key: value for key, value in os.environ.items() if key not in cls.UNSAFE_ENV}
        env.update(extra)
        return env

    def dry(self, *args):
        return run([self.MAKE, "--no-print-directory", "-n", *args], cwd=REPO, env=self.clean_env())

    def test_default_local_and_build_are_local_only(self):
        for args in ((), ("local",), ("build",)):
            with self.subTest(args=args):
                proc = self.dry(*args)
                self.assertEqual(proc.returncode, 0, proc.stderr)
                self.assertIn("Kit/scripts/build_local.py", proc.stdout)
                for forbidden in ("xcodebuild", "next-version", "notarytool", "osascript", "stapler", "open "):
                    self.assertNotIn(forbidden, proc.stdout.replace("make local", ""))

    def test_inherited_pwd_and_make_c_use_repo_curdir(self):
        with tempfile.TemporaryDirectory(prefix="monilite-make-root.") as temp:
            wrong_pwd = (Path(temp) / "wrong-pwd").resolve()
            wrong_pwd.mkdir()
            env = self.clean_env(PWD=str(wrong_pwd))
            cases = (
                ("wrong-pwd", [self.MAKE, "--no-print-directory", "-n"], REPO),
                ("make-c", [self.MAKE, "--no-print-directory", "-n", "-C", REPO], wrong_pwd),
            )
            for name, prefix, cwd in cases:
                with self.subTest(name=name, target="local"):
                    local = run([*prefix, "local"], cwd=cwd, env=env)
                    self.assertEqual(local.returncode, 0, local.stderr)
                    self.assertIn(f'--repo-root "{REPO}" --output-dir "{REPO}/build/local"', local.stdout)
                    self.assertNotIn(str(wrong_pwd), local.stdout)
                with self.subTest(name=name, target="clean"):
                    clean = run([*prefix, "clean"], cwd=cwd, env=env)
                    self.assertEqual(clean.returncode, 0, clean.stderr)
                    self.assertEqual(clean.stdout.count(f'rm -rf "{REPO}/build"'), 1)
                    self.assertNotIn(str(wrong_pwd), clean.stdout)

    def test_spaced_checkout_quotes_curdir_paths(self):
        with tempfile.TemporaryDirectory(prefix="monilite make spaces.") as temp:
            tmp = Path(temp)
            repo = (tmp / "Moni Lite Checkout").resolve()
            wrong_pwd = (tmp / "wrong PWD").resolve()
            repo.mkdir()
            wrong_pwd.mkdir()
            shutil.copy2(REPO / "Makefile", repo / "Makefile")
            env = self.clean_env(PWD=str(wrong_pwd))

            local = run([self.MAKE, "--no-print-directory", "-n", "-C", repo, "local"],
                        cwd=wrong_pwd, env=env)
            self.assertEqual(local.returncode, 0, local.stderr)
            self.assertIn(f'--repo-root "{repo}" --output-dir "{repo}/build/local"', local.stdout)

            clean = run([self.MAKE, "--no-print-directory", "-n", "-C", repo, "clean"],
                        cwd=wrong_pwd, env=env)
            self.assertEqual(clean.returncode, 0, clean.stderr)
            clean_lines = [line for line in clean.stdout.splitlines() if line.startswith("rm -rf ")]
            self.assertEqual(len(clean_lines), 1, clean.stdout)
            self.assertEqual(shlex.split(clean_lines[0]), ["rm", "-rf", str(repo / "build")])

            pipeline_proc = run(
                [self.MAKE, "--no-print-directory", "-j8", "-n", "-C", repo, "release-pipeline",
                 "DEVELOPMENT_TEAM=ABCDE12345"], cwd=wrong_pwd, env=env,
            )
            self.assertEqual(pipeline_proc.returncode, 0, pipeline_proc.stderr)
            pipeline = pipeline_proc.stdout
            for wanted in (
                f'cp "{repo}/exportOptions.plist" "{repo}/build/exportOptions.plist"',
                f'-archivePath "{repo}/build/MoniLite.xcarchive"',
                f'-exportPath "{repo}/build"',
                f'--app "{repo}/build/MoniLite.app"',
                f'--wait "{repo}/build/MoniLite.zip"',
                f'stapler staple "{repo}/build/MoniLite.app"',
                f'codesign --verify --strict "{repo}/build/MoniLite.app/Contents/PlugIns/WidgetsExtension.appex"',
                f'if [ ! -f "{repo}/build/MoniLite.app/$f" ]',
                f'"{repo}/create-dmg/create-dmg"',
                f'cd "{repo}/build/MoniLite.xcarchive/dSYMs" && zip -r "{repo}/dSYMs.zip" .',
                f'open "{repo}"',
            ):
                self.assertIn(wanted, pipeline)

            for output in (local.stdout, clean.stdout, pipeline):
                self.assertNotIn(str(wrong_pwd), output)

    def test_release_refuses_missing_or_invalid_team_before_version_bump(self):
        real_version = plist(VERSION_PLIST).get("CFBundleVersion")
        blocked_targets = ("release-pipeline test-smc clean next-version archive notarize sign verify "
                           "prepare-dmg prepare-dSYM open")
        with tempfile.TemporaryDirectory(prefix="monilite-release-guard.") as temp:
            tmp = Path(temp)
            shutil.copy2(REPO / "Makefile", tmp / "Makefile")
            temp_info = tmp / "Stats/Supporting Files/Info.plist"
            temp_info.parent.mkdir(parents=True)
            shutil.copy2(VERSION_PLIST, temp_info)
            (tmp / "blocked.mk").write_text(
                f".PHONY: {blocked_targets}\n{blocked_targets}:\n"
                "\t@printf 'BLOCKED release step: %s\\n' '$@' >> '$(CURDIR)/blocked.log'\n\t@exit 97\n"
            )
            for team, expected in (("", "DEVELOPMENT_TEAM is required"), ("BAD", "10-character alphanumeric")):
                with self.subTest(team=team):
                    proc = run(
                        [self.MAKE, "--no-print-directory", "-f", "Makefile", "-f", "blocked.mk",
                         "release", f"DEVELOPMENT_TEAM={team}", f"MAKE={shutil.which('false') or '/usr/bin/false'}"],
                        cwd=tmp, env=self.clean_env(PWD=str(tmp)),
                    )
                    self.assertNotEqual(proc.returncode, 0)
                    self.assertIn(expected, proc.stdout + proc.stderr)
                    self.assertEqual(plist(temp_info).get("CFBundleVersion"), real_version)
                    self.assertFalse((tmp / "blocked.log").exists(), "a release step was executed")
        self.assertEqual(plist(VERSION_PLIST).get("CFBundleVersion"), real_version)

    def test_release_dry_run_keeps_full_signed_pipeline_and_order(self):
        out = self.dry("release", "DEVELOPMENT_TEAM=ABCDE12345").stdout
        self.assertLess(out.index("DEVELOPMENT_TEAM is required"), out.index("Set :CFBundleVersion"))
        for wanted in ("run-smc-tests.py", "xcodebuild", "notarytool submit", "stapler staple",
                       "verify-team-binding.py", "create-dmg", "dSYMs", "osascript", "open "):
            self.assertIn(wanted, out)
        proc = run([self.MAKE, "--no-print-directory", "-j8", "-n", "release-pipeline", "DEVELOPMENT_TEAM=ABCDE12345"],
                   cwd=REPO, env=self.clean_env())
        self.assertEqual(proc.returncode, 0, proc.stderr)
        pipeline = proc.stdout
        self.assertEqual(pipeline.count("run-smc-tests.py"), 1)
        clean_command = f'rm -rf "{REPO}/build"'
        self.assertEqual(pipeline.count(clean_command), 1)
        markers = ("run-smc-tests.py", clean_command, "Set :CFBundleVersion", "xcodebuild",
                   "notarytool submit", "stapler staple", "codesign --verify --strict",
                   "create-dmg", "Zipping dSYMs...", "open ")
        positions = [pipeline.index(marker) for marker in markers]
        self.assertEqual(positions, sorted(positions), pipeline)


class RemoteRemovalStaticTests(unittest.TestCase):
    """Static regressions for removing Remote/System Stats without removing local Net."""

    REMOTE_KEYS = frozenset({
        "Authorization",
        "Deregister",
        "Deregister text",
        "Get notified when a device goes offline or hits a threshold",
        "Hosts",
        "Identificator",
        "It is not recommended to enable remote control unless you know what you are doing.",
        "Live CPU, RAM, disk and network metrics",
        "Login to System Stats to see your devices",
        "Machines",
        "Modules",
        "Monitor HTTP, ICMP and custom endpoints",
        "Monitor and control your Macs from anywhere. Sign in to your System Stats account to see all your devices and hosts in one place.",
        "Monitoring",
        "No hosts yet",
        "No machines yet",
        "Open System Stats",
        "Plan",
        "Sign in",
        "Sign out",
    })
    MINIMUM_WIDTH_KEYS = frozenset({
        "Automatic",
        "Minimum width",
        "Custom minimum width",
        "Compact (48 pt)",
        "Comfortable (64 pt)",
        "Spacious (80 pt)",
        "Wide (96 pt)",
        "Custom",
    })
    REMOTE_SOURCE_PATTERN = re.compile(
        r"SystemStats|RemoteType|RemoteAuth|openSystemStats|remoteLoginSuccess|"
        r"remoteState|remoteAuthenticated|TokenResponse|DeviceResponse|remote_id|"
        r"access_token|refresh_token|device_code|user_code|verification_uri|"
        r"deregister|func\s+remote\s*\(|\.remote\b|\bimport\s+Remote\b|"
        r"\bRemote\s*\(|\bMQTT\b|\bOAuth\b|\bWebSocket\b|"
        r"system-stats\.com|\bSystem\s+Stats\b",
        re.IGNORECASE,
    )
    REMOTE_DOC_PATTERN = re.compile(
        r"\bremote\b|\bremotely\b|\bSystem\s+Stats\b|system-stats\.com|"
        r"\bMQTT\b|\bOAuth\b|\bWebSocket\b|access_token|refresh_token|"
        r"device_code|user_code|verification_uri|deregister",
        re.IGNORECASE,
    )
    LOCALIZABLE_KEY_PATTERN = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*=')

    def production_text_files(self):
        suffixes = {".swift", ".plist", ".json", ".entitlements"}
        skip_parts = {"build", ".build", "DerivedData", "Pods", "xcloc", "xcarchive"}
        for root_name in ("Stats", "Kit", "Modules", "Widgets", "SMC", "LaunchAtLogin"):
            root = REPO / root_name
            if not root.is_dir():
                continue
            for path in sorted(root.rglob("*")):
                if not path.is_file() or path.suffix not in suffixes:
                    continue
                parts = path.relative_to(REPO).parts
                if any(part in skip_parts or part.endswith(".lproj") for part in parts):
                    continue
                yield path

    def read_remote_frameworks(self, path):
        match = re.search(r"^FRAMEWORKS\s*=\s*\((.*)\)\s*$", path.read_text(), re.MULTILINE)
        self.assertIsNotNone(match, f"FRAMEWORKS declaration not found in {path}")
        frameworks = match.group(1)
        self.assertNotIn('"Remote"', frameworks, path)
        self.assertIn('"Net"', frameworks, path)

    def test_app_delegate_and_sources_have_no_remote_implementation(self):
        delegate = (REPO / "Stats/AppDelegate.swift").read_text()
        self.assertIn("import Net", delegate)
        self.assertIn("Network()", delegate)
        for forbidden in ("import Remote", "Remote()", "SystemStats"):
            self.assertNotIn(forbidden, delegate)

        network = (REPO / "Modules/Net/main.swift").read_text()
        self.assertIn("public class Network: Module", network)

        for removed in ("Modules/Remote", "Kit/plugins/SystemStats.swift", "Kit/scripts/install.sh"):
            self.assertFalse((REPO / removed).exists(), f"removed Remote path still exists: {removed}")

        for path in self.production_text_files():
            try:
                source = path.read_text()
            except UnicodeDecodeError:
                continue
            match = self.REMOTE_SOURCE_PATTERN.search(source)
            self.assertIsNone(
                match,
                f"{path.relative_to(REPO)} still contains Remote/System Stats marker {match.group(0) if match else ''!r}",
            )

    def test_project_scripts_and_docs_remove_remote_and_keep_network_and_layout(self):
        project = (REPO / "Stats.xcodeproj/project.pbxproj").read_text()
        for forbidden in ("Remote.framework", 'PBXNativeTarget "Remote"', "Modules/Remote", "SystemStats.swift"):
            self.assertNotIn(forbidden, project)
        self.assertIsNone(re.search(r"(?<![A-Za-z])install\.sh\b", project))
        for required in (
            "Net.framework",
            'PBXNativeTarget "Net"',
            "Modules/Net/Info.plist",
            "/* CombinedLayout.swift in Sources */",
            "/* Tests/CombinedLayout.swift in Sources */",
        ):
            self.assertIn(required, project)
        self.assertTrue((REPO / "Kit/CombinedLayout.swift").is_file())
        self.assertTrue((REPO / "Tests/CombinedLayout.swift").is_file())
        self.assertIn("case combined = 10", (REPO / "Kit/constants.swift").read_text())

        self.read_remote_frameworks(SCRIPTS / "local_package.py")
        self.read_remote_frameworks(Path(__file__).resolve())

        uninstall = (SCRIPTS / "uninstall.sh").read_text()
        for forbidden in (".remote", "System Stats", "delete-generic-password"):
            self.assertNotIn(forbidden, uninstall)

        for relative in ("README.md", "README.en.md", "Makefile", ".swiftlint.yml"):
            match = self.REMOTE_DOC_PATTERN.search((REPO / relative).read_text())
            self.assertIsNone(
                match,
                f"{relative} still contains Remote/System Stats marker {match.group(0) if match else ''!r}",
            )

    def test_localizations_remove_remote_keys_and_include_width_fallbacks(self):
        localization_dir = REPO / "Stats/Supporting Files"
        files = sorted(localization_dir.glob("*.lproj/Localizable.strings"))
        self.assertEqual(len(files), 41)

        for path in files:
            lines = path.read_text().splitlines()
            keys = {m.group(1) for line in lines if (m := self.LOCALIZABLE_KEY_PATTERN.match(line))}
            self.assertFalse(any(line.strip() == "// System Stats" for line in lines), path)
            self.assertEqual(keys & self.REMOTE_KEYS, set(), f"Remote keys remain in {path}")
            self.assertTrue(self.MINIMUM_WIDTH_KEYS <= keys, f"Missing minimum-width keys in {path}")
            self.assertIn("Control", keys, f"Sensors control label was removed from {path}")

        zh_hans = (localization_dir / "zh-Hans.lproj/Localizable.strings").read_text()
        zh_hant = (localization_dir / "zh-Hant.lproj/Localizable.strings").read_text()
        for line in (
            '"Minimum width" = "最小宽度";',
            '"Custom minimum width" = "自定义最小宽度";',
            '"Compact (48 pt)" = "紧凑 (48 pt)";',
            '"Comfortable (64 pt)" = "舒适 (64 pt)";',
            '"Spacious (80 pt)" = "宽松 (80 pt)";',
            '"Wide (96 pt)" = "宽 (96 pt)";',
            '"Custom" = "自定义";',
        ):
            self.assertIn(line, zh_hans)
        for line in (
            '"Minimum width" = "最小寬度";',
            '"Custom minimum width" = "自訂最小寬度";',
            '"Compact (48 pt)" = "緊湊 (48 pt)";',
            '"Comfortable (64 pt)" = "舒適 (64 pt)";',
            '"Spacious (80 pt)" = "寬鬆 (80 pt)";',
            '"Wide (96 pt)" = "寬 (96 pt)";',
            '"Custom" = "自訂";',
        ):
            self.assertIn(line, zh_hant)


if __name__ == "__main__":
    unittest.main(verbosity=2)
