#!/bin/sh
set -eu

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"
SWIFT="${SWIFT:-/usr/bin/swift}"
SWIFT_BUILD_FLAGS="${SWIFT_BUILD_FLAGS:-}"
BUILD_CONFIGURATION="${BUILD_CONFIGURATION:-debug}"
APP_NAME="${APP_NAME:-ContainerBar}"
EXECUTABLE_NAME="${EXECUTABLE_NAME:-containerbar}"
BUNDLE_IDENTIFIER="${BUNDLE_IDENTIFIER:-io.github.warrendt.containerbar}"
MARKETING_VERSION="${MARKETING_VERSION:-0.1.0}"
BUNDLE_VERSION="${BUNDLE_VERSION:-$(git -C "$ROOT_DIR" rev-list --count HEAD 2>/dev/null || echo 1)}"
APP_BUNDLE="${APP_BUNDLE:-$ROOT_DIR/bin/$BUILD_CONFIGURATION/$APP_NAME.app}"
INFO_TEMPLATE="${INFO_TEMPLATE:-$ROOT_DIR/App/ContainerBar/Info.plist.in}"
ICON_PATH="${ICON_PATH:-$ROOT_DIR/App/ContainerBar/ContainerBar.icns}"
ENTITLEMENTS="${ENTITLEMENTS:-$ROOT_DIR/signing/containerbar.entitlements}"
CODESIGN_IDENTITY="${CODESIGN_IDENTITY:--}"

"$SWIFT" build -c "$BUILD_CONFIGURATION" $SWIFT_BUILD_FLAGS --product "$EXECUTABLE_NAME"
"$SWIFT" build -c "$BUILD_CONFIGURATION" $SWIFT_BUILD_FLAGS --product container
BUILD_BIN_DIR="$("$SWIFT" build -c "$BUILD_CONFIGURATION" $SWIFT_BUILD_FLAGS --show-bin-path)"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

install "$BUILD_BIN_DIR/$EXECUTABLE_NAME" "$APP_BUNDLE/Contents/MacOS/$EXECUTABLE_NAME"
install "$BUILD_BIN_DIR/container" "$APP_BUNDLE/Contents/MacOS/container"
cp "$ICON_PATH" "$APP_BUNDLE/Contents/Resources/ContainerBar.icns"

sed \
	-e "s|@EXECUTABLE_NAME@|$EXECUTABLE_NAME|g" \
	-e "s|@BUNDLE_IDENTIFIER@|$BUNDLE_IDENTIFIER|g" \
	-e "s|@MARKETING_VERSION@|$MARKETING_VERSION|g" \
	-e "s|@BUNDLE_VERSION@|$BUNDLE_VERSION|g" \
	"$INFO_TEMPLATE" > "$APP_BUNDLE/Contents/Info.plist"

plutil -lint "$APP_BUNDLE/Contents/Info.plist" >/dev/null

if [ "$CODESIGN_IDENTITY" = "-" ]; then
	codesign --force --sign - --timestamp=none --entitlements "$ENTITLEMENTS" "$APP_BUNDLE"
else
	codesign --force --sign "$CODESIGN_IDENTITY" --options runtime --timestamp --entitlements "$ENTITLEMENTS" "$APP_BUNDLE"
fi

echo "$APP_BUNDLE"
