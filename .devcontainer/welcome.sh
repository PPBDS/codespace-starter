#!/usr/bin/env bash
#
# The "your Codespace is ready" banner. Run from ~/.bashrc by the
# bashrc.d/20-banner.sh hook that setup.sh installs, so it must be fast and
# quiet: no installs, no network.
#
# It prints in the first terminal only. Two markers in
# ~/.config/codespace-starter keep it quiet afterwards:
#   student-repo   connect-repo has run; there is nothing left to say.
#   banner-shown   the banner has been printed. Written ten seconds after
#                  printing, because VS Code sometimes restarts the first
#                  terminal within seconds, and the restarted one should show
#                  the banner again instead of coming up blank.
#
# No `-e`: a failed read must not cost the student the banner.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # codespace-starter/.devcontainer
state_dir="$HOME/.config/codespace-starter"
marker="$state_dir/student-repo"
shown="$state_dir/banner-shown"

[[ -f "$marker" || -f "$shown" ]] && exit 0

# Write the banner-shown marker after a delay. The doubled parentheses
# detach the sleeper from job control, so no "[1]+ Done" line appears.
# CODESPACE_STARTER_BANNER_DELAY shortens the delay for tests.
mkdir -p "$(dirname "$shown")" 2>/dev/null && \
  ( ( sleep "${CODESPACE_STARTER_BANNER_DELAY:-10}"; touch "$shown" ) >/dev/null 2>&1 & )

# Show the short command only if setup.sh managed to install it.
cmd="connect-repo"
if [[ ! -x "$HOME/.local/bin/connect-repo" ]]; then
  cmd=".devcontainer/connect-repo.sh"
fi

# One line above the banner, for instructors: the image this Codespace runs
# and the date of the starter's last commit. Left out if either read fails.
img="$(grep -o 'ghcr\.io/ppbds/devcontainer:[0-9a-z][0-9a-z.-]*' "$here/devcontainer.json" 2>/dev/null | head -1)"
upd="$(git -C "$here/.." log -1 --format='%cd' --date=format:'%Y-%m-%d' 2>/dev/null)"
if [[ -n "$img" ]]; then
  printf '\n   %s%s\n' "$img" "${upd:+ · setup updated ${upd}}"
fi

cat <<BANNER

════════════════════════════════════════════════════════════
   ✅  YOUR CODESPACE IS READY

   Start your own project (creates a new repo):

       ${cmd} <insert-repo-name>
════════════════════════════════════════════════════════════

BANNER
