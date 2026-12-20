#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 2 || ! "$1" =~ ^(arm64|x86_64)$ ]]; then
    echo "Usage: bash scripts/build-macos.sh arm64|x86_64 output-directory" >&2
    exit 1
fi

arch="$1"
output="$2"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
cd "$(dirname "$0")/.."
project="$(pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

libusb_version=1.0.30
libusb_sha256=fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf
libusb_source="libusb-$libusb_version.tar.bz2"
curl --fail --location --retry 3 \
    "https://github.com/libusb/libusb/releases/download/v$libusb_version/$libusb_source" \
    --output "$work/$libusb_source"
echo "$libusb_sha256  $work/$libusb_source" | shasum -a 256 -c -
tar -xjf "$work/$libusb_source" -C "$work"

deployment_target=26.1
sdk="$(xcrun --sdk macosx --show-sdk-path)"
prefix="$work/libusb-install"
host="$arch"
if [[ "$arch" == arm64 ]]; then
    host=aarch64
fi
(
    cd "$work/libusb-$libusb_version"
    CC="$(xcrun --find clang)" \
        CFLAGS="-arch $arch -isysroot $sdk -mmacosx-version-min=$deployment_target" \
        LDFLAGS="-arch $arch -isysroot $sdk -mmacosx-version-min=$deployment_target" \
        ./configure --build="$(./config.guess)" --host="$host-apple-darwin" --prefix="$prefix" \
        --disable-shared --enable-static
    make -j "$(sysctl -n hw.logicalcpu)"
    make install
)
test "$(lipo -archs "$prefix/lib/libusb-1.0.a")" = "$arch"

version_settings=(CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO)
if [[ -n "${RELEASE_VERSION:-}" ]]; then
    version_settings+=("MARKETING_VERSION=$RELEASE_VERSION")
fi
if [[ -z "${RELEASE_VERSION:-}" && -n "${GITHUB_RUN_NUMBER:-}" ]]; then
    version_settings+=("CURRENT_PROJECT_VERSION=$GITHUB_RUN_NUMBER")
fi

xcodebuild -project "$project/AIYIMAS400Controller.xcodeproj" \
    -scheme "AIYIMA S400 Controller" -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work/derived" \
    ARCHS="$arch" ONLY_ACTIVE_ARCH=NO MACOSX_DEPLOYMENT_TARGET="$deployment_target" \
    HEADER_SEARCH_PATHS="$prefix/include" LIBUSB_ARCHIVE="$prefix/lib/libusb-1.0.a" \
    CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= \
    CODE_SIGN_ENTITLEMENTS="$project/scripts/macos-adhoc.entitlements" \
    "${version_settings[@]}" build

app="$work/derived/Build/Products/Release/AIYIMA S400 Controller.app"
executable="$app/Contents/MacOS/AIYIMA S400 Controller"
test "$(lipo -archs "$executable")" = "$arch"
codesign --verify --deep --strict --all-architectures "$app"
codesign -d --entitlements - --xml "$app" > "$work/signed-entitlements.plist"
for entitlement in com.apple.security.app-sandbox com.apple.security.device.usb com.apple.security.device.bluetooth; do
    test "$(/usr/libexec/PlistBuddy -c "Print :$entitlement" "$work/signed-entitlements.plist")" = true
done
for preset in music movie dialog; do
    test -f "$app/Contents/Resources/$preset.json" || test -f "$app/Contents/Resources/Presets/$preset.json"
done
if otool -L "$executable" | grep -E '/opt/homebrew/|/usr/local/|libusb.*\.dylib'; then
    echo "Unexpected external library dependency" >&2
    exit 1
fi
if [[ -n "${RELEASE_VERSION:-}" ]]; then
    test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")" = "$RELEASE_VERSION"
fi

stage="$work/dmg"
mkdir -p "$stage"
ditto "$app" "$stage/AIYIMA S400 Controller.app"
ln -s /Applications "$stage/Applications"
cp "$work/libusb-$libusb_version/COPYING" "$stage/libusb-LICENSE.txt"
cp "$work/$libusb_source" "$stage/$libusb_source"
hdiutil create -ov -format UDZO -volname "AIYIMA S400 Controller" \
    -srcfolder "$stage" "$output/AIYIMA-S400-Controller-$arch.dmg"
hdiutil verify "$output/AIYIMA-S400-Controller-$arch.dmg"
