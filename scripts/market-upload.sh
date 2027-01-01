#!/usr/bin/env bash
# Puts files back on the draft release market-data, each in the place of
# the one of the same name, asking again when GitHub answers an error.
#
#   GH_TOKEN=... scripts/market-upload.sh FILE...
#
# gh deletes the old file before it sends the new one: an error between the
# two leaves neither (1 January 2027: the delete went through and answered
# 500). The file is still here, so it is sent again, one file at a time, up
# to five times in two minutes; only then does the step fail.
set -euo pipefail
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
[[ $# -gt 0 ]] || { echo "usage: market-upload.sh FILE..." >&2; exit 1; }
for file in "$@"; do
  [[ -s "$file" ]] || { echo "Error: $file is missing or empty" >&2; exit 1; }
done
for file in "$@"; do
  sent=
  for wait in 0 5 15 30 60; do
    sleep "$wait"
    if gh release upload "${TAG:-market-data}" --repo "$GITHUB_REPOSITORY" --clobber "$file"; then sent=1; break; fi
    echo "::warning::$(basename "$file") did not go up: asked again."
  done
  [[ -n "$sent" ]] || { echo "::error::$(basename "$file") could not be put back on the release." >&2; exit 1; }
done
