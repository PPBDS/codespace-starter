#!/usr/bin/env bash
#
# Create your own work repo, or connect to one that exists, from a Codespace
# launched on codespace-starter.
#
#   Usage:  connect-repo [--clean] <repo-name>
#
# A repo this script creates gets an AGENTS.md, a copy of student-AGENTS.md
# in this folder: a few lines telling AI tools how to work with a beginner.
# --clean (or -c) leaves it out. A repo that already exists is never given
# one.
#
# This is a transcript of the commands a student learns to run by hand, each
# behind an "already done?" check. Three routes must end in the same state:
# this script, the by-hand commands, and a dotfiles repo with a GH_TOKEN
# secret. Each step prints the command it runs, or "skipped:" and why.
#
# It writes only to ~/.config/codespace-starter and, when nothing better
# exists, ~/.git-credentials. It never edits ~/.bashrc. Safe to re-run.
#
set -euo pipefail

# Found before anything runs `cd`: the script may be run by a relative path.
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

state_dir="$HOME/.config/codespace-starter"
bashrc_d="$state_dir/bashrc.d"
marker="$state_dir/student-repo"

usage() {
  echo "Usage: connect-repo [--clean] <repo-name>" >&2
  echo "       connect-repo owner/<repo-name>  (connect to an org/other repo)" >&2
  echo "       connect-repo --clean <repo-name>  (a new repo without AGENTS.md; -c for short)" >&2
  echo "       connect-repo --help   (explains the git commands it runs)" >&2
}

# Options may come before or after the repo name.
clean=false
help=false
names=()
for arg in "$@"; do
  case "$arg" in
    -c|--clean) clean=true ;;
    -h|--help)  help=true ;;
    -*)         echo "Unknown option: $arg" >&2; usage; exit 2 ;;
    *)          names+=("$arg") ;;
  esac
done

# --help explains the commands without running anything.
if $help; then
  cat <<'HELP'
connect-repo — create or connect to your GitHub work repo

