#!/usr/bin/env bash
#
# Tests for setup.sh, welcome.sh and the connect-repo wrapper. Runs inside
# the student image (.github/workflows/launcher-tests.yml). Locally, use a
# throwaway HOME, or it edits your real ~/.bashrc:
#   HOME=$(mktemp -d) bash .devcontainer/tests/launcher-tests.sh
#
# Out of scope: anything that needs a GitHub login (connect-repo's real work).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # .devcontainer
fails=0
fail() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }
ok()   { echo "  ok: $*"; }

# ---- setup.sh: wrapper + bashrc.d snippets + ONE .bashrc block, idempotent --
state_dir="$HOME/.config/codespace-starter"
bashrc_d="$state_dir/bashrc.d"
marker="$state_dir/student-repo"
rm -f "$marker"
if ! bash "$here/setup.sh"; then
  fail "setup.sh exited non-zero"
fi
bash "$here/setup.sh" >/dev/null 2>&1 || true   # second run must be a no-op

wrapper="$HOME/.local/bin/connect-repo"
if [[ -x "$wrapper" ]]; then
  ok "wrapper installed and executable"
else
  fail "wrapper missing or not executable at $wrapper"
fi

# The starter's whole footprint in ~/.bashrc is one sourcing block; the
# prompt, the banner hook and connect-repo's snippets live in bashrc.d.
n="$(grep -cF 'codespace-starter:bashrc.d' "$HOME/.bashrc" 2>/dev/null || true)"
if [[ "$n" -eq 1 ]]; then
  ok "bashrc.d sourcing block appended exactly once after two runs"
else
  fail "bashrc.d sourcing block count in .bashrc is $n, expected 1"
fi
for retired in codespace-starter:short-prompt codespace-starter:banner codespace-starter:auto-cd; do
  if grep -qF "$retired" "$HOME/.bashrc" 2>/dev/null; then
    fail "$retired is written to .bashrc again (belongs in bashrc.d)"
  else
    ok "$retired is not written to .bashrc"
  fi
done
if [[ -f "$bashrc_d/10-prompt.sh" ]] && grep -qF "PS1='\\W \\$ '" "$bashrc_d/10-prompt.sh"; then
  ok "bashrc.d/10-prompt.sh sets the short prompt"
else
  fail "bashrc.d/10-prompt.sh missing or does not set PS1"
fi
if [[ -f "$bashrc_d/20-banner.sh" ]] && grep -qF "welcome.sh" "$bashrc_d/20-banner.sh"; then
  ok "bashrc.d/20-banner.sh runs welcome.sh"
else
  fail "bashrc.d/20-banner.sh missing or does not name welcome.sh"
fi
# connect-repo's snippets and marker must stay inside the one state directory.
# shellcheck disable=SC2016  # the $state_dir / $HOME below are literal text being searched for, not expansions
if grep -qF 'bashrc_d/30-github-token.sh' "$here/connect-repo.sh" \
   && ! grep -qF 'auto-cd.sh' "$here/connect-repo.sh" \
   && grep -qF 'marker="$state_dir/student-repo"' "$here/connect-repo.sh" \
   && ! grep -qE '>> *"\$HOME/\.bashrc"' "$here/connect-repo.sh"; then
  ok "connect-repo writes its shell state to bashrc.d, never appends to .bashrc, and has no auto-cd snippet"
else
  fail "connect-repo appends to .bashrc again, writes an auto-cd snippet again (dead code since 2026-10-30: new terminals follow the Explorer), or its snippets/marker left ~/.config/codespace-starter"
fi
# The launcher never unsets or blanks the student's GH_TOKEN.
if grep -qE 'unset +GITHUB_TOKEN +GH_TOKEN|unset +GH_TOKEN' "$here/connect-repo.sh" "$here/STUDENT_WORKFLOW.md" \
   || grep -qF '"GH_TOKEN": ""' "$here/devcontainer.json"; then
  fail "GH_TOKEN is unset or blanked somewhere again (logs dotfiles students out — 2026-10-29)"
