---
description: Reduce CRAP scores below the threshold, file by file
argument-hint: [optional file path to focus on]
---
Follow tools/crap/DECRAPIFY.md exactly. Start with `make crap`.
Focus: $ARGUMENTS (if empty, take files in order of worst CRAP score).
Work one file at a time, verify with `make test` and `make crap`, and commit per file.
