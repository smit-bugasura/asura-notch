#!/bin/zsh

set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "Asura Notch packaging runs only on macOS." >&2
    exit 1
fi

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
app_name="${ASURA_NOTCH_APP_NAME:-Asura Notch}"
bundle_identifier="${ASURA_NOTCH_BUNDLE_ID:-app.asuranotch.AsuraNotch}"
version="${ASURA_NOTCH_VERSION:-1.1.1}"
build_number="${ASURA_NOTCH_BUILD_NUMBER:-$(git -C "$repo_root" rev-list --count HEAD 2>/dev/null || echo 1)}"
package_root="${ASURA_NOTCH_PACKAGE_ROOT:-$repo_root/output/package}"
bundle_dir="${ASURA_NOTCH_BUNDLE_DIR:-$package_root/$app_name.app}"
zip_path="${ASURA_NOTCH_ZIP_PATH:-$package_root/$app_name.zip}"
dmg_path="${ASURA_NOTCH_DMG_PATH:-$package_root/$app_name.dmg}"
signing_identity="${ASURA_NOTCH_SIGN_IDENTITY:-}"
notary_profile="${ASURA_NOTCH_NOTARY_PROFILE:-}"

entitlements_path="$repo_root/config/packaging/AsuraNotchApp.entitlements"

cd "$repo_root"

arch_flags=()
if [[ "${ASURA_NOTCH_UNIVERSAL:-false}" == "true" ]]; then
    arch_flags=(--arch arm64 --arch x86_64)
fi

swift build -c release "${arch_flags[@]}" --product AsuraNotchApp
swift build -c release "${arch_flags[@]}" --product AsuraNotchHooks
swift build -c release "${arch_flags[@]}" --product AsuraNotchSetup

build_bin_dir="$(swift build -c release "${arch_flags[@]}" --show-bin-path)"
app_binary="$build_bin_dir/AsuraNotchApp"
hooks_binary="$build_bin_dir/AsuraNotchHooks"
setup_binary="$build_bin_dir/AsuraNotchSetup"
brand_icon="$repo_root/Assets/Brand/AsuraNotch.icns"

rm -rf "$bundle_dir" "$zip_path" "$dmg_path"
mkdir -p "$bundle_dir/Contents/MacOS" "$bundle_dir/Contents/Helpers" "$bundle_dir/Contents/Resources"

cp "$app_binary" "$bundle_dir/Contents/MacOS/AsuraNotchApp"
cp "$hooks_binary" "$bundle_dir/Contents/Helpers/AsuraNotchHooks"
cp "$setup_binary" "$bundle_dir/Contents/Helpers/AsuraNotchSetup"
# Debug entries hold this Mac's folder paths, and so the user name.
strip -S "$bundle_dir/Contents/MacOS/AsuraNotchApp" "$bundle_dir/Contents/Helpers/AsuraNotchHooks" "$bundle_dir/Contents/Helpers/AsuraNotchSetup"
cp "$brand_icon" "$bundle_dir/Contents/Resources/AsuraNotch.icns"

# Copy SPM resource bundle into Contents/Resources/ so the .app root stays
# clean for code signing (no unsealed contents). Our custom
# resource_bundle_accessor.swift searches Bundle.main.resourceURL first.
spm_resource_bundle="$build_bin_dir/AsuraNotch_AsuraNotchApp.bundle"
if [[ -d "$spm_resource_bundle" ]]; then
    cp -R "$spm_resource_bundle" "$bundle_dir/Contents/Resources/"
else
    echo "WARNING: SPM resource bundle not found at $spm_resource_bundle — app may crash on launch." >&2
fi

chmod +x \
    "$bundle_dir/Contents/MacOS/AsuraNotchApp" \
    "$bundle_dir/Contents/Helpers/AsuraNotchHooks" \
    "$bundle_dir/Contents/Helpers/AsuraNotchSetup"

cat > "$bundle_dir/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>$app_name</string>
    <key>CFBundleExecutable</key>
    <string>AsuraNotchApp</string>
    <key>CFBundleIconFile</key>
    <string>AsuraNotch</string>
    <key>CFBundleIdentifier</key>
    <string>$bundle_identifier</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$app_name</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$version</string>
    <key>CFBundleVersion</key>
    <string>$build_number</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <!-- Starts without a Dock icon; Settings > General > Show in the Dock brings it back. -->
    <key>LSUIElement</key>
    <true/>
    <key>NSAppleEventsUsageDescription</key>
    <string>Asura Notch uses this to jump back to your terminal sessions and to control your music app.</string>
    <key>NSRemindersFullAccessUsageDescription</key>
    <string>Shows today's reminders in the notch and lets you tick them off. Nothing leaves this Mac.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Shows a countdown to your next meeting in the notch. Nothing leaves this Mac.</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

plutil -lint "$bundle_dir/Contents/Info.plist" >/dev/null

# --- Verify bundle structure matches what the app expects at runtime ---
verify_errors=0
for required in \
    "Contents/MacOS/AsuraNotchApp" \
    "Contents/Helpers/AsuraNotchHooks" \
    "Contents/Helpers/AsuraNotchSetup" \
    "Contents/Resources/AsuraNotch.icns" \
    "Contents/Resources/AsuraNotch_AsuraNotchApp.bundle" \