else
  ok "GH_TOKEN is never unset or blanked"
fi
# Nor GITHUB_TOKEN: dropping it is the student's or connect-repo's move.
if grep -qF '"GITHUB_TOKEN": ""' "$here/devcontainer.json"; then
  fail "GITHUB_TOKEN is blanked in terminals again (signs gh out in a raw Codespace — 2026-10-30)"
else
  ok "GITHUB_TOKEN is not blanked in terminals"
fi

# Retired side effects stay retired.
if grep -qs 'workspace.trust' "$HOME/.vscode-remote/data/User/settings.json"; then
  fail "a trust setting was written again (dead code — see devcontainer.json)"
else
  ok "no trust setting written"
fi

# ---- welcome.sh with no markers: banner ---------------------------------
# The tests set the "shown" marker's delay to 0 and clear the marker before
# every run that expects a banner.
shown="$state_dir/banner-shown"
export CODESPACE_STARTER_BANNER_DELAY=0
# The hook needs a terminal on stdout; CI has none, so these tests opt out.
# The no-terminal case is tested below by not opting out.
export CODESPACE_STARTER_BANNER_FORCE=1
rm -f "$shown"
if ! out="$(bash "$here/welcome.sh")"; then
  fail "welcome.sh exited non-zero"
fi

if grep -q "YOUR CODESPACE IS READY" <<<"$out"; then
  ok "banner shows READY"
else
  fail "banner missing 'YOUR CODESPACE IS READY'"
fi

if grep -q "connect-repo <insert-repo-name>" <<<"$out"; then
  ok "banner shows the short command"
else
  fail "banner missing 'connect-repo <insert-repo-name>'"
fi

if grep -q "ghcr.io/ppbds/devcontainer:" <<<"$out"; then
  ok "provenance line names the image pin"
else
  fail "provenance line missing (devcontainer.json pin unreadable?)"
fi

# Retired lines stay retired.
if grep -q "STUDENT_WORKFLOW" <<<"$out"; then
  fail "banner links the guide again (removed in redesign)"
else
  ok "banner has no guide link"
fi
if grep -q "remove this banner" <<<"$out"; then
  fail "banner mentions 'clear' again (removed in redesign)"
else
  ok "banner has no clear-hint"
fi

# ---- banner once: the "shown" marker ------------------------------------
# Printing writes the marker, and the marker silences every later run.
sleep 1
if [[ -f "$shown" ]]; then
  ok "shown marker written after the banner printed"
else
  fail "shown marker missing after the banner printed: $shown"
fi
out_again="$(bash "$here/welcome.sh")"
if [[ -z "$out_again" ]]; then
  ok "welcome.sh is silent once the shown marker exists"
else
  fail "welcome.sh printed again despite the shown marker: $out_again"
fi

# ---- the .bashrc hook end to end ----------------------------------------
# An interactive bash prints the banner from the installed hook; a second one
# prints nothing. (bash -i without a tty complains on stderr, hence 2>/dev/null.)
rm -f "$shown"
hook_out="$(bash -ic 'true' 2>/dev/null || true)"
if grep -q "YOUR CODESPACE IS READY" <<<"$hook_out"; then
  ok "first interactive shell prints the banner via the .bashrc hook"
else
  fail "interactive shell did not print the banner (hook broken?)"
fi
sleep 1
hook_out_2="$(bash -ic 'true' 2>/dev/null || true)"
if grep -q "YOUR CODESPACE IS READY" <<<"$hook_out_2"; then
  fail "second interactive shell printed the banner again"
else
  ok "second interactive shell is clean"
fi

# An interactive shell with no terminal on stdout (the editor's environment
# probe) neither prints the banner nor uses up its one showing.
rm -f "$shown"
probe_out="$(CODESPACE_STARTER_BANNER_FORCE='' bash -ic 'true' 2>/dev/null || true)"
if grep -q "YOUR CODESPACE IS READY" <<<"$probe_out"; then
  fail "a non-tty interactive shell (env probe) printed the banner"
