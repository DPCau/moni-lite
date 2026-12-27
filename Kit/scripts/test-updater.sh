#!/usr/bin/env bash
#
# Run the updater unit tests as an isolated SwiftPM/XCTest package and, when an
# archive is supplied, exercise the production UpdatePackageVerifier against a
# copy of that archive. The archive is copied into a temporary sandbox; the
# original app, user preferences, and network are never used.
#

set -euo pipefail

usage() {
    cat <<'EOF'
Usage: Kit/scripts/test-updater.sh [options]

Options:
  --archive PATH           Local MoniLite.zip to verify with the production package verifier
  --expected-version VER   Expected CFBundleShortVersionString for --archive
                           (defaults to the version inside the archive)
  --typecheck-only          Local CLT fallback: typecheck the core, do not run XCTest
  -h, --help               Show this help

Without --archive, the script runs the offline updater XCTest suite. With
--archive, it also runs PackagedUpdateTests against an isolated copy of the
archive and requires both arm64+x86_64, an ad-hoc signature, the correct
version, and rejection of a wrong expected version.
EOF
}

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
archive_input=""
expected_version_input=""
typecheck_only=0

while (($# > 0)); do
    case "$1" in
        --archive)
            if [[ $# -lt 2 ]]; then
                echo "ERROR: --archive requires a path" >&2
                exit 2
            fi
            archive_input="$2"
            shift 2
            ;;
        --expected-version)
            if [[ $# -lt 2 ]]; then
                echo "ERROR: --expected-version requires a value" >&2
                exit 2
            fi
            expected_version_input="$2"
            shift 2
            ;;
        --typecheck-only)
            typecheck_only=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "ERROR: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
done

if [[ -n "$expected_version_input" && -z "$archive_input" ]]; then
    echo "ERROR: --expected-version requires --archive" >&2
    exit 2
fi

if [[ -n "$archive_input" ]]; then
    if [[ ! -f "$archive_input" || ! -s "$archive_input" ]]; then
        echo "ERROR: archive does not exist or is empty: $archive_input" >&2
        exit 1
    fi
    archive_input="$(cd "$(dirname "$archive_input")" && pwd)/$(basename "$archive_input")"
fi

if (( typecheck_only )); then
    sandbox_prefix="monilite-updater-typecheck"
else
    sandbox_prefix="monilite-updater-xctest"
fi
tmp_base="${TMPDIR:-/tmp}"
tmp_base="${tmp_base%/}"
sandbox="$(mktemp -d "${tmp_base}/${sandbox_prefix}.XXXXXX")"
cleanup() {
    # Never recurse into a filesystem mounted by the toolchain.
    /bin/rm -rfx "$sandbox"
}
trap cleanup EXIT

package_root="$sandbox/package"
source_root="$package_root/Sources/MoniLite"
test_root="$package_root/Tests"
mkdir -p \
    "$source_root" \
    "$test_root" \
    "$sandbox/security" \
    "$sandbox/tmp" \
    "$sandbox/cache" \
    "$sandbox/config" \
    "$sandbox/data" \
    "$sandbox/module-cache" \
    "$sandbox/packaged-tests"

if [[ ! -f "$repo_root/Stats/Updater/AppBundleVerifier.swift" ]]; then
    echo "ERROR: not a Moni Lite checkout: Stats/Updater/AppBundleVerifier.swift is missing" >&2
    exit 1
fi

shopt -s nullglob
updater_sources=("$repo_root"/Stats/Updater/*.swift)
copied_sources=()
for source_file in "${updater_sources[@]}"; do
    file_name="$(basename "$source_file")"
    if [[ "$file_name" == "AppUpdaterView.swift" ]]; then
        continue
    fi
    cp "$source_file" "$source_root/$file_name"
    copied_sources+=("$file_name")
done
if (( ${#copied_sources[@]} == 0 )); then
    echo "ERROR: no updater sources found under Stats/Updater" >&2
    exit 1
fi

if [[ ! -f "$repo_root/Tests/AppUpdater.swift" ]]; then
    echo "ERROR: Tests/AppUpdater.swift is missing" >&2
    exit 1
fi
cp "$repo_root/Tests/AppUpdater.swift" "$test_root/AppUpdater.swift"
copied_tests=("AppUpdater.swift")

for test_file in \
    "$repo_root"/Tests/Update*Tests.swift \
    "$repo_root"/Tests/PackagedUpdateTests.swift
do
    if [[ ! -f "$test_file" ]]; then
        continue
    fi
    file_name="$(basename "$test_file")"
    cp "$test_file" "$test_root/$file_name"
    copied_tests+=("$file_name")
done

if [[ -n "$archive_input" && ! -f "$repo_root/Tests/PackagedUpdateTests.swift" ]]; then
    echo "ERROR: Tests/PackagedUpdateTests.swift is required when --archive is supplied" >&2
    exit 1
fi

cat > "$package_root/Package.swift" <<'EOF'
// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MoniLiteUpdaterTests",
    platforms: [
        .macOS(.v12)
    ],
    targets: [
        .target(
            name: "MoniLite",
            path: "Sources/MoniLite"
        ),
        .testTarget(
            name: "MoniLiteTests",
            dependencies: ["MoniLite"],
            path: "Tests"
        )
    ]
)
EOF

# Do not redirect the account home: Xcode may mount its read-only Metal
# toolchain below ~/Library/Developer. Isolate the SwiftPM paths instead.
run_environment=(
    "TMPDIR=$sandbox/tmp"
    "XDG_CACHE_HOME=$sandbox/cache"
    "XDG_CONFIG_HOME=$sandbox/config"
    "XDG_DATA_HOME=$sandbox/data"
    "CLANG_MODULE_CACHE_PATH=$sandbox/module-cache"
    "SWIFT_MODULECACHE_PATH=$sandbox/module-cache"
    "SWIFTPM_MODULECACHE_OVERRIDE=$sandbox/module-cache"
    "GIT_CONFIG_NOSYSTEM=1"
    "GIT_CONFIG_GLOBAL=/dev/null"
    "GIT_TERMINAL_PROMPT=0"
)

sandbox_archive=""
resolved_version=""
if [[ -n "$archive_input" ]]; then
    sandbox_archive="$sandbox/MoniLite.zip"
    cp "$archive_input" "$sandbox_archive"
    chmod a-w "$sandbox_archive"

    if [[ -n "$expected_version_input" ]]; then
        resolved_version="$expected_version_input"
    else
        mkdir -p "$sandbox/version-probe"
        if ! unzip -p "$sandbox_archive" "MoniLite.app/Contents/Info.plist" \
            > "$sandbox/version-probe/Info.plist" 2>/dev/null; then
            echo "ERROR: could not read MoniLite.app/Contents/Info.plist from $archive_input" >&2
            exit 1
        fi
        resolved_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$sandbox/version-probe/Info.plist")"
        if [[ -z "$resolved_version" ]]; then
            echo "ERROR: archive has an empty CFBundleShortVersionString" >&2
            exit 1
        fi
    fi

    run_environment+=(
        "MONILITE_UPDATE_ARCHIVE=$sandbox_archive"
        "MONILITE_EXPECTED_VERSION=$resolved_version"
        "MONILITE_UPDATE_TEST_ROOT=$sandbox/packaged-tests"
        "MONILITE_REQUIRE_PACKAGE_TESTS=1"
    )
fi

echo "==> Generated isolated SwiftPM package: $package_root"
echo "    swift-tools-version: 5.9; platform: macOS 12; module: MoniLite"
echo "    sources (${#copied_sources[@]}, AppUpdaterView.swift excluded): ${copied_sources[*]}"
echo "    tests (${#copied_tests[@]}): ${copied_tests[*]}"
if [[ -n "$sandbox_archive" ]]; then
    echo "    archive copy: $sandbox_archive"
    echo "    expected version: $resolved_version"
fi

cd "$package_root"

if (( typecheck_only )); then
    echo "WARNING: --typecheck-only selected; SwiftPM/XCTest will NOT run." >&2
    sdk_path="$(xcrun --show-sdk-path)"
    host_arch="$(uname -m)"
    if [[ "$host_arch" != "arm64" && "$host_arch" != "x86_64" ]]; then
        echo "ERROR: unsupported host architecture for core typecheck: $host_arch" >&2
        exit 1
    fi
    # Some CLT upgrades leave two identical SwiftBridging module definitions.
    # Hide only that redundant map for this typecheck; never modify the toolchain.
    clt_swift="/Library/Developer/CommandLineTools/usr/include/swift"
    core_sources=("$source_root"/*.swift)
    if [[ "$(xcrun --find swiftc)" == /Library/Developer/CommandLineTools/* \
          && -f "$clt_swift/module.modulemap" && -f "$clt_swift/bridging.modulemap" ]] \
       && grep -q '^module SwiftBridging {' "$clt_swift/module.modulemap" \
       && cmp -s <(sed '/^\/\//d' "$clt_swift/module.modulemap") <(sed '/^\/\//d' "$clt_swift/bridging.modulemap"); then
        touch "$sandbox/empty.modulemap"
        cat > "$sandbox/overlay.yaml" <<EOF
{"version":0,"overlay-relative":true,"roots":[{"type":"file","name":"$clt_swift/module.modulemap","external-contents":"empty.modulemap"}]}
EOF
        core_sources+=(-vfsoverlay "$sandbox/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$sandbox/overlay.yaml")
    fi
    env "${run_environment[@]}" xcrun swiftc \
        -swift-version 5 \
        -module-name MoniLite \
        -target "${host_arch}-apple-macos12.0" \
        -sdk "$sdk_path" \
        -typecheck \
        "${core_sources[@]}"
    echo "Core swiftc typecheck passed; XCTest NOT RUN." >&2
    exit 0
fi

if ! xcrun --find xctest >/dev/null 2>&1; then
    echo "ERROR: native XCTest is unavailable in the selected developer toolchain." >&2
    echo "Select a full Xcode installation for the XCTest gate; for a local core-only check use --typecheck-only." >&2
    exit 1
fi

echo "==> Running native XCTest via SwiftPM: swift test"
env "${run_environment[@]}" swift test \
    --package-path "$package_root" \
    --scratch-path "$sandbox/swift-build" \
    --cache-path "$sandbox/cache" \
    --config-path "$sandbox/config" \
    --security-path "$sandbox/security"

if [[ -n "$sandbox_archive" ]]; then
    echo "==> Production package verifier XCTest passed for $resolved_version"
fi
