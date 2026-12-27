#!/bin/sh

set -u

HELPER_LABEL="com.dpcau.monilite.SMC.Helper"
BUNDLE_ID="com.dpcau.monilite"
AGENT_LABEL="$BUNDLE_ID"

if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
    HOME=$(dscl . -read "/Users/$SUDO_USER" NFSHomeDirectory | awk '{print $2}')
fi

run_as_user() {
    if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
        sudo -u "$SUDO_USER" "$@"
    else
        "$@"
    fi
}

echo "Uninstalling Moni Lite..."

run_as_user osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true

echo "Removing the launch agent..."
if [ "$(id -u)" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
    GUI_UID=$(id -u "$SUDO_USER")
else
    GUI_UID=$(id -u)
fi
run_as_user launchctl bootout "gui/$GUI_UID/$AGENT_LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$AGENT_LABEL.plist"

echo "Removing the SMC helper (administrator privileges are required)..."
sudo launchctl bootout "system/$HELPER_LABEL" 2>/dev/null || true
sudo launchctl unload "/Library/LaunchDaemons/$HELPER_LABEL.plist" 2>/dev/null || true
sudo rm -f "/Library/LaunchDaemons/$HELPER_LABEL.plist"
sudo rm -f "/Library/PrivilegedHelperTools/$HELPER_LABEL"

is_moni_lite_app() {
    app_path="$1"
    plist_path="$app_path/Contents/Info.plist"

    [ -d "$app_path" ] && [ ! -L "$app_path" ] || return 1
    [ -d "$app_path/Contents" ] && [ ! -L "$app_path/Contents" ] || return 1
    [ -f "$plist_path" ] && [ -r "$plist_path" ] && [ ! -L "$plist_path" ] || return 1
    app_bundle_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw -expect string -o - "$plist_path" 2>/dev/null || true)"
    [ "$app_bundle_id" = "$BUNDLE_ID" ]
}

for app in "/Applications/MoniLite.app" "$HOME/Applications/MoniLite.app"; do
    if [ -L "$app" ]; then
        echo "Skipping $app: symbolic link"
        continue
    fi
    [ -e "$app" ] || continue
    if ! is_moni_lite_app "$app"; then
        echo "Skipping $app: not a Moni Lite installation"
        continue
    fi
    echo "Removing $app..."
    sudo rm -rf "$app"
done

echo "Removing application data and preferences..."
echo "Removing the System Stats authorization..."
run_as_user security delete-generic-password -s "${AGENT_LABEL}.remote" -a credentials 2>/dev/null || true
run_as_user security delete-generic-password -s "${AGENT_LABEL}.remote" -a access_token 2>/dev/null || true
run_as_user security delete-generic-password -s "${AGENT_LABEL}.remote" -a refresh_token 2>/dev/null || true
rm -rf "$HOME/Library/Application Support/MoniLite"
rm -rf "$HOME/Library/Containers/com.dpcau.monilite.Widgets"
rm -rf "$HOME/Library/Group Containers/"*.com.dpcau.monilite.widgets
run_as_user defaults delete com.dpcau.monilite >/dev/null 2>&1 || true
run_as_user defaults delete com.dpcau.monilite.Widgets >/dev/null 2>&1 || true
rm -f "$HOME/Library/Preferences/com.dpcau.monilite.plist"
rm -f "$HOME/Library/Preferences/com.dpcau.monilite.Widgets.plist"

echo "Moni Lite has been uninstalled."
echo "If fan speeds were controlled manually, they will return to automatic control after a reboot."
