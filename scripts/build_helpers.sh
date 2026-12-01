#!/usr/bin/env bash

# Shared build helpers for scripts/build.sh, scripts/test.sh, and scripts/build_dmg.sh.

resolve_sdk_path() {
    local cache_dir="$1"
    local sdk_cache_file="${cache_dir}/sdk_path"
    local cached_sdk=""

    if [[ -f "$sdk_cache_file" ]]; then
        IFS= read -r cached_sdk <"$sdk_cache_file" || true
        if [[ -n "$cached_sdk" && -d "$cached_sdk" ]]; then
            printf '%s\n' "$cached_sdk"
            return 0
        fi
    fi

    local sdk_tmp="${cache_dir}/sdk_path.tmp.$$"
    xcrun --show-sdk-path >"$sdk_tmp" 2>/dev/null || true
    if [[ ! -s "$sdk_tmp" ]]; then
        rm -f "$sdk_tmp"
        printf '%s\n' "Error: Failed to obtain SDK path from xcrun" >&2
        return 1
    fi

    IFS= read -r cached_sdk <"$sdk_tmp"
    mv -f "$sdk_tmp" "$sdk_cache_file"
    printf '%s\n' "$cached_sdk"
}

cpu_job_count() {
    local ncpu
    ncpu="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
    [[ "$ncpu" =~ ^[0-9]+$ && "$ncpu" -gt 0 ]] || ncpu=4
    printf '%s\n' "$ncpu"
}

host_arch() {
    case "$(uname -m)" in
    arm64 | aarch64) printf '%s\n' "arm64" ;;
    *) printf '%s\n' "x86_64" ;;
    esac
}

normalize_arch() {
    case "$1" in
    intel | x86_64 | amd64) printf '%s\n' "x86_64" ;;
    silicon | apple-silicon | arm64 | aarch64) printf '%s\n' "arm64" ;;
    host | current | native) host_arch ;;
    *) printf '%s\n' "$1" ;;
    esac
}

# Renders Resources/AppIcon.svg into Resources/AppIcon.png when the SVG is newer (Quick Look rasterises it).
ensure_app_icon_png() {
    local resources_dir="${1:-Resources}"
    local svg_path="${resources_dir}/AppIcon.svg"
    local png_path="${resources_dir}/AppIcon.png"

    [[ -f "$svg_path" ]] || return 0
    if [[ -f "$png_path" && ! "$svg_path" -nt "$png_path" ]]; then
        return 0
    fi

    printf '%s\n' "Rendering ${png_path} from ${svg_path}..."
    local tmp_dir
    tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/appicon-svg.XXXXXX")"
    qlmanage -t -s 2048 -o "$tmp_dir" "$svg_path" >/dev/null 2>&1
    swift "$(dirname "${BASH_SOURCE[0]}")/render_app_icon.swift" "${tmp_dir}/AppIcon.svg.png" "$png_path"
    rm -rf "$tmp_dir"
}

ensure_app_icon_icns() {
    local resources_dir="${1:-Resources}"
    local png_path="${resources_dir}/AppIcon.png"
    local icns_path="${resources_dir}/AppIcon.icns"

    [[ -f "$png_path" ]] || return 0
    if [[ -f "$icns_path" && ! "$png_path" -nt "$icns_path" ]]; then
        return 0
    fi

    printf '%s\n' "Generating ${icns_path} from ${png_path}..."
    local tmp_dir iconset_dir
    tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/appicon.XXXXXX")"
    iconset_dir="${tmp_dir}/AppIcon.iconset"
    mkdir -p "$iconset_dir"

    local entry size name
    for entry in \
        "16:icon_16x16.png" \
        "32:icon_16x16@2x.png" \
        "32:icon_32x32.png" \
        "64:icon_32x32@2x.png" \
        "128:icon_128x128.png" \
        "256:icon_128x128@2x.png" \
        "256:icon_256x256.png" \
        "512:icon_256x256@2x.png" \
        "512:icon_512x512.png" \
        "1024:icon_512x512@2x.png"; do
        size="${entry%%:*}"
        name="${entry#*:}"
        sips -z "$size" "$size" "$png_path" --out "${iconset_dir}/${name}" >/dev/null
    done

    iconutil -c icns "$iconset_dir" -o "$icns_path"
    rm -rf "$tmp_dir"
}

write_output_file_map() {
    local map_file="$1"
    local obj_dir="$2"
    shift 2
    local src rel_id

    {
        printf '{\n'
        printf '  "": {\n    "swift-dependencies": "%s/master.swiftdeps"\n  }' "$obj_dir"
        for src in "$@"; do
            rel_id="${src//\//_}"
            rel_id="${rel_id%.swift}"
            printf ',\n  "%s": {\n' "$src"
            printf '    "object": "%s/%s.o",\n' "$obj_dir" "$rel_id"
            printf '    "swiftmodule": "%s/%s~partial.swiftmodule",\n' "$obj_dir" "$rel_id"
            printf '    "swift-dependencies": "%s/%s.swiftdeps"\n' "$obj_dir" "$rel_id"
            printf '  }'
        done
        printf '\n}\n'
    } >"$map_file"
}

# Compile Swift sources incrementally using a persistent cache directory.
# Usage: compile_swift_incremental <inc_dir> <module_name> <sdk_path> <output_bin> <flags_count> [flags...] -- <sources...>
compile_swift_incremental() {
    local inc_dir="$1"
    local module_name="$2"
    local sdk_path="$3"
    local output_bin="$4"
    shift 4

    local -a flags=()
    while [[ $# -gt 0 ]]; do
        if [[ "$1" == "--" ]]; then
            shift
            break
        fi
        flags+=("$1")
        shift
    done

    local -a sources=("$@")
    local jobs swiftc_ver sig_file new_sig old_sig=""
    jobs="$(cpu_job_count)"
    swiftc_ver="$(swiftc --version 2>/dev/null | head -n 1 || echo unknown)"
    new_sig="batch|${swiftc_ver}|${sdk_path}|${module_name}|${flags[*]}"
    sig_file="${inc_dir}/build.sig"

    if [[ -f "$sig_file" ]]; then
        IFS= read -r old_sig <"$sig_file" || true
    fi
    if [[ "$old_sig" != "$new_sig" ]]; then
        rm -rf "$inc_dir"
    fi

    mkdir -p "$inc_dir"
    printf '%s\n' "$new_sig" >"$sig_file"

    local map_file="${inc_dir}/output-file-map.json"
    write_output_file_map "$map_file" "$inc_dir" "${sources[@]}"

    # Batch mode hands each compiler process a group of files instead of one, so the
    # whole module is parsed and type-checked a few times rather than once per file.
    swiftc \
        -incremental \
        -enable-batch-mode \
        -output-file-map "$map_file" \
        -module-name "$module_name" \
        -j "$jobs" \
        -sdk "$sdk_path" \
        "${flags[@]}" \
        "${sources[@]}" \
        -o "$output_bin"
}
