#!/bin/bash
set -eu

BUNDLE_ID="com.dpcau.monilite"
KEYCHAIN_SERVICE="${BUNDLE_ID}.remote"
AUTH_HOST="https://oauth.system-stats.com"
API_HOST="https://api.system-stats.com"
APP_HOST="https://app.system-stats.com"
CLIENT_ID="stats"
AGENT_LABEL="com.dpcau.monilite"
UID_NUM="$(id -u)"

ENABLE_CONTROL="false"
REAUTH=0
APP=""
CUSTOM_APP=0

usage() {
    echo "Usage: install.sh [options]"
    echo ""
    echo "Installs a locally built MoniLite.app, enables the Remote module,"
    echo "authorizes the machine against the System Stats account and registers a launchd agent."
    echo ""
    echo "Moni Lite has no published download yet. Build MoniLite.app with Xcode"
    echo "first and pass the resulting bundle with --app PATH when it is not"
    echo "installed in /Applications, ~/Applications or ./build."
    echo ""
    echo "Options:"
    echo "  -a, --app PATH       Path to a locally built MoniLite.app"
    echo "                       (default: /Applications/MoniLite.app, ~/Applications/MoniLite.app or ./build/MoniLite.app)"
    echo "  -c, --control        Allow remote control commands"
    echo "  -r, --reauth         Force a fresh login even if tokens already exist"
    echo "  -h, --help           Show this help"
}

while [[ "$#" -gt 0 ]]; do case "$1" in
  -a|--app)
    if [[ "$#" -lt 2 || -z "$2" || "$2" == -* ]]; then
        echo "Missing app path for $1"
        exit 1
    fi
    APP="$2"; CUSTOM_APP=1; shift;;
  -c|--control) ENABLE_CONTROL="true";;
  -r|--reauth) REAUTH=1;;
  -h|--help) usage; exit 0;;
  *) echo "Unknown parameter passed: $1"; exit 1;;
esac; shift; done

json() {
    local VALUE
    VALUE="$(/usr/bin/plutil -extract "$2" raw -expect "${3:-string}" -o - "$1" 2>/dev/null)" || return 0
    printf '%s' "$VALUE"
}

validate_moni_bundle() {
    local bundle="$1"
    local label="$2"
    local plist="$bundle/Contents/Info.plist"
    local executable="$bundle/Contents/MacOS/MoniLite"
    local bundle_id
    local bundle_executable

    if [[ -L "$bundle" || ! -d "$bundle" ]]; then
        echo "Refusing $label: $bundle is not a real directory" >&2
        return 1
    fi
    if [[ -L "$bundle/Contents" || ! -d "$bundle/Contents" || -L "$bundle/Contents/MacOS" || ! -d "$bundle/Contents/MacOS" ]]; then
        echo "Refusing $label: invalid bundle layout at $bundle" >&2
        return 1
    fi
    if [[ -L "$plist" || ! -f "$plist" || ! -r "$plist" ]]; then
        echo "Refusing $label: readable Info.plist not found at $plist" >&2
        return 1
    fi

    bundle_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw -expect string -o - "$plist" 2>/dev/null || true)"
    if [[ "$bundle_id" != "$BUNDLE_ID" ]]; then
        echo "Refusing $label: CFBundleIdentifier must be $BUNDLE_ID" >&2
        return 1
    fi

    bundle_executable="$(/usr/bin/plutil -extract CFBundleExecutable raw -expect string -o - "$plist" 2>/dev/null || true)"
    if [[ "$bundle_executable" != "MoniLite" ]]; then
        echo "Refusing $label: CFBundleExecutable must be MoniLite" >&2
        return 1
    fi

    if [[ -L "$executable" || ! -f "$executable" || ! -x "$executable" ]]; then
        echo "Refusing $label: real executable not found at $executable" >&2
        return 1
    fi
}

if [[ "$(uname)" != "Darwin" ]]; then
    echo "This script runs on macOS only"
    exit 1
fi

if [[ "$UID_NUM" -eq 0 ]]; then
    echo "Run this script as the user who will run Moni Lite, without sudo."
    exit 1
fi