This script just automates a few GitHub steps so you can start fast. There is
no magic here: below is every command it runs, what it means, and how you could
do the exact same thing yourself with `gh` (the GitHub CLI) and `git`. You'll
use these commands all term, so it's worth understanding them. Each step is
skipped when it has already been done — by you, by an earlier run, or by a
dotfiles repo and a GH_TOKEN secret of your own.

  1. ACT AS YOU, NOT AS THE CODESPACE
         unset GITHUB_TOKEN
     A Codespace starts with a built-in token that can only touch
     codespace-starter and can't create repos. Clearing it makes `gh` and
     `git` use YOUR GitHub login instead. (Skipped when you have a GH_TOKEN
     secret: `gh` prefers that to the built-in token anyway.)

  2. SIGN IN TO GITHUB AS YOURSELF (once per Codespace)
         gh auth login --hostname github.com --git-protocol https --web --clipboard=false --no-expiring
     Opens a browser sign-in. Click Authorize, then come back. --no-expiring
     asks for a token that stays valid: step 3 saves it in a file, which gh
     could not keep fresh. (Skipped when `gh auth status` already says you
     are signed in.)

  3. MAKE `git push` AUTHENTICATE AS YOU
         git config --global credential.helper store
         # then save your token (shown by `gh auth token`) into ~/.git-credentials
     Stores your token so pushes — from the terminal AND the VS Code Source
     Control panel — go out as you, not as the built-in Codespace token.
     This file is the one thing here you would do differently by hand: the
     usual command is `gh auth setup-git`, which makes git ask `gh` for the
     password. That works in the terminal, but the Source Control panel's
     git still carries the built-in token, which `gh` would hand over — so
     the Sync button needs the file (or a GH_TOKEN secret, see the Dotfiles
     tutorial). (Skipped when a GH_TOKEN secret plus a `gh auth
     git-credential` helper in your Git config — set by `gh auth setup-git`
     or by your dotfiles — already do this.)

  4. CREATE A NEW REPO, OR CONNECT TO ONE THAT EXISTS
     New repo on your account (doesn't exist yet):
         gh repo create <name> --public --clone
     Existing repo — yours, or an org's / someone else's via owner/<name>:
         gh repo clone <name>          # your own
         gh repo clone owner/<name>    # an org / another user (needs read access)
     Either way you end up with the repo at /workspaces/<name>.

  5. GIVE A NEW REPO AN AGENTS.md (skip with --clean, or -c)
         cp /workspaces/codespace-starter/.devcontainer/student-AGENTS.md /workspaces/<name>/AGENTS.md
     AI tools read a file with this name before they do anything. Ours is a
     few lines telling them how to work with you: use R and Quarto, show the
     commands they run, do only what you ask. It is yours to edit or delete,
     and it goes to GitHub with your first commit. Only a repo this script
     creates gets one; a repo that already exists is left as it is.

After that, you work in /workspaces/<name> and save with the normal git cycle:
         git add -A
         git commit -m "describe what you changed"
         git push

The script also drops your terminal into the new folder and smooths a couple of
Codespace quirks, but steps 1–4 above are the whole GitHub story. Run them by
hand any time you'd rather not use the script. Everything the script writes
outside your repo is in ~/.config/codespace-starter (and ~/.git-credentials
when step 3 runs); `ls ~/.config/codespace-starter/bashrc.d` shows the shell
snippets it added.

  Usage:  connect-repo [--clean] <repo-name>
HELP
  exit 0
fi

if [[ "${#names[@]}" -ne 1 || -z "${names[0]}" ]]; then
  usage
  exit 2
fi
repo="${names[0]}"

# "owner/name" clones that repo into a folder called "name".
remote="$repo"          # <name>  OR  owner/<name>
dir="${repo##*/}"       # basename only
if [[ -z "$dir" || "$dir" == "." || "$dir" == ".." ]]; then
  echo "Invalid repo name: '$repo'" >&2
  exit 2
fi

mkdir -p "$bashrc_d"

run()  { printf '→ %s\n' "$1"; }
skip() { printf '→ skipped: %s\n' "$1"; }

# 1. Drop the Codespace's built-in token, which cannot create repositories,
#    so gh and git act as the student. Skipped when GH_TOKEN is set: gh
#    prefers it anyway. GH_TOKEN itself is never touched; it is the student's
#    own secret.
if [[ -z "${GH_TOKEN:-}" ]]; then
  run "unset GITHUB_TOKEN   (the built-in token acts as the Codespace, not as you; also in every new terminal)"
  unset GITHUB_TOKEN
else
  skip "unset GITHUB_TOKEN — your GH_TOKEN secret already takes precedence"
fi

# 1b. A GH_TOKEN that GitHub rejects cannot be fixed by signing in, because
#     gh keeps preferring it. Stop and say so.
if [[ -n "${GH_TOKEN:-}" ]] && ! gh auth status >/dev/null 2>&1; then
  echo "✗ GH_TOKEN is set in this Codespace, but GitHub rejects it (expired or revoked?)." >&2
  echo "  gh and git will keep using it until it is fixed. Update or delete the GH_TOKEN" >&2
  echo "  secret at https://github.com/settings/codespaces, then create a new Codespace." >&2
  exit 1
fi

# 2. Do the same in every new terminal of this Codespace.
if [[ -z "${GH_TOKEN:-}" ]]; then
  cat > "$bashrc_d/30-github-token.sh" <<'SNIPPET'
# codespace-starter — written by connect-repo. A Codespace starts every terminal
# with a built-in GITHUB_TOKEN that acts as the Codespace, not as you, and can
# only read codespace-starter. Dropping it makes gh and git use your own sign-in.
unset GITHUB_TOKEN
SNIPPET
fi

# 3. Sign in, unless already signed in.
if gh auth status >/dev/null 2>&1; then
  if [[ -n "${GH_TOKEN:-}" ]]; then
    skip "gh auth login — already signed in as you via your GH_TOKEN secret"
  else
    skip "gh auth login — already signed in as you earlier in this Codespace"
  fi
else
  run "gh auth login --hostname github.com --git-protocol https --web --clipboard=false --no-expiring"
  echo "   Authorize in the browser/code prompt, then come back here."
  # NODE_NO_WARNINGS hides a deprecation warning from the browser opener.
  NODE_NO_WARNINGS=1 gh auth login --hostname github.com --git-protocol https --web --clipboard=false --no-expiring
fi

# 3b. Make `git push` authenticate as the student from the Source Control
#     panel too. The panel's git still carries the built-in token, and a gh
#     credential helper would hand that over, so the student's token goes in
#     git's credential store file, which ignores environment variables, and
#     the store becomes the only helper.
#
#     Skipped when a GH_TOKEN secret and a `gh auth git-credential` helper
#     are both present: gh then answers with GH_TOKEN even in the panel.
#     Either one alone is not enough. The helper can sit under
#     credential.helper or credential.https://github.com.helper.
if [[ -n "${GH_TOKEN:-}" ]] && git config --get-regexp '^credential\.(https://github\.com/?\.)?helper$' 2>/dev/null | grep -q 'gh auth git-credential'; then
  skip "git config credential.helper — your gitconfig already sends git to gh, and gh has your GH_TOKEN"
else
  token="$(gh auth token)"
  # An earlier run may already have saved this token.
  if [[ -f "$HOME/.git-credentials" ]] \
     && grep -qF "x-access-token:${token}@github.com" "$HOME/.git-credentials" \
     && git config --global --get-all credential.helper 2>/dev/null | grep -qx 'store'; then
    skip "git config credential.helper — your token is already saved in ~/.git-credentials"
  else
    run "git config --global credential.helper store   (saves your token in ~/.git-credentials so the Sync button pushes as you; see --help)"
    git config --global --replace-all credential.helper ""    # clear inherited (Codespaces) helpers
    git config --global --add         credential.helper store
    printf 'https://x-access-token:%s@github.com\n' "$token" > "$HOME/.git-credentials"
    chmod 600 "$HOME/.git-credentials"
  fi
fi

# 4. Create the repo, or clone it if it exists.
created=false
cd /workspaces
if [[ -d "$dir/.git" ]]; then
  skip "gh repo create/clone — /workspaces/$dir is already here"
elif gh repo view "$remote" >/dev/null 2>&1; then
  run "gh repo clone $remote $dir   ('$remote' already exists on GitHub)"
  gh repo clone "$remote" "$dir"
elif [[ "$repo" == */* ]]; then
  # Do not try to create a repo under someone else's account.
  echo "→ '$remote' not found, and we won't create a repo under '${repo%%/*}'." >&2
  exit 1
else
  run "gh repo create $remote --public --clone"
  gh repo create "$remote" --public --clone
  created=true
fi

# 4b. A repo created just now gets AGENTS.md, uncommitted: it goes in with
#     the student's first commit. A failed copy must not stop the rest.
if $created; then
  agents="/workspaces/$dir/AGENTS.md"
  if $clean; then
    skip "AGENTS.md — you asked for a repo without it (--clean)"
  elif [[ ! -e "$agents" ]]; then
    if cp "$script_dir/student-AGENTS.md" "$agents" 2>/dev/null; then
      run "cp codespace-starter/.devcontainer/student-AGENTS.md $dir/AGENTS.md   (added AGENTS.md: it tells AI tools how to work with you; --clean skips it)"
    else
      echo "⚠ Could not add AGENTS.md to /workspaces/$dir. Everything else is set up." >&2
    fi
  fi
fi

# 5. Record that the student has a repo, so the welcome banner stops.
echo "$dir" > "$marker"

# 6. Switch the Explorer to the new repo. Best-effort; File > Open Folder is
#    the manual way.
if command -v code >/dev/null 2>&1; then
  code -r "/workspaces/$dir" >/dev/null 2>&1 || true
fi

# 6b. Say what is connected to what. The URL comes from git and is reduced
#     to a plain https://github.com/<owner>/<repo>: an existing clone's
#     remote may contain a token, which must not be printed.
origin="$(git -C "/workspaces/$dir" remote get-url origin 2>/dev/null || true)"
origin="${origin%.git}"
origin="$(printf '%s' "$origin" | sed -E 's#^[a-z+]+://[^@/]*@#https://#; s#^git@([^:]+):#https://\1/#')"
printf '\n   ✅  Connected: /workspaces/%s%s\n\n' "$dir" "${origin:+  →  ${origin}}"

# 7. Put this terminal in the repo too, by replacing the shell with one
#    started there; a script cannot change its parent's directory. Must be
#    last: exec does not return.
if [[ -t 1 ]]; then
  cd "/workspaces/$dir"
  exec bash
fi
