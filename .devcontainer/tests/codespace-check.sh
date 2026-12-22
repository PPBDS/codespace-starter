#!/usr/bin/env bash
# Real-Codespace check: create a Codespace from a branch of this repo, look
# inside it over SSH, and delete it. It covers what only the Codespaces
# service does: starting from the branch's latest commit (a stale prebuild
# starts from an older one), with the image that commit pins, installing
# the listed extensions, and running onCreateCommand. The editor window and
# the editor settings are editor-e2e's job.
#
#   bash .devcontainer/tests/codespace-check.sh [branch]     (default: main)
#
# With CODESPACE_CHECK_WAIT_PREBUILD=1 it first waits until no prebuild of
# the branch is still running, so it tests the prebuild students will get.
#
# Needs `gh` signed in with the `codespace` scope, and an image with an SSH
# server (1.4.1 or later). A branch without a prebuild took between 6 and
# 26 minutes to start in three tries. Usage is billed to whoever runs it.
set -euo pipefail

repo="${CODESPACE_CHECK_REPO:-PPBDS/codespace-starter}"
branch="${1:-main}"
machine="${CODESPACE_CHECK_MACHINE:-basicLinux32gb}"
limit="${CODESPACE_CHECK_TIMEOUT:-2700}"
name=""
fails=0
ok()   { printf 'OK   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*"; fails=$((fails + 1)); }

cleanup() { if [ -n "$name" ]; then gh codespace delete -c "$name" --force >/dev/null 2>&1 || true; fi; }
trap cleanup EXIT
trap 'exit 130' INT TERM

# What the branch's devcontainer.json asks for.
json="$(gh api -X GET "repos/$repo/contents/.devcontainer/devcontainer.json" -f ref="$branch" --jq .content | base64 -d)"
image="$(printf '%s' "$json" | grep -o 'ghcr\.io/ppbds/devcontainer:[0-9a-z][0-9a-z.-]*' | head -1)"
r_pin="$(printf '%s' "$json" | grep -oE '"reditorsupport\.r@[0-9.]+"' | tr -d '"')"
head="$(gh api "repos/$repo/commits/$branch" --jq .sha)"
echo "branch $branch at ${head:0:7}, image $image, $r_pin"

# Prebuild runs can finish out of order, and the last to finish is the one
# Codespaces uses; wait for all of them. A run for the latest commit may
# take a minute to appear.
prebuilds() {
  gh api -X GET "repos/$repo/actions/runs" -f branch="$branch" -f per_page=30 \
    --jq "[.workflow_runs[] | select(.path | startswith(\"dynamic/codespaces\")) | $1] | length"
}
if [ "${CODESPACE_CHECK_WAIT_PREBUILD:-}" = 1 ]; then
  waited=0
  until [ "$(prebuilds "select(.head_sha == \"$head\")")" -gt 0 ] || [ "$waited" -ge 300 ]; do sleep 20; waited=$((waited + 20)); done
  if [ "$(prebuilds "select(.head_sha == \"$head\")")" -gt 0 ]; then echo "prebuild run found for ${head:0:7}"; else echo "no prebuild run for ${head:0:7} after 5 minutes; going on"; fi
  until [ "$(prebuilds 'select(.status != "completed")')" = 0 ]; do
    if [ "$waited" -gt 3600 ]; then fail "prebuilds still running after an hour"; exit 1; fi
    sleep 30; waited=$((waited + 30))
  done
  echo "no prebuild is running (waited $waited s)"
fi

start=$(date +%s)
name="$(gh codespace create -R "$repo" -b "$branch" -m "$machine" -d "codespace-check" \
          --idle-timeout 10m --retention-period 1h --default-permissions | tail -1)"
until [ "$(gh codespace view -c "$name" --json state --jq .state)" = "Available" ]; do
  if [ $(( $(date +%s) - start )) -gt "$limit" ]; then fail "not available after $limit s"; exit 1; fi
  sleep 15
done
ok "Codespace available after $(( $(date +%s) - start )) s"

in_cs() { gh codespace ssh -c "$name" -- "$@" 2>/dev/null; }
# The first SSH connection can race the container's start-up.
for _ in 1 2 3 4 5 6; do in_cs true && break; sleep 20; done

# Extensions land shortly after the container starts; give them time.
ext=""
for _ in $(seq 1 20); do
  ext="$(in_cs 'ls ~/.vscode-remote/extensions 2>/dev/null' || true)"
  printf '%s\n' "$ext" | grep -q "^${r_pin/@/-}\$" && break
  sleep 15
done
echo "extensions after $(( $(date +%s) - start )) s:"; printf '%s\n' "$ext" | sed 's/^/    /'
if printf '%s\n' "$ext" | grep -q "^${r_pin/@/-}\$"; then ok "vscode-R is installed at the pinned version ($r_pin)"; else fail "vscode-R $r_pin is not installed"; fi
if [ "$(printf '%s\n' "$ext" | grep -c '^reditorsupport\.r-[0-9]')" = 1 ]; then ok "exactly one vscode-R version"; else fail "more than one vscode-R version is installed"; fi
for e in quarto.quarto ritwickdey.liveserver tomoki1207.pdf mechatroner.rainbow-csv ppbds.vscode-r-tutorials; do
  if printf '%s\n' "$ext" | grep -q "^$e-"; then ok "extension $e"; else fail "extension $e is missing"; fi
done

# Everything else in one remote script, which prints key=value lines.
facts="$(gh codespace ssh -c "$name" -- bash -s 2>/dev/null <<REMOTE || true
ext=~/.vscode-remote/extensions/${r_pin/@/-}
echo "bundled=\$(grep -h '^Config/vscode-R/source-revision' \$(find "\$ext" -path '*/sess/DESCRIPTION' | head -1) | cut -d' ' -f2)"
echo "sess=\$(Rscript -e 'cat(read.dcf(system.file("DESCRIPTION", package = "sess"), "Config/vscode-R/source-revision"))' 2>/dev/null)"
echo "connect=\$(test -x ~/.local/bin/connect-repo && echo yes)"
echo "branch=\$(git -C /workspaces/codespace-starter rev-parse --abbrev-ref HEAD)"
echo "commit=\$(git -C /workspaces/codespace-starter rev-parse HEAD)"
echo "pin=\$(grep -o 'ghcr\.io/ppbds/devcontainer:[0-9a-z][0-9a-z.-]*' /workspaces/codespace-starter/.devcontainer/devcontainer.json | head -1)"
echo "pulled=\$(cd /workspaces/.codespaces/.persistedshare && grep -ho 'ghcr\.io/ppbds/devcontainer:[0-9a-z][0-9a-z.-]*' creation.log prebuild-template-creation.log 2>/dev/null | sort -u | tr '\n' ' ' | sed 's/ \$//')"
echo "tidyverse=\$(Rscript -e 'suppressMessages(library(tidyverse)); cat("yes")' 2>/dev/null)"
REMOTE
)"
fact() { printf '%s\n' "$facts" | sed -n "s/^$1=//p" | head -1; }
printf '%s\n' "$facts" | sed 's/^/    /'

# sess must be the one bundled in the installed vscode-R, or it prompts.
if [ -n "$(fact bundled)" ] && [ "$(fact bundled)" = "$(fact sess)" ]; then ok "sess matches the installed vscode-R"; else fail "sess mismatch: installed '$(fact sess)', extension bundles '$(fact bundled)'"; fi
# devcontainer.json was applied. (Its editor settings are written only when
# an editor connects, so they are not checked here; editor-e2e covers them.)
if [ "$(fact connect)" = yes ]; then ok "onCreateCommand ran (connect-repo is installed)"; else fail "connect-repo is not installed"; fi
if [ "$(fact branch)" = "$branch" ]; then ok "workspace is on $branch"; else fail "workspace is on '$(fact branch)', not $branch"; fi
# A stale prebuild shows up here: an older commit, and with it an older image.
if [ "$(fact commit)" = "$head" ]; then ok "workspace is at the branch's latest commit (${head:0:7})"; else fail "workspace is at '$(fact commit)', not the branch's latest commit $head (stale prebuild?)"; fi
if [ "$(fact pin)" = "$image" ]; then ok "the Codespace's devcontainer.json pins $image"; else fail "the Codespace's devcontainer.json pins '$(fact pin)', not $image"; fi
if [ "$(fact pulled)" = "$image" ]; then ok "the container was made from $image"; else fail "the container was made from '$(fact pulled)', not $image"; fi
if [ "$(fact tidyverse)" = yes ]; then ok "R loads the tidyverse"; else fail "R cannot load the tidyverse"; fi

if [ "$fails" -gt 0 ]; then echo; echo "$fails check(s) failed"; exit 1; fi
echo; echo "CODESPACE CHECK PASSED"
