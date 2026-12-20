#!/usr/bin/env bash
# Attaches files to the release named by $TAG (created when a bare tag was
# pushed), replacing files of the same name. Used by the Release workflow
# with GitHub's own CLI and the workflow's token.
#
#   TAG=v0.5.1 GH_TOKEN=… scripts/release-upload.sh FILE…
set -euo pipefail
: "${TAG:?TAG is not set}" "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is not set}"
# A release (v0.17.0) or a beta of it (v0.17.0-beta.1, published as a pre-release).
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-beta\.[0-9]+)?$ ]] || { echo "Error: $TAG is not a release tag (vX.Y.Z or vX.Y.Z-beta.N)" >&2; exit 1; }
pre=()
[[ "$TAG" == *-beta.* ]] && pre=(--prerelease)
[[ $# -gt 0 ]] || { echo "usage: release-upload.sh FILE…" >&2; exit 1; }
if ! gh release view "$TAG" -R "$GITHUB_REPOSITORY" >/dev/null 2>&1; then
  # Two jobs may get here at once: whichever creates it, the other uploads.
  gh release create "$TAG" -R "$GITHUB_REPOSITORY" --verify-tag "${pre[@]}" --title "Azeroth Capital ${TAG#v}" --notes "See CHANGELOG.md" \
    || gh release view "$TAG" -R "$GITHUB_REPOSITORY" >/dev/null
fi
gh release upload "$TAG" -R "$GITHUB_REPOSITORY" --clobber "$@"