else
  ok "non-tty interactive shell (env probe) prints nothing"
fi
sleep 1
if [[ -f "$shown" ]]; then
  fail "the env-probe shell consumed the banner's one showing"
else
  ok "env-probe shell did not consume the one showing"
fi

# ---- wrapper ------------------------------------------------------------
# From another directory: arguments forward and the real script finds itself.
if (cd /tmp && "$wrapper" --help | grep -q "connect-repo — create or connect"); then
  ok "wrapper --help works from a foreign directory"
else
  fail "wrapper --help failed from a foreign directory"
fi

# No-argument path: exit 2 with the short-form usage text.
rc=0
usage_out="$(cd /tmp && "$wrapper" 2>&1)" || rc=$?
if [[ "$rc" -eq 2 ]]; then
  ok "no-arg run exits 2"
else
  fail "no-arg run exited $rc, expected 2"
fi
if grep -q "Usage: connect-repo " <<<"$usage_out"; then
  ok "usage text uses the short name"
else
  fail "usage text is not short-form: $usage_out"
fi

# ---- welcome.sh with marker: silence ------------------------------------
# Once connect-repo's marker exists the banner prints nothing.
echo "test-repo" > "$marker"
rm -f "$shown"
out2="$(bash "$here/welcome.sh")"
if [[ -z "$out2" ]]; then
  ok "welcome.sh is silent once the marker exists"
else
  fail "welcome.sh printed with the marker present: $out2"
fi
hook_out2="$(bash -ic 'true' 2>/dev/null || true)"
if grep -q "YOUR CODESPACE IS READY" <<<"$hook_out2"; then
  fail "interactive shell still prints the banner with the marker present"
else
  ok "interactive shell is quiet once the marker exists"
fi
rm -f "$marker"

# ---- wrapper-install failure: banner must fall back to the long form ----
# $HOME/.local/bin as a regular file makes the install fail; the banner must
# then name the long-form command, not a `connect-repo` that does not exist.
sandbox="$(mktemp -d)"
mkdir -p "$sandbox/.local"
: > "$sandbox/.local/bin"
HOME="$sandbox" bash "$here/setup.sh" >/dev/null 2>&1 || true
out3="$(HOME="$sandbox" bash "$here/welcome.sh" 2>/dev/null)"
if grep -qF ".devcontainer/connect-repo.sh <insert-repo-name>" <<<"$out3"; then
  ok "banner falls back to long form when wrapper install fails"
else
  fail "banner did not fall back to the long form on wrapper failure"
fi
if grep -qF " connect-repo <insert-repo-name>" <<<"$out3"; then
  fail "banner still shows the short command despite failed wrapper install"
else
  ok "banner hides the short command on wrapper failure"
fi
rm -rf "$sandbox"

# ---- devcontainer.json wiring -------------------------------------------
# Guards intent only; the effects are editor behaviour.
# shellcheck disable=SC2016  # ${containerWorkspaceFolder} is literal JSON text, not a shell expansion
if grep -qF '"onCreateCommand": "bash ${containerWorkspaceFolder}/.devcontainer/setup.sh"' "$here/devcontainer.json"; then
  ok "onCreateCommand runs setup.sh"
else
  fail "onCreateCommand does not run setup.sh (nothing would install the banner hook)"
fi
# (VS Code deleted environmentChangesIndicator; re-adding it would do nothing.)
for key in postAttachCommand terminal.integrated.hideOnStartup terminal.integrated.environmentChangesRelaunch terminal.integrated.environmentChangesIndicator; do
  if grep -E "^\s*\"$key\"" "$here/devcontainer.json" >/dev/null; then
    fail "$key is set again (two startup terminals / dead relaunch config would return)"
  else
    ok "$key is not set"
  fi
done
# vscode-R 3.x setting names; the 2.x names are deprecated.
for key in r.rterm.linux r.plot.useHttpgd; do
  if grep -E "^\s*\"$key\"" "$here/devcontainer.json" >/dev/null; then
    fail "$key is back (deprecated in vscode-R 3.0; use r.consolePath / r.plot.backend)"
  else
    ok "$key is not set (3.0 rename)"
  fi
