#!/usr/bin/env bash
# The repository's About text must name the image release this branch pins
# and that release's date: "Current version: 1.4.3, released 2026-12-22."
# Skipped when the pin is not a release (a candidate tag on a trial branch).
#
# When repinning: update the About text first, then merge.
#   gh repo edit PPBDS/codespace-starter --description "..."
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # .devcontainer
tag="$(grep -o 'ghcr\.io/ppbds/devcontainer:[0-9a-z][0-9a-z.-]*' "$here/devcontainer.json" | head -1 | cut -d: -f2)"
if ! [[ "$tag" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "pin '$tag' is not a release; About check skipped"
  exit 0
fi
released="$(gh api "repos/PPBDS/devcontainers/releases/tags/v$tag" --jq '.published_at[:10]')"
about="$(gh api repos/PPBDS/codespace-starter --jq .description)"
want="Current version: $tag, released $released."
echo "About: $about"
if [[ "$about" == *"$want" ]]; then
  echo "OK   About ends with: $want"
else
  echo "FAIL About does not end with: $want"
  exit 1
fi
