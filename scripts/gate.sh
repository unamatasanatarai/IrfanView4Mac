#!/usr/bin/env bash
# Runs tests and the CRAP gate; exits non-zero on any failure or regression.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
./scripts/test.sh 2>&1 | grep -E "FAIL|Summary"
out="$(./tools/crap/run.sh --recompute 2>&1)" || { printf '%s\n' "$out" | grep -E "NEW|WORSE|BASELINE"; exit 1; }
printf '%s\n' "$out" | grep -E "BASELINE"