done
if grep -qF '"r.consolePath": "/usr/local/bin/arf"' "$here/devcontainer.json" \
   && grep -qF '"r.plot.backend": "httpgd"' "$here/devcontainer.json" \
   && grep -qF '"rTutorials.closeWelcomeOnStartup": true' "$here/devcontainer.json"; then
  ok "3.0 console/plot settings + Welcome-tab close are set"
else
  fail "r.consolePath / r.plot.backend / rTutorials.closeWelcomeOnStartup missing"
fi
pinned="$(grep -oE '"reditorsupport\.r@[0-9]+\.[0-9]+\.[0-9]+"' "$here/devcontainer.json" | grep -oE '[0-9]+\.[0-9]+\.[0-9]+')"
if [[ -n "$pinned" ]]; then
  ok "vscode-R is version-pinned ($pinned)"
else
  fail "vscode-R is not version-pinned (an unpinned entry auto-updates and can break plots)"
fi
# The launcher's vscode-R pin must be the version the image bakes, or the
# editor offers to reinstall `sess`. Checkable only inside the image.
baked_dir="/home/rstudio/.vscode-remote/extensions"
if [[ -d "$baked_dir" && -n "$pinned" ]]; then
  if [[ -d "$baked_dir/reditorsupport.r-$pinned" ]]; then
    ok "image bakes the pinned vscode-R ($pinned)"
  else
    baked=""
    for d in "$baked_dir"/reditorsupport.r-*; do [[ -d "$d" ]] && baked+="${d##*/} "; done
    fail "pinned vscode-R $pinned is not what the image bakes: ${baked:-nothing}"
  fi
else
  ok "image lockstep check skipped (not running inside the image)"
fi
# Live Server's ports are silent because the image's xdg-open opens the
# clicked file. Forwarding must stay on, so the value is not "ignore".
if grep -qF '"5500-5510"' "$here/devcontainer.json" \
   && awk '/"5500-5510"/{f=1} f&&/onAutoForward/{print; exit}' "$here/devcontainer.json" | grep -qF '"silent"' \
   && grep -qF '"liveServer.settings.donotShowInfoMsg": true' "$here/devcontainer.json" \
   && grep -qF '"liveServer.settings.AdvanceCustomBrowserCmdLine": "/usr/local/bin/xdg-open"' "$here/devcontainer.json"; then
  ok "Live Server ports silenced (not ignored), info box off, opener named explicitly"
else
  fail "Live Server portsAttributes 5500-5510 silent / donotShowInfoMsg / AdvanceCustomBrowserCmdLine=/usr/local/bin/xdg-open missing (without the opener, students get NO tab: 2026-10-24)"
fi
if grep -qF '"terminal.integrated.initialHint": false' "$here/devcontainer.json"; then
  ok "terminal initial hint (Copilot CLI ghost text) is off"
else
  fail "terminal.integrated.initialHint is not false (the Copilot CLI hint would return)"
fi

# ---- plumbing hidden from the Explorer (.vscode/settings.json) ----------
# Workspace-scoped: in devcontainer.json it would hide .github in students'
# own repos too.
ws="$here/../.vscode/settings.json"
if [[ -f "$ws" ]] && grep -qF '".devcontainer": true' "$ws" && grep -qF '".github": true' "$ws"; then
  ok ".devcontainer and .github hidden via workspace settings"
else
  fail ".vscode/settings.json missing or no longer hides .devcontainer / .github"
fi
if grep -qE '"files\.exclude"' "$here/devcontainer.json"; then
  fail "files.exclude is in devcontainer.json — that would apply to students' own repos too"
else
  ok "files.exclude is not machine-wide"
fi

# ---- verdict ------------------------------------------------------------
if [[ "$fails" -gt 0 ]]; then
  echo "LAUNCHER TESTS: $fails failure(s)" >&2
  exit 1
fi
echo "LAUNCHER TESTS: all passed"
