#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
sdk_path="$(xcrun --sdk macosx --show-sdk-path)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version)"
configuration=debug
if [[ "${1:-}" == "--release-build" ]]; then configuration=release; fi
swift build -c "$configuration" --sdk "$sdk_path" -Xlinker -platform_version -Xlinker macos -Xlinker 15.0 -Xlinker "$sdk_version"
mkdir -p "$PWD/dist"
build_stage="$(mktemp -d "$PWD/dist/.aspectary-build.XXXXXX")"
trap 'rm -rf -- "$build_stage"' EXIT
app="$build_stage/Aspectary.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c "$configuration" --show-bin-path)/Aspectary" "$app/Contents/MacOS/"
cp LICENSE "$app/Contents/Resources/"
linked_sdk="$(xcrun vtool -show-build "$app/Contents/MacOS/Aspectary" | awk '$1 == "sdk" {print $2}')"
if [[ "$linked_sdk" != "$sdk_version" ]]; then
  echo "Linked SDK $linked_sdk differs from the selected macOS SDK $sdk_version" >&2
  exit 1
fi
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Aspectary</string>
<key>CFBundleIdentifier</key><string>me.kiankonrad.aspectary</string>
<key>CFBundleName</key><string>Aspectary</string>
<key>CFBundleDisplayName</key><string>Aspectary</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.37</string>
<key>CFBundleVersion</key><string>39</string>
<key>AspectaryLicenseName</key><string>MIT License</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
icon_stage="$build_stage"
xcrun actool "$PWD/Design/AspectaryIcon.icon" --compile "$app/Contents/Resources" \
  --platform macosx --minimum-deployment-target 15.0 --target-device mac \
  --app-icon AspectaryIcon --output-partial-info-plist "$icon_stage/Icon.plist"
/usr/libexec/PlistBuddy -c "Merge $icon_stage/Icon.plist" "$app/Contents/Info.plist"
rm "$icon_stage/Icon.plist"
plutil -lint "$app/Contents/Info.plist"
# Prefer a stable Developer ID requirement for macOS permissions across local rebuilds.
sign_identity="${ASPECTARY_SIGN_IDENTITY:-}"
if [[ -z "$sign_identity" ]]; then
  sign_identity="$(security find-identity -v -p codesigning | awk '/"Developer ID Application:/{id=$2; n++} END{if(n==1) print id}')"
fi
if [[ "$configuration" == release ]]; then
  : "${sign_identity:?A Developer ID Application identity is required for distribution}"
  xcrun strip -S "$app/Contents/MacOS/Aspectary"
  codesign --force --options runtime --timestamp --sign "$sign_identity" "$app"
elif [[ -n "$sign_identity" ]]; then
  codesign --force --timestamp=none --sign "$sign_identity" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"

# Replace a bundle as a directory so removed resources cannot survive an upgrade.
replace_bundle() {
  local staged="$1" target="$2" backup="$3"
  if [[ -e "$target" || -L "$target" ]]; then
    local identity
    identity="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$target/Contents/Info.plist")"
    if [[ -L "$target" || "$identity" != "me.kiankonrad.aspectary" ]]; then
      echo "Refusing to replace a different application at $target" >&2
      return 1
    fi
    mv "$target" "$backup"
  fi
  if ! mv "$staged" "$target" || ! codesign --verify --strict "$target"; then
    if [[ -d "$target" ]]; then mv "$target" "${staged}.failed"; fi
    if [[ -d "$backup" ]] && ! mv "$backup" "$target"; then
      trap - EXIT
      echo "Could not restore $target. Previous verified bundle retained at $backup" >&2
    fi
    return 1
  fi
}

dist_app="$PWD/dist/Aspectary.app"
replace_bundle "$app" "$dist_app" "$build_stage/Previous.app"
case "${1:-}" in
  --install|--install-menu-only)
    mkdir -p "$HOME/Applications"
    target="$HOME/Applications/Aspectary.app"
    if [[ -L "$target" && "$(readlink "$target")" == "/Applications/Aspectary.app" ]]; then
      target="/Applications/Aspectary.app"
    fi
    install_stage="$(mktemp -d "$(dirname "$target")/.aspectary-install.XXXXXX")"
    trap 'rm -rf -- "$build_stage" "$install_stage"' EXIT
    /usr/bin/ditto "$dist_app" "$install_stage/Aspectary.app"
    codesign --verify --strict "$install_stage/Aspectary.app"
    replace_bundle "$install_stage/Aspectary.app" "$target" "$install_stage/Previous.app"
    open_args=("$target")
    if [[ "$1" == "--install-menu-only" ]]; then
      open_args=(-g "$target" --args --menu-only)
    fi
    if ! /usr/bin/open "${open_args[@]}"; then
      mv "$target" "$install_stage/Aspectary.failed.app"
      if [[ -d "$install_stage/Previous.app" ]] && ! mv "$install_stage/Previous.app" "$target"; then
        trap - EXIT
        echo "Previous bundle retained at $install_stage/Previous.app" >&2
      fi
      exit 1
    fi
    ;;
  --build-only|--release-build) ;;
  --verify) /usr/bin/open "$dist_app"; /usr/bin/pgrep -x Aspectary ;;
  "") /usr/bin/open "$dist_app" ;;
  *) echo "Usage: $0 [--install|--install-menu-only|--build-only|--release-build|--verify]" >&2; exit 2 ;;
esac