; do
    if [[ ! -e "$bundle_dir/$required" ]]; then
        echo "ERROR: missing required file: $required" >&2
        verify_errors=$((verify_errors + 1))
    fi
done

if [[ $verify_errors -gt 0 ]]; then
    echo "Bundle verification failed with $verify_errors error(s)." >&2
    exit 1
fi
echo "Bundle structure verified."

# --- Smoke-test the app outside the repo to catch Bundle.module fallback hacks ---
# SPM's generated resource accessor has a hardcoded fallback to the local .build/
# directory. Running from /tmp ensures the app works without that crutch.
smoke_dir="$(mktemp -d)/smoke-test"
mkdir -p "$smoke_dir"
cp -R "$bundle_dir" "$smoke_dir/"
smoke_app="$smoke_dir/$(basename "$bundle_dir")"
smoke_binary="$smoke_app/Contents/MacOS/AsuraNotchApp"
if [[ -x "$smoke_binary" ]]; then
    # Launch and give it a few seconds — if it crashes, the pid disappears.
    # An empty home keeps the test away from this Mac's real agent settings.
    mkdir -p "$smoke_dir/home"
    env -u CLAUDE_CONFIG_DIR HOME="$smoke_dir/home" CFFIXED_USER_HOME="$smoke_dir/home" "$smoke_binary" &
    smoke_pid=$!
    sleep 3
    if kill -0 "$smoke_pid" 2>/dev/null; then
        kill "$smoke_pid" 2>/dev/null || true
        wait "$smoke_pid" 2>/dev/null || true
        echo "Smoke test passed — app launched successfully outside repo."
    else
        wait "$smoke_pid" 2>/dev/null || true
        echo "ERROR: app crashed when launched outside the repo directory." >&2
        echo "       This likely means Bundle.module cannot find its resource bundle." >&2
        rm -rf "$(dirname "$smoke_dir")"
        exit 1
    fi
    rm -rf "$(dirname "$smoke_dir")"
else
    echo "WARNING: smoke test skipped — binary not found at $smoke_binary" >&2
fi

if [[ -n "$signing_identity" ]]; then
    codesign --force --options runtime --timestamp --sign "$signing_identity" \
        "$bundle_dir/Contents/Helpers/AsuraNotchHooks"
    codesign --force --options runtime --timestamp --sign "$signing_identity" \
        "$bundle_dir/Contents/Helpers/AsuraNotchSetup"

    codesign \
        --force \
        --options runtime \
        --timestamp \
        --entitlements "$entitlements_path" \
        --sign "$signing_identity" \
        "$bundle_dir"

    codesign --verify --deep --strict --verbose=2 "$bundle_dir"
else
    # Ad-hoc signature: fine on this Mac, but Gatekeeper warns on other Macs.
    codesign --force --sign - "$bundle_dir/Contents/Helpers/AsuraNotchHooks"
    codesign --force --sign - "$bundle_dir/Contents/Helpers/AsuraNotchSetup"
    codesign --force --sign - --entitlements "$entitlements_path" "$bundle_dir"
    codesign --verify --deep --strict "$bundle_dir"
fi

ditto -c -k --keepParent "$bundle_dir" "$zip_path"

# --- Notarize app bundle (before DMG so the stapled bundle goes into the DMG) ---
if [[ -n "$signing_identity" && -n "$notary_profile" ]]; then
    xcrun notarytool submit "$zip_path" --keychain-profile "$notary_profile" --wait
    xcrun stapler staple -v "$bundle_dir"
    rm -f "$zip_path"
    ditto -c -k --keepParent "$bundle_dir" "$zip_path"
fi

# --- DMG: app, Applications link and the saved window layout ---
dmg_dir="$(mktemp -d)"
ditto "$bundle_dir" "$dmg_dir/$app_name.app"
ln -s /Applications "$dmg_dir/Applications"
mkdir "$dmg_dir/.background"
cp "$repo_root/config/packaging/dmg/background.tiff" "$dmg_dir/.background/"
cp "$repo_root/config/packaging/dmg/DS_Store" "$dmg_dir/.DS_Store"
hdiutil create -quiet -volname "$app_name" -srcfolder "$dmg_dir" -fs HFS+ -format UDZO "$dmg_path"
rm -rf "$dmg_dir"

# Sign the DMG itself (required before notarization)
if [[ -n "$signing_identity" ]]; then
    codesign \
        --force \
        --sign "$signing_identity" \
        --timestamp \
        "$dmg_path"
fi

# Notarize and staple the DMG
if [[ -n "$signing_identity" && -n "$notary_profile" ]]; then
    xcrun notarytool submit "$dmg_path" --keychain-profile "$notary_profile" --wait
    xcrun stapler staple -v "$dmg_path"
fi

echo "Bundle: $bundle_dir"
echo "Archive: $zip_path"
echo "DMG: $dmg_path"
if [[ -n "$signing_identity" ]]; then
    echo "Signed with identity: $signing_identity"
else
    echo "No signing identity configured; made an ad-hoc signed local bundle."
fi

if [[ -n "$notary_profile" ]]; then
    echo "Notary profile: $notary_profile"
fi
