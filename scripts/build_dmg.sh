#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd "${script_dir}/.." && pwd)"
cd "$project_dir"

source "${script_dir}/config.sh"
source "${script_dir}/build_helpers.sh"

cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/${APP_NAME,,}"
mkdir -p "$cache_dir"

sdk_path="$(resolve_sdk_path "$cache_dir")"

if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf '%s\n' "Error: VERSION file must contain a version like 1.2.3 (found '${VERSION}')" >&2
    exit 1
fi

# Every build increments BUILD_NUMBER; the file is the single source of truth.
if [[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
    build_number=$((10#$BUILD_NUMBER + 1))
else
    build_number=1
fi
printf '%s\n' "$build_number" >"$build_num_file"
export BUILD_NUMBER="$build_number"

build_dir="build"
app_name="${APP_NAME}"
app_display_name="${APP_DISPLAY_NAME:-$app_name}"
bundle_id="${BUNDLE_ID}"
app_dir="${build_dir}/${app_display_name}.app"
contents_dir="${app_dir}/Contents"
macos_dir="${contents_dir}/MacOS"
resources_dir="${contents_dir}/Resources"

if [[ "$app_name" != "$app_display_name" && -d "${build_dir}/${app_name}.app" ]]; then
    rm -rf "${build_dir}/${app_name}.app"
fi

mkdir -p "$macos_dir" "$resources_dir"

if [[ -d "Resources" ]]; then
    ensure_app_icon_png "Resources"
    ensure_app_icon_icns "Resources"
    cp -R Resources/. "${resources_dir}/"
fi

if [[ -f "VERSION" ]]; then
    cp "VERSION" "${resources_dir}/VERSION"
fi
printf '%s\n' "$build_number" >"${resources_dir}/BUILD_NUMBER"

sources=()
while IFS= read -r file; do
    sources+=("$file")
done < <(find Sources/App -type f -name "*.swift" | sort)

arch_list=()
for a in ${RELEASE_ARCHS:-arm64 x86_64}; do
    arch_norm="$(normalize_arch "$a")"
    if [[ ! " ${arch_list[*]:-} " =~ [[:space:]]${arch_norm}[[:space:]] ]]; then
        arch_list+=("$arch_norm")
    fi
done

[[ ${#arch_list[@]} -gt 0 ]] || arch_list=("arm64" "x86_64")

printf '%s\n' "Compiling ${app_name} v${VERSION} (Build ${BUILD_NUMBER}) for ${arch_list[*]} (${#sources[@]} source files)..."
if [[ ${#arch_list[@]} -eq 1 ]]; then
    swiftc -sdk "$sdk_path" \
        -target "${arch_list[0]}-apple-macos${MIN_MACOS_VERSION}" \
        -O \
        -whole-module-optimization \
        -Xlinker -dead_strip \
        "${sources[@]}" \
        -o "${macos_dir}/${app_name}"
else
    tmp_build_dir="$(mktemp -d "${TMPDIR:-/tmp}/${app_name}_build.XXXXXX")"
    trap 'rm -rf "$tmp_build_dir"' EXIT
    slice_bins=()
    pids=()
    for arch in "${arch_list[@]}"; do
        slice_bin="${tmp_build_dir}/${app_name}_${arch}"
        slice_bins+=("$slice_bin")
        swiftc -sdk "$sdk_path" \
            -target "${arch}-apple-macos${MIN_MACOS_VERSION}" \
            -O \
            -whole-module-optimization \
            -Xlinker -dead_strip \
            "${sources[@]}" \
            -o "$slice_bin" &
        pids+=($!)
    done
    compile_err=0
    for pid in "${pids[@]}"; do
        wait "$pid" || compile_err=$?
    done
    if [[ "$compile_err" -ne 0 ]]; then
        printf '%s\n' "Error: Compilation failed for one or more architecture slices" >&2
        exit "$compile_err"
    fi
    lipo -create "${slice_bins[@]}" -output "${macos_dir}/${app_name}"
    rm -rf "$tmp_build_dir"
    trap - EXIT
fi

xml_escape() {
    local s="$1"
    shopt -u patsub_replacement 2>/dev/null || true
    s="${s//&/&amp;}"
    s="${s//</&lt;}"
    s="${s//>/&gt;}"
    s="${s//\"/&quot;}"
    s="${s//\'/&apos;}"
    printf '%s' "$s"
}

app_name_xml="$(xml_escape "$app_name")"
app_display_name_xml="$(xml_escape "$app_display_name")"
bundle_id_xml="$(xml_escape "$bundle_id")"
version_xml="$(xml_escape "$VERSION")"
build_number_xml="$(xml_escape "$BUILD_NUMBER")"
min_macos_xml="$(xml_escape "$MIN_MACOS_VERSION")"
copyright_xml="$(xml_escape "$COPYRIGHT")"

printf '%s\n' "Generating ${app_name} Info.plist..."
lproj_dir="${resources_dir}/en.lproj"
mkdir -p "$lproj_dir"
cat <<EOF >"${lproj_dir}/InfoPlist.strings"
"CFBundleDisplayName" = "${app_display_name}";
"CFBundleName" = "${app_display_name}";
EOF
cat <<EOF >"${contents_dir}/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>${app_name_xml}</string>
    <key>CFBundleIdentifier</key>
    <string>${bundle_id_xml}</string>
    <key>CFBundleName</key>
    <string>${app_display_name_xml}</string>
    <key>CFBundleDisplayName</key>
    <string>${app_display_name_xml}</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>LSHasLocalizedDisplayName</key>
    <true/>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${version_xml}</string>
    <key>CFBundleVersion</key>
    <string>${build_number_xml}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon.icns</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>${min_macos_xml}</string>
    <key>LSUIElement</key>
    <${LS_UI_ELEMENT}/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>${copyright_xml}</string>
$(sed "s/__APP__/${app_display_name_xml}/g" "${project_dir:-.}/scripts/info_plist_integration.xml")
</dict>
</plist>
EOF

# macOS remembers granted permissions (TCC) against the app's designated requirement.
# When ad-hoc signing, pin the requirement to the bundle ID for local development persistence.
# Hardened runtime (--options runtime) is enforced to prevent DYLD library injection.
signing_identity="${SIGNING_IDENTITY:--}"
sign_args=(--force --deep --options runtime --sign "$signing_identity")

if [[ "$signing_identity" == "-" ]]; then
    designated_requirement="designated => identifier \"${bundle_id}\""
    sign_args+=(--requirements "=${designated_requirement}")
    printf '%s\n' "Signing ${app_name} bundle (ad-hoc hardened, ${designated_requirement})..."
else
    printf '%s\n' "Signing ${app_name} bundle (identity: ${signing_identity}, hardened runtime)..."
fi

codesign "${sign_args[@]}" "$app_dir"

if [[ "$signing_identity" == "-" ]]; then
    signed_requirement="$(codesign -d -r- "$app_dir" 2>&1 | grep '^designated => ' || true)"
    if [[ "$signed_requirement" != "$designated_requirement" ]]; then
        printf '%s\n' "Error: Unexpected designated requirement '${signed_requirement}'; permissions would not persist." >&2
        exit 1
    fi
fi

printf '%s\n' "Refreshing macOS LaunchServices cache..."
touch "$app_dir"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R "$app_dir" >/dev/null 2>&1 || true
qlmanage -r cache >/dev/null 2>&1 || true

dmg_name="${app_name}-${VERSION}.dmg"
dmg_path="${build_dir}/${dmg_name}"
rm -f "$dmg_path"

dmg_tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/${app_name}_dmg.XXXXXX")"
dmg_staging="${dmg_tmp_dir}/staging"
rw_dmg="${dmg_tmp_dir}/${app_name}_rw.dmg"
mount_point=""

cleanup_dmg() {
    if [[ -n "$mount_point" && -d "$mount_point" ]]; then
        hdiutil detach "$mount_point" -quiet >/dev/null 2>&1 || hdiutil detach "$mount_point" -force -quiet >/dev/null 2>&1 || true
    fi
    rm -rf "$dmg_tmp_dir"
}
trap cleanup_dmg EXIT

mkdir -p "$dmg_staging"
cp -R "$app_dir" "${dmg_staging}/"
ln -s /Applications "${dmg_staging}/Applications"

if [[ -f "${resources_dir}/AppIcon.icns" ]]; then
    cp "${resources_dir}/AppIcon.icns" "${dmg_staging}/.VolumeIcon.icns"
fi

if [[ -f "${resources_dir}/dmg_background.png" ]]; then
    mkdir -p "${dmg_staging}/.background"
    cp "${resources_dir}/dmg_background.png" "${dmg_staging}/.background/background.png"
    if [[ -f "${resources_dir}/dmg_background@2x.png" ]]; then
        cp "${resources_dir}/dmg_background@2x.png" "${dmg_staging}/.background/background@2x.png"
        tiffutil -cathidpicheck \
            "${resources_dir}/dmg_background.png" \
            "${resources_dir}/dmg_background@2x.png" \
            -out "${dmg_staging}/.background/background.tiff" >/dev/null 2>&1 ||
            cp "${resources_dir}/dmg_background.png" "${dmg_staging}/.background/background.tiff"
    else
        cp "${resources_dir}/dmg_background.png" "${dmg_staging}/.background/background.tiff"
    fi
fi

# Detach any existing mounted volumes with this display name
while IFS= read -r line; do
    if [[ "$line" =~ (/Volumes/${app_display_name}( [0-9]+)?)[[:space:]]*$ ]]; then
        hdiutil detach "${BASH_REMATCH[1]}" -force >/dev/null 2>&1 || true
    fi
done < <(hdiutil info 2>/dev/null || true)

printf '%s\n' "Packaging ${dmg_path}..."
hdiutil create \
    -volname "$app_display_name" \
    -srcfolder "$dmg_staging" \
    -ov \
    -format UDRW \
    "$rw_dmg" >/dev/null

attach_output="$(hdiutil attach -readwrite -noverify -noautoopen "$rw_dmg" 2>/dev/null)"
while IFS= read -r line; do
    if [[ "$line" =~ (/Volumes/.*)[[:space:]]*$ ]]; then
        mount_point="${BASH_REMATCH[1]}"
        break
    fi
done <<<"$attach_output"

if [[ -z "$mount_point" || ! -d "$mount_point" ]]; then
    printf '%s\n' "Error: Failed to identify disk image mount point" >&2
    exit 1
fi

if [[ -f "${mount_point}/.VolumeIcon.icns" ]] && command -v SetFile >/dev/null 2>&1; then
    SetFile -a C "$mount_point" >/dev/null 2>&1 || true
fi

vol_name="$(basename "$mount_point")"
osascript <<APPLESCRIPT >/dev/null 2>&1 || true
tell application "Finder"
    tell disk "${vol_name}"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {300, 120, 960, 520}
        set theViewOptions to the icon view options of container window
        set arrangement of theViewOptions to not arranged
        set icon size of theViewOptions to 100
        if exists file ".background:background.tiff" then
            set background picture of theViewOptions to file ".background:background.tiff"
        end if
        set position of item "${app_display_name}.app" of container window to {290, 207}
        set position of item "Applications" of container window to {580, 207}
        update without registering applications
        delay 1
        close
    end tell
end tell
APPLESCRIPT

sync
hdiutil detach "$mount_point" -quiet >/dev/null 2>&1 || hdiutil detach "$mount_point" -force -quiet
mount_point=""

hdiutil convert "$rw_dmg" -format UDZO -imagekey zlib-level=9 -ov -o "$dmg_path" >/dev/null

cleanup_dmg
trap - EXIT

printf '%s\n' "✅ DMG build complete:"
printf '%s\n' "   - ${app_dir}"
printf '%s\n' "   - ${dmg_path}"