if [[ "$CUSTOM_APP" -eq 0 ]]; then
    for CANDIDATE in "/Applications/MoniLite.app" "$HOME/Applications/MoniLite.app" "$PWD/build/MoniLite.app"; do
        if [[ -e "$CANDIDATE" || -L "$CANDIDATE" ]]; then
            APP="$CANDIDATE"
            break
        fi
    done
fi

if [[ -z "$APP" ]]; then
    echo "MoniLite.app was not found. Build it locally with Xcode first,"
    echo "then pass the app bundle path with --app PATH."
    exit 1
fi
if [[ "$APP" != /* ]]; then
    APP="$PWD/$APP"
fi
APP_DIR="$(cd -P "$(dirname "$APP")" 2>/dev/null && pwd -P)" || {
    echo "MoniLite.app was not found at $APP" >&2
    exit 1
}
APP="$APP_DIR/$(basename "$APP")"
validate_moni_bundle "$APP" "input app" || exit 1

SYS_TARGET="/Applications/MoniLite.app"
USER_TARGET="$HOME/Applications/MoniLite.app"
SYS_TARGET_EXISTS=0
USER_TARGET_EXISTS=0

if [[ -L "$SYS_TARGET" ]]; then
    echo "Refusing existing target: $SYS_TARGET is a symbolic link" >&2
    exit 1
fi
if [[ -e "$SYS_TARGET" ]]; then
    validate_moni_bundle "$SYS_TARGET" "existing installation" || exit 1
    SYS_TARGET_EXISTS=1
fi

if [[ -L "$USER_TARGET" ]]; then
    echo "Refusing existing target: $USER_TARGET is a symbolic link" >&2
    exit 1
fi
if [[ -e "$USER_TARGET" ]]; then
    validate_moni_bundle "$USER_TARGET" "existing installation" || exit 1
    USER_TARGET_EXISTS=1
fi

ALREADY_INSTALLED=0
if [[ "$SYS_TARGET_EXISTS" -eq 1 && "$APP" -ef "$SYS_TARGET" ]]; then
    APP="$SYS_TARGET"
    ALREADY_INSTALLED=1
fi
if [[ "$USER_TARGET_EXISTS" -eq 1 && "$APP" -ef "$USER_TARGET" ]]; then
    APP="$USER_TARGET"
    ALREADY_INSTALLED=1
fi

TMP="$(/usr/bin/mktemp -d)"
WORK_DIR=""
BACKUP_MOVED=0
PRESERVE_WORK_DIR=0
REQUIRES_SUDO=0
cleanup() {
    rm -rf "$TMP" || true
    if [[ -n "$WORK_DIR" && -d "$WORK_DIR" ]]; then
        if [[ "$PRESERVE_WORK_DIR" -eq 0 && "$BACKUP_MOVED" -eq 0 ]]; then
            if [[ "$REQUIRES_SUDO" -eq 1 ]]; then
                sudo rm -rf "$WORK_DIR" || true
            else
                rm -rf "$WORK_DIR" || true
            fi
        else
            echo "Previous installation preserved at $WORK_DIR" >&2
        fi
    fi
}
trap 'INSTALL_EXIT_STATUS=$?; cleanup; exit "$INSTALL_EXIT_STATUS"' EXIT

# Prefer a writable existing installation, then a writable /Applications, then
# the user's ~/Applications directory. Updating a root-owned /Applications copy
# is the only path that requests elevation, after all bundle checks above.
if [[ "$ALREADY_INSTALLED" -eq 0 ]]; then
    if [[ "$SYS_TARGET_EXISTS" -eq 1 && -w "/Applications" ]]; then
        DEST="/Applications"
    elif [[ "$USER_TARGET_EXISTS" -eq 1 ]]; then
        DEST="$HOME/Applications"
    elif [[ "$SYS_TARGET_EXISTS" -eq 1 ]]; then
        DEST="/Applications"
    elif [[ -d "/Applications" && -w "/Applications" ]]; then
        DEST="/Applications"
    else
        DEST="$HOME/Applications"
    fi
    TARGET="$DEST/MoniLite.app"
    TARGET_EXISTS=0
    if [[ "$DEST" == "/Applications" && "$SYS_TARGET_EXISTS" -eq 1 ]]; then
        TARGET_EXISTS=1
    elif [[ "$DEST" == "$HOME/Applications" && "$USER_TARGET_EXISTS" -eq 1 ]]; then
        TARGET_EXISTS=1
    fi

    if [[ "$DEST" == "/Applications" && ! -w "/Applications" ]]; then
        REQUIRES_SUDO=1
    elif [[ "$DEST" != "/Applications" && -e "$DEST" && ! -w "$DEST" ]]; then
        echo "Cannot write to $DEST" >&2
        exit 1
    fi

    run_install() {
        if [[ "$REQUIRES_SUDO" -eq 1 ]]; then
            sudo "$@"
        else
            "$@"
        fi
    }

    echo "Installing MoniLite.app from $APP to $TARGET..."
    run_install /bin/mkdir -p "$DEST"
    WORK_DIR="$(run_install /usr/bin/mktemp -d "$DEST/.MoniLite-install.XXXXXX")"
    if [[ -z "$WORK_DIR" || -L "$WORK_DIR" || ! -d "$WORK_DIR" ]]; then
        echo "Could not create a private staging directory in $DEST" >&2
        exit 1
    fi
    if [[ "$REQUIRES_SUDO" -eq 1 ]]; then
        run_install /usr/sbin/chown "$UID_NUM:$(id -g)" "$WORK_DIR"
    fi

    STAGE_APP="$WORK_DIR/MoniLite.app"
    BACKUP_APP="$WORK_DIR/previous.app"
    if ! /usr/bin/ditto "$APP" "$STAGE_APP"; then
        echo "Could not copy MoniLite.app to $DEST" >&2
        exit 1
    fi
    validate_moni_bundle "$STAGE_APP" "staged app" || exit 1

    if [[ "$TARGET_EXISTS" -eq 1 ]]; then
        if ! run_install /bin/mv "$TARGET" "$BACKUP_APP"; then
            echo "Could not move the existing MoniLite.app aside" >&2
            exit 1
        fi
        BACKUP_MOVED=1
    fi

    if ! run_install /bin/mv "$STAGE_APP" "$TARGET"; then
        if [[ "$BACKUP_MOVED" -eq 1 ]]; then
            if [[ ! -e "$TARGET" && ! -L "$TARGET" ]] && run_install /bin/mv "$BACKUP_APP" "$TARGET"; then
                BACKUP_MOVED=0
                echo "Replacement failed; restored the previous MoniLite.app" >&2
            else
                PRESERVE_WORK_DIR=1
                echo "Replacement failed and rollback did not complete; previous bundle preserved at $BACKUP_APP" >&2
            fi
        else
            echo "Could not install MoniLite.app into $DEST" >&2
        fi
        exit 1
    fi
    BACKUP_MOVED=0
    APP="$TARGET"
    echo "Installed Moni Lite to $APP"
else
    echo "MoniLite.app is already installed at $APP"
fi

BIN="$APP/Contents/MacOS/MoniLite"
if [[ ! -x "$BIN" ]]; then
    echo "Moni Lite executable not found at $BIN"
    exit 1
fi

KEYCHAIN="$(security default-keychain -d user | sed 's/^[[:space:]]*"//; s/"[[:space:]]*$//')"
if [[ -z "$KEYCHAIN" ]]; then
    echo "No default user keychain found. Create a login keychain before running this script."
    exit 1
fi

unlock_keychain() {
    echo "Unlock the keychain to allow Moni Lite authorization to be saved."
    if ( : </dev/tty ) 2>/dev/null; then
        if security unlock-keychain "$KEYCHAIN" </dev/tty; then
            return 0
        fi
    fi
    echo "Run security unlock-keychain in this session, then run the installer again. Over SSH, use ssh -t for the password prompt."
    return 1
}

check_keychain() {
    local ACCOUNT="install_probe_$(uuidgen)"
    local VALUE
    security add-generic-password -s "$KEYCHAIN_SERVICE" -a "$ACCOUNT" -w probe \
        -T "$BIN" -T /usr/bin/security "$KEYCHAIN" >/dev/null 2>&1 || return 1
    VALUE="$(security find-generic-password -s "$KEYCHAIN_SERVICE" -a "$ACCOUNT" -w "$KEYCHAIN" 2>/dev/null || true)"
    security delete-generic-password -s "$KEYCHAIN_SERVICE" -a "$ACCOUNT" "$KEYCHAIN" >/dev/null 2>&1 || return 1
    [[ "$VALUE" == "probe" ]]
}

if ! check_keychain; then
    unlock_keychain
    if ! check_keychain; then
        echo "Cannot read and write authorization in the keychain. No login code was requested."
        exit 1
    fi
fi

HAS_GUI=0
if launchctl print "gui/$UID_NUM" >/dev/null 2>&1; then
    HAS_GUI=1
    launchctl bootout "gui/$UID_NUM/$AGENT_LABEL" 2>/dev/null || true
else
    echo "No active GUI session. Moni Lite needs a logged-in user session and will start at the next login."
fi

if pgrep -u "$UID_NUM" -x MoniLite >/dev/null 2>&1; then
    echo "Stopping running Moni Lite..."
    pkill -u "$UID_NUM" -x MoniLite || true
    for (( ATTEMPT=0; ATTEMPT<10; ATTEMPT++ )); do
        if ! pgrep -u "$UID_NUM" -x MoniLite >/dev/null 2>&1; then
            break
        fi
        sleep 1
    done
    if pgrep -u "$UID_NUM" -x MoniLite >/dev/null 2>&1; then
        echo "Moni Lite is still running. Quit it before running this script again."
        exit 1
    fi
fi

DEVICE_ID="$(/usr/bin/defaults read "$BUNDLE_ID" remote_id 2>/dev/null || true)"
if [[ -z "$DEVICE_ID" ]]; then
    DEVICE_ID="$(/usr/bin/defaults read "$BUNDLE_ID" telemetry_id 2>/dev/null || true)"
fi
if [[ ! "$DEVICE_ID" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$ ]]; then
    DEVICE_ID="$(uuidgen)"
    REAUTH=1
fi
CANONICAL_ID="$(printf '%s' "$DEVICE_ID" | tr 'a-f' 'A-F')"
if [[ "$DEVICE_ID" != "$CANONICAL_ID" ]]; then
    echo "Normalizing the device ID. A fresh login is required."
    DEVICE_ID="$CANONICAL_ID"
    REAUTH=1
fi

ACCESS_TOKEN=""
REFRESH_TOKEN=""

EXISTING_TOKEN="$(security find-generic-password -s "$KEYCHAIN_SERVICE" -a access_token -w "$KEYCHAIN" 2>/dev/null || true)"
EXISTING_REFRESH_TOKEN="$(security find-generic-password -s "$KEYCHAIN_SERVICE" -a refresh_token -w "$KEYCHAIN" 2>/dev/null || true)"
if [[ -n "$EXISTING_TOKEN" && -n "$EXISTING_REFRESH_TOKEN" && "$REAUTH" -eq 0 ]]; then
    echo "Found existing authorization, skipping login."
    ACCESS_TOKEN="$EXISTING_TOKEN"
    REFRESH_TOKEN="$EXISTING_REFRESH_TOKEN"
else
    echo "Requesting a device authorization code..."
    /usr/bin/curl -fsS --connect-timeout 10 --max-time 30 -X POST "$AUTH_HOST/device" \
        -H "Content-Type: application/x-www-form-urlencoded" \
        --data-urlencode "client_id=$CLIENT_ID" \
        --data-urlencode "device_id=$DEVICE_ID" \
        -o "$TMP/device.json"
    DEVICE_CODE="$(json "$TMP/device.json" device_code)"
    USER_CODE="$(json "$TMP/device.json" user_code)"
    VERIFY_URL="$(json "$TMP/device.json" verification_uri_complete)"
    INTERVAL="$(json "$TMP/device.json" interval integer)"
    EXPIRES_IN="$(json "$TMP/device.json" expires_in integer)"
    if [[ -z "$DEVICE_CODE" || -z "$VERIFY_URL" ]]; then
        echo "Device registration returned an invalid authorization code or URL."
        exit 1
    fi
    case "$INTERVAL" in ''|0|*[!0-9]*) INTERVAL=5;; esac
    case "$EXPIRES_IN" in ''|0|*[!0-9]*) EXPIRES_IN=300;; esac

    echo ""
    echo "Open this URL on any device and sign in to your System Stats account:"
    echo ""
    echo "    $VERIFY_URL"
    echo ""
    echo "    Code: $USER_CODE"
    echo ""
    echo "Waiting for authorization ($EXPIRES_IN seconds)..."

    DEADLINE=$(( $(date +%s) + EXPIRES_IN ))
    while [[ "$(date +%s)" -lt "$DEADLINE" && -z "$ACCESS_TOKEN" ]]; do
        if [[ $(( $(date +%s) + INTERVAL )) -ge "$DEADLINE" ]]; then
            break
        fi
        sleep "$INTERVAL"
        HTTP_CODE="$(/usr/bin/curl -sS --connect-timeout 10 --max-time 30 -o "$TMP/token.json" -w '%{http_code}' -X POST "$AUTH_HOST/token" \
            -H "Content-Type: application/x-www-form-urlencoded" \
            --data-urlencode "client_id=$CLIENT_ID" \
            --data-urlencode "device_code=$DEVICE_CODE" \
            --data-urlencode "grant_type=urn:ietf:params:oauth:grant-type:device_code" || true)"
        if [[ "$HTTP_CODE" == "200" ]]; then
            ACCESS_TOKEN="$(json "$TMP/token.json" access_token)"
            REFRESH_TOKEN="$(json "$TMP/token.json" refresh_token)"
            if [[ -z "$ACCESS_TOKEN" || -z "$REFRESH_TOKEN" ]]; then
                echo "Authorization returned incomplete credentials. Existing tokens were not changed."
                exit 1
            fi
        elif [[ "$HTTP_CODE" == "400" ]]; then
            ERROR="$(json "$TMP/token.json" error)"
            if [[ "$ERROR" == "BAD_REQUEST" || -z "$ERROR" ]]; then
                ERROR="$(json "$TMP/token.json" message)"
            fi
            case "$ERROR" in
                authorization_pending) ;;
                slow_down) INTERVAL=$(( INTERVAL + 5 )) ;;
                *) echo "Authorization failed: ${ERROR:-unknown error}. Re-run the script to try again."; exit 1 ;;
            esac
        elif [[ "$HTTP_CODE" == "000" || "$HTTP_CODE" == 5?? || "$HTTP_CODE" == "429" ]]; then
            if [[ "$HTTP_CODE" == "429" ]]; then
                INTERVAL=$(( INTERVAL + 5 ))
            fi
            echo "Token polling returned HTTP $HTTP_CODE, retrying..."
        else
            echo "Authorization failed with HTTP $HTTP_CODE. Re-run the script to try again."
            exit 1
        fi
    done
    if [[ -z "$ACCESS_TOKEN" ]]; then
        echo "Authorization timed out. Re-run the script to get a new code."
        exit 1
    fi
    echo "Authorized successfully."

    echo "Storing tokens in the keychain..."
    for ACCOUNT in refresh_token access_token; do
        TOKEN="$REFRESH_TOKEN"
        if [[ "$ACCOUNT" == "access_token" ]]; then
            TOKEN="$ACCESS_TOKEN"
        fi
        if ! security add-generic-password -U -s "$KEYCHAIN_SERVICE" -a "$ACCOUNT" -w "$TOKEN" \
            -T "$BIN" -T /usr/bin/security "$KEYCHAIN"; then
            unlock_keychain
            security add-generic-password -U -s "$KEYCHAIN_SERVICE" -a "$ACCOUNT" -w "$TOKEN" \
                -T "$BIN" -T /usr/bin/security "$KEYCHAIN"
        fi
        if [[ "$(security find-generic-password -s "$KEYCHAIN_SERVICE" -a "$ACCOUNT" -w "$KEYCHAIN")" != "$TOKEN" ]]; then
            echo "Token verification failed for $ACCOUNT"
            exit 1
        fi
    done
fi

# Prevent the app's legacy migration from replacing the keychain credentials.
/usr/bin/defaults write "$BUNDLE_ID" remote_tokens_migrated_to_keychain -bool true
/usr/bin/defaults delete "$BUNDLE_ID" access_token >/dev/null 2>&1 || true
/usr/bin/defaults delete "$BUNDLE_ID" refresh_token >/dev/null 2>&1 || true
/usr/bin/defaults write "$BUNDLE_ID" remote_id -string "$DEVICE_ID"
/usr/bin/defaults write "$BUNDLE_ID" setupProcess -bool true
/usr/bin/defaults write "$BUNDLE_ID" Remote_state -bool true
/usr/bin/defaults write "$BUNDLE_ID" remote_monitoring -bool true
/usr/bin/defaults write "$BUNDLE_ID" remote_control -bool "$ENABLE_CONTROL"
echo "Configured the Remote module (device: $DEVICE_ID)"

PLIST="$HOME/Library/LaunchAgents/$AGENT_LABEL.plist"
/bin/mkdir -p "$(dirname "$PLIST")"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$AGENT_LABEL</string>
	<key>ProgramArguments</key>
	<array/>
	<key>RunAtLoad</key>
	<true/>
	<key>KeepAlive</key>
	<true/>
	<key>ThrottleInterval</key>
	<integer>15</integer>
	<key>ProcessType</key>
	<string>Interactive</string>
</dict>
</plist>
EOF
/usr/bin/plutil -insert ProgramArguments.0 -string "$BIN" "$PLIST"
/usr/bin/plutil -lint "$PLIST" >/dev/null
echo "Installed the launchd agent."

if [[ "$HAS_GUI" -eq 1 ]]; then
    if ! launchctl bootstrap "gui/$UID_NUM" "$PLIST" 2>/dev/null; then
        open "$APP" || echo "Failed to launch Moni Lite"
    fi
    sleep 5
fi

VERSION_STR="$(json "$APP/Contents/Info.plist" CFBundleShortVersionString)"
FOUND=0
ONLINE=0
STATUS_CHECKED=0
DEADLINE=$(( $(date +%s) + 90 ))
while [[ "$HAS_GUI" -eq 1 && "$(date +%s)" -lt "$DEADLINE" ]]; do
    # Moni Lite may refresh an expired access token after starting.
    CURRENT_TOKEN="$(security find-generic-password -s "$KEYCHAIN_SERVICE" -a access_token -w "$KEYCHAIN" 2>/dev/null || true)"
    if [[ -n "$CURRENT_TOKEN" ]]; then
        ACCESS_TOKEN="$CURRENT_TOKEN"
    fi
    HTTP_CODE="$(/usr/bin/curl -sS --connect-timeout 10 --max-time 15 -o "$TMP/machines.json" -w '%{http_code}' \
        -H "Authorization: Bearer $ACCESS_TOKEN" "$API_HOST/v1/machine" || true)"
    if [[ "$HTTP_CODE" == "200" ]]; then
        printf '{"machines":%s}' "$(cat "$TMP/machines.json")" > "$TMP/status.json"
        COUNT="$(json "$TMP/status.json" machines array)"
        if [[ -n "$COUNT" ]]; then
            STATUS_CHECKED=1
            for (( INDEX=0; INDEX<COUNT; INDEX++ )); do
                if [[ "$(json "$TMP/status.json" "machines.$INDEX.id")" == "$DEVICE_ID" ]]; then
                    FOUND=1
                    if [[ "$(json "$TMP/status.json" "machines.$INDEX.online" bool)" == "true" ]]; then
                        ONLINE=1
                    fi
                    break
                fi
            done
        fi
        if [[ "$ONLINE" -eq 1 ]]; then
            break
        fi
    elif [[ "$HTTP_CODE" == "403" ]]; then
        echo "Machine status check was denied (HTTP 403)."
        break
    fi
    sleep 3
done

echo ""
echo "Moni Lite ${VERSION_STR:-unknown} installed at $APP"
echo "Machine ID: $DEVICE_ID"
if [[ "$HAS_GUI" -eq 0 ]]; then
    echo "Moni Lite will start and register the machine at the next GUI login."
elif [[ "$ONLINE" -eq 1 ]]; then
    echo "Machine is online and streaming metrics."
elif [[ "$FOUND" -eq 1 ]]; then
    echo "Machine is registered and should come online shortly."
elif [[ "$STATUS_CHECKED" -eq 1 ]]; then
    echo "Machine is not visible in the account yet. If the GUI session is active, check with: pgrep -x MoniLite"
else
    echo "Could not verify machine status. Check the dashboard after Moni Lite connects."
fi
echo "Dashboard: $APP_HOST/machine/$DEVICE_ID"
if [[ "$(uname -m)" == "x86_64" ]]; then
    echo "Optional: enable the SMC Helper in System Settings > General > Login Items for fan and sensor readings."
fi
