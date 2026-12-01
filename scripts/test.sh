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

inc_dir=".build/test"
test_bin="${inc_dir}/RunSwiftTests"

# Collect app sources excluding entry points with @main (e.g. Main.swift)
sources=()
while IFS= read -r file; do
    if ! grep -q "@main" "$file" 2>/dev/null; then
        sources+=("$file")
    fi
done < <(find Sources/App -type f -name "*.swift" | sort)

# Collect test sources
tests=()
while IFS= read -r file; do
    tests+=("$file")
done < <(find Tests/AppTests -type f -name "*.swift" | sort)

if [[ ${#tests[@]} -eq 0 ]]; then
    printf '%s\n' "Error: No test files found under Tests" >&2
    exit 1
fi

printf '%s\n' "Compiling unit test suite..."
compile_swift_incremental "$inc_dir" "RunSwiftTests" "$sdk_path" "$test_bin" -Onone -- "${sources[@]}" "${tests[@]}"

test_status=0
"$test_bin" || test_status=$?

if [[ "$test_status" -ne 0 ]]; then
    printf '%s\n' "Error: Swift unit tests failed with status ${test_status}" >&2
    exit "$test_status"
fi
