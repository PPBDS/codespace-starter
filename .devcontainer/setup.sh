#!/usr/bin/env bash
#
# One-time setup for a Codespace, run from devcontainer.json's
# onCreateCommand (at prebuild time, so it is done before the first terminal
# opens). Prints nothing a student needs to see.
#
# Everything the starter adds to a student's home directory is in
# ~/.config/codespace-starter:
#   bashrc.d/10-prompt.sh   the short prompt
#   bashrc.d/20-banner.sh   the hook that runs welcome.sh
#   (connect-repo adds 30-github-token.sh and the student-repo marker;
#   welcome.sh adds banner-shown)
# plus one block in ~/.bashrc that sources bashrc.d/*.sh, the `connect-repo`
# command in ~/.local/bin, and Antigravity's settings file. One thing goes
# outside it: a pre-commit hook in the starter's own clone.
#
# No `-e`: each step is best-effort and safe to re-run, and a failure in one
# must not stop the others.
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"   # codespace-starter/.devcontainer
bashrc="$HOME/.bashrc"
state_dir="$HOME/.config/codespace-starter"
bashrc_d="$state_dir/bashrc.d"

# 1. The `connect-repo` command, so it works from any folder. A wrapper, not
#    a symlink: connect-repo.sh finds its own directory from BASH_SOURCE,
#    which a symlink would point at ~/.local/bin.
mkdir -p "$HOME/.local/bin"
printf '#!/usr/bin/env bash\nexec bash %q "$@"\n' "$here/connect-repo.sh" \
  > "$HOME/.local/bin/connect-repo"
chmod +x "$HOME/.local/bin/connect-repo"

mkdir -p "$bashrc_d"

# 2. A short prompt: the current folder name and "$". The default Codespaces
#    prompt rebuilds PS1 on every render through PROMPT_COMMAND, so both are
#    set.
cat > "$bashrc_d/10-prompt.sh" <<'SNIPPET'
# codespace-starter — a short prompt for beginners: the current folder name + $.
PROMPT_COMMAND=''
PS1='\W \$ '
SNIPPET

# 3. The banner hook: an interactive shell with a terminal runs welcome.sh,
#    which decides whether to print. The terminal test (-t 1) matters: the
#    devcontainer tooling starts an invisible interactive shell to read the
#    environment, and without the test that shell used up the banner's one
#    showing. CODESPACE_STARTER_BANNER_FORCE=1 skips the test for CI, which
#    has no terminal.
{
  printf '# codespace-starter — the "your Codespace is ready" banner, shown once (see .devcontainer/welcome.sh).\n'
  # shellcheck disable=SC2016  # the ${…} is meant literally: it is evaluated by the student's shell, not here
  printf 'if [[ $- == *i* && ( -t 1 || -n ${CODESPACE_STARTER_BANNER_FORCE:-} ) && -r %q ]]; then bash %q; fi\n' "$here/welcome.sh" "$here/welcome.sh"
} > "$bashrc_d/20-banner.sh"

# 4. The one block in ~/.bashrc, appended once: source every snippet in
#    bashrc.d, in name order.
if ! grep -qF 'codespace-starter:bashrc.d' "$bashrc" 2>/dev/null; then
  cat >> "$bashrc" <<'BASHRC'

# codespace-starter:bashrc.d — everything codespace-starter adds to your shell,
# one file per thing, in ~/.config/codespace-starter/bashrc.d. Nothing of the
# starter's is below this block; your own additions belong after it.
for __f in "$HOME"/.config/codespace-starter/bashrc.d/*.sh; do
  [[ -r $__f ]] && . "$__f"
done
unset __f
BASHRC
fi

# 5. Antigravity (`agy`) acts without asking permission for each step: a
#    Codespace is disposable, and the prompts slow beginners down. Written
#    only if there is no settings file, so a student's own is never replaced;
#    agy adds its sign-in details to this file later and keeps this line.
agy_settings="$HOME/.gemini/antigravity-cli/settings.json"
if [[ ! -e "$agy_settings" ]]; then
  mkdir -p "$(dirname "$agy_settings")"
  printf '{\n  "toolPermission": "always-proceed"\n}\n' > "$agy_settings"
fi

# 6. No commits in the starter itself. A student who forgets `connect-repo`
#    works here, and on their first push Codespaces would fork this repo into
#    their account. The hook stops the commit and says what to do. Only in a
#    clone of PPBDS's starter, and never over a hook that is already there.
#    (Maintainers: `git commit --no-verify`.)
if git -C "$here" remote get-url origin 2>/dev/null | grep -qiE 'github\.com[:/]PPBDS/codespace-starter(\.git)?$'; then
  hook="$(git -C "$here" rev-parse --absolute-git-dir 2>/dev/null)/hooks/pre-commit"
  if [[ ! -e "$hook" ]]; then
    mkdir -p "$(dirname "$hook")"
    cat > "$hook" <<'HOOK'
#!/bin/sh
# From codespace-starter's .devcontainer/setup.sh.
cat >&2 <<'MESSAGE'

Nothing was committed: this is codespace-starter, not your own repo.
Run `connect-repo <name>` to make or open your repo, move your files there,
and commit again.

MESSAGE
exit 1
HOOK
    chmod +x "$hook"
  fi
fi
