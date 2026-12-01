# Decrapify: reduce CRAP scores below the threshold

CRAP(m) = comp(m)^2 * (1 - cov(m))^3 + comp(m). Threshold: 6 (`THRESHOLD` in `tools/crap/crap.py`).
Fix it by lowering complexity (extract small functions, early returns, lookup tables) and/or raising
coverage (add tests in `Tests/AppTests/`). Prefer tests plus small, behavior-preserving refactors.

## Workflow (one file at a time)

1. `make crap` — recomputes coverage and lists failing functions (CRAP > threshold).
   Details: `build/crap/report.json` / `report.html`.
2. Group failures by file; pick the file with the worst score. Work on that file only.
3. For each failing function in it:
   - Read the function and existing tests.
   - If coverage is low, add tests first (they pin current behavior), then refactor if complexity is still high.
   - Never change observable behavior. Never delete or weaken tests, never edit the threshold,
     and never add exclusions to game the score.
4. `make test`, then `make crap`. Repeat until no function in that file is over the threshold
   and nothing else regressed.
5. `make crap-baseline` to ratchet the baseline, then commit the file's changes
   (one commit per file, e.g. `refactor(crap): decrapify AppDelegate`).
6. Move to the next file. Stop when `make crap` lists no failing functions.

Report at the end: per-file before/after of the worst CRAP score, and anything left unfixed with reason.
