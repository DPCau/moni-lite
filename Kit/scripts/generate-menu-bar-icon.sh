#!/bin/bash
set -eu

ICON_TOOL="${DEVELOPER_DIR}/../Applications/Icon Composer.app/Contents/Executables/ictool"
ICON_COPY="${DERIVED_FILE_DIR}/MenuBarIcon.icon"
ICON_JSON="${ICON_COPY}/icon.json"
ICON_RESOURCES="${TARGET_BUILD_DIR}/${UNLOCALIZED_RESOURCES_FOLDER_PATH}"

if [[ ! -x "$ICON_TOOL" ]]; then
    echo "error: Icon Composer is required to generate the menu bar icon."
    exit 1
fi

# Icon Composer rewrites documents during export, so use a build copy.
ditto "${SRCROOT}/Stats/Supporting Files/MoniLite.icon" "$ICON_COPY"
mkdir -p "$ICON_RESOURCES"

# The app icon has light and dark appearances with a tile background. The menu
# bar needs a template image instead: a transparent tile carrying only the
# white glyph, which AppKit tints for the current menu bar appearance
# (AppIcon sets isTemplate). Strip all appearance specializations from the
# derived copy so neither the tile nor the glyph can pick up dark colors.
plutil -remove fill-specializations "$ICON_JSON" 2>/dev/null || true
plutil -remove fill "$ICON_JSON" 2>/dev/null || true
plutil -insert fill -json '"none"' "$ICON_JSON"

ICON_GROUP_COUNT="$(plutil -extract groups raw "$ICON_JSON")"
ICON_GROUP_INDEX=0
while (( ICON_GROUP_INDEX < ICON_GROUP_COUNT )); do
    ICON_LAYER_COUNT="$(plutil -extract "groups.${ICON_GROUP_INDEX}.layers" raw "$ICON_JSON")"
    ICON_LAYER_INDEX=0
    while (( ICON_LAYER_INDEX < ICON_LAYER_COUNT )); do
        plutil -remove "groups.${ICON_GROUP_INDEX}.layers.${ICON_LAYER_INDEX}.fill-specializations" \
            "$ICON_JSON" 2>/dev/null || true
        ICON_LAYER_INDEX=$((ICON_LAYER_INDEX + 1))
    done
    ICON_GROUP_INDEX=$((ICON_GROUP_INDEX + 1))
done

for ICON_LAYER in "$ICON_COPY"/Assets/*.svg; do
    sed -i '' 's/#000000/#FFFFFF/g' "$ICON_LAYER"
done

for ICON_SCALE in 1 2; do
    ICON_OUTPUT="${ICON_RESOURCES}/MenuBarIcon.png"
    if [[ "$ICON_SCALE" == 2 ]]; then
        ICON_OUTPUT="${ICON_RESOURCES}/MenuBarIcon@2x.png"
    fi
    "$ICON_TOOL" "$ICON_COPY" --export-image --output-file "$ICON_OUTPUT" \
        --platform macOS --rendition Default --width 16 --height 16 --scale "$ICON_SCALE"
done
