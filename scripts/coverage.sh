#!/usr/bin/env bash
# Builds the unit test suite with coverage instrumentation, runs it, and writes
# build/coverage/export.json (llvm-cov export) for tools/crap.

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
project_dir="$(cd "${script_dir}/.." && pwd)"
cd "$project_dir"

source "${script_dir}/config.sh"
source "${script_dir}/build_helpers.sh"

cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/${APP_NAME,,}"
mkdir -p "$cache_dir"
sdk_path="$(resolve_sdk_path "$cache_dir")"

out_dir="build/coverage"
rm -rf "$out_dir"
mkdir -p "$out_dir"
test_bin="${out_dir}/RunSwiftTests"

sources=()
while IFS= read -r file; do
    grep -q "@main" "$file" 2>/dev/null || sources+=("$file")
done < <(find Sources/App -type f -name "*.swift" | sort)

tests=()
while IFS= read -r file; do tests+=("$file"); done < <(find Tests/AppTests -type f -name "*.swift" | sort)

printf '%s\n' "==> Compiling instrumented test suite..."
compile_swift_incremental ".build/coverage" "RunSwiftTests" "$sdk_path" "$test_bin" \
    -Onone -profile-generate -profile-coverage-mapping -- "${sources[@]}" "${tests[@]}"

printf '%s\n' "==> Running tests..."
test_status=0
LLVM_PROFILE_FILE="${out_dir}/default.profraw" "$test_bin" || test_status=$?
if [[ "$test_status" -ne 0 ]]; then
    printf '%s\n' "Error: Swift unit tests failed with status ${test_status}" >&2
    exit "$test_status"
fi

xcrun llvm-profdata merge -sparse "${out_dir}/default.profraw" -o "${out_dir}/default.profdata"
xcrun llvm-cov export "$test_bin" -instr-profile="${out_dir}/default.profdata" >"${out_dir}/export.json"
printf '%s\n' "✅ Coverage written to ${out_dir}/export.json"
