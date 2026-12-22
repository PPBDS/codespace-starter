#!/usr/bin/env bash
#
# Tests for connect-repo.sh's decisions: which steps run and which print
# "skipped:", for a student with a dotfiles repo and a GH_TOKEN secret, for a
# student with neither, and for a second run.
#
# GitHub is never contacted: `gh` and `code` are stand-ins on PATH, and HOME
# is a throwaway folder. Needs a writable /workspaces, so it runs in CI
# (.github/workflows/launcher-tests.yml), as root in the student image.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # .devcontainer
fails=0
fail() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }
ok()   { echo "  ok: $*"; }

work="$(mktemp -d)"
repo="connect-repo-test-$$"
mkdir -p /workspaces
trap 'rm -rf "$work" "/workspaces/$repo"' EXIT

# Stand-in gh: signed in when GH_TOKEN is set or `gh auth login` has run;
# "creates" and "clones" a repo with git init. Every call is logged.
mkdir -p "$work/bin"
cat > "$work/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GH_STUB_DIR/calls"
case "${1:-} ${2:-}" in
  "auth status") [[ -n "${GH_TOKEN:-}" || -f "$GH_STUB_DIR/signed-in" ]] ;;
  "auth login")  touch "$GH_STUB_DIR/signed-in" ;;
  "auth token")  echo "${GH_TOKEN:-token-from-login}" ;;
  "repo view")   [[ -f "$GH_STUB_DIR/repo-exists" ]] ;;
  "repo create") git init -q "$3" ;;
  "repo clone")  git init -q "$4" ;;
  *)             exit 1 ;;
esac
STUB
printf '#!/usr/bin/env bash\nexit 0\n' > "$work/bin/code"
chmod +x "$work/bin/gh" "$work/bin/code"

# connect <home> [VAR=value ...]: run connect-repo with that HOME and only
# the named variables; output lands in $out.
connect() {
  local home="$1"; shift
  mkdir -p "$home"
  out="$(env -i PATH="$work/bin:$PATH" HOME="$home" GH_STUB_DIR="$home" \
         GITHUB_TOKEN=built-in-token "$@" \
         bash "$here/connect-repo.sh" "$repo" 2>&1)" || fail "connect-repo exited non-zero: $out"
}
skipped() { grep -c '^→ skipped:' <<<"$out" || true; }
has()     { grep -qF -- "$1" <<<"$out"; }
expect()  { if has "$1"; then ok "$2"; else fail "$2 — output was: $out"; fi; }
refute()  { if has "$1"; then fail "$2 — output was: $out"; else ok "$2"; fi; }

# ---- dotfiles + GH_TOKEN secret: nothing to set up ------------------------
home="$work/dotfiles"
mkdir -p "$home"
HOME="$home" git config --global credential.https://github.com.helper '!gh auth git-credential'
connect "$home" GH_TOKEN=secret-token
if [[ "$(skipped)" -eq 3 ]]; then ok "dotfiles: exactly three steps skipped"; else fail "dotfiles: $(skipped) steps skipped, expected 3: $out"; fi
expect "skipped: unset GITHUB_TOKEN"              "dotfiles: unset GITHUB_TOKEN skipped"
expect "skipped: gh auth login"                   "dotfiles: sign-in skipped"
expect "skipped: git config credential.helper"    "dotfiles: credential store skipped"
expect "→ gh repo create $repo --public --clone"  "dotfiles: repo created"
expect "Connected: /workspaces/$repo"             "dotfiles: ends with the Connected line"
refute "secret-token"                             "dotfiles: the token is never printed"
if [[ ! -e "$home/.git-credentials" && ! -e "$home/.config/codespace-starter/bashrc.d/30-github-token.sh" ]]; then
  ok "dotfiles: no credentials file and no unset-token snippet written"
else
  fail "dotfiles: wrote ~/.git-credentials or the unset-token snippet"
fi
if grep -q '^auth login' "$home/calls"; then fail "dotfiles: gh auth login was run"; else ok "dotfiles: gh auth login not run"; fi
if [[ "$(cat "$home/.config/codespace-starter/student-repo")" == "$repo" ]]; then
  ok "dotfiles: marker written"
else
  fail "dotfiles: marker missing"
fi
# The new repo holds nothing the student did not put there.
if [[ -z "$(find "/workspaces/$repo" -mindepth 1 -maxdepth 1 ! -name .git)" ]]; then
  ok "dotfiles: the new repo is empty"
else
  fail "dotfiles: connect-repo put files in the new repo: $(ls -A "/workspaces/$repo")"
fi
rm -rf "/workspaces/$repo"

# ---- neither: every step runs --------------------------------------------
home="$work/fresh"
connect "$home"
if [[ "$(skipped)" -eq 0 ]]; then ok "fresh: nothing skipped"; else fail "fresh: $(skipped) steps skipped, expected 0: $out"; fi
expect "→ unset GITHUB_TOKEN"                          "fresh: unset GITHUB_TOKEN printed"
expect "→ gh auth login --hostname github.com"         "fresh: sign-in printed"
expect "→ git config --global credential.helper store" "fresh: credential store printed"
expect "→ gh repo create $repo --public --clone"       "fresh: repo created"
refute "token-from-login"                              "fresh: the token is never printed"
if grep -qxF 'https://x-access-token:token-from-login@github.com' "$home/.git-credentials" \
   && [[ "$(stat -c %a "$home/.git-credentials")" == "600" ]] \
   && [[ "$(HOME="$home" git config --global --get-all credential.helper | tail -1)" == "store" ]]; then
  ok "fresh: token saved in ~/.git-credentials (mode 600), store is the helper"
else
  fail "fresh: ~/.git-credentials, its mode, or credential.helper is wrong"
fi
if grep -qx 'unset GITHUB_TOKEN' "$home/.config/codespace-starter/bashrc.d/30-github-token.sh"; then
  ok "fresh: unset-token snippet written for new terminals"
else
  fail "fresh: unset-token snippet missing"
fi

# ---- second run: sign-in, credentials and repo are already done -----------
connect "$home"
if [[ "$(skipped)" -eq 3 ]]; then ok "re-run: exactly three steps skipped"; else fail "re-run: $(skipped) steps skipped, expected 3: $out"; fi
expect "skipped: gh auth login"                 "re-run: sign-in skipped"
expect "skipped: git config credential.helper"  "re-run: credential store skipped"
expect "skipped: gh repo create/clone"          "re-run: repo step skipped"
if [[ "$(grep -c '^auth login' "$home/calls")" -eq 1 ]]; then ok "re-run: gh auth login ran once in total"; else fail "re-run: gh auth login ran again"; fi

echo
if [[ "$fails" -gt 0 ]]; then
  echo "$fails connect-repo test(s) failed" >&2
  exit 1
fi
echo "all connect-repo tests passed"
