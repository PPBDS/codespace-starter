#!/usr/bin/env bash
# Editor end-to-end test, run inside the pinned student image
# (.github/workflows/editor-e2e.yml). It starts VS Code's own web server on
# the image's baked extensions, applies the settings and extensions from
# devcontainer.json the way a Codespace does, and drives the editor with a
# headless browser:
#
#   1. The Welcome tab is not open once the window has settled.
#   2. "R: Create R Terminal" attaches an R session.
#   3. plot(1:10) opens the plot viewer and ?mean opens the help viewer.
#   4. No notification asks to install `sess` (or anything else).
#
# This is VS Code in a container, not Codespaces: it cannot catch behaviour
# that only the Codespaces service has. codespace-check.sh covers that side.
#
# Runs as root in a container job; the editor runs as rstudio. Locally:
#   docker run --rm -v "$PWD":/w -w /w ghcr.io/ppbds/devcontainer:<pin> \
#     bash .devcontainer/tests/editor-e2e/run.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../../.." && pwd)"
out="${EDITOR_E2E_OUT:-/tmp/editor-e2e}"
playwright_version="${PLAYWRIGHT_VERSION:-1.64.1}"
port=8765
home=/home/rstudio
data="$home/.vscode-remote"
ws=/workspaces/codespace-starter

mkdir -p "$out"
step() { printf '\n== %s\n' "$*"; }
as_student() { runuser -u rstudio -- env HOME="$home" USER=rstudio "$@"; }

step "Playwright $playwright_version + Chromium"
venv=/tmp/editor-e2e-venv
uv venv -q --python /usr/bin/python3 "$venv"
uv pip install -q --python "$venv/bin/python" "playwright==$playwright_version"
# The image ships no package lists, so refresh them first, with retries.
for attempt in 1 2 3; do
  if apt-get update -qq >>"$out/playwright-install.log" 2>&1; then break; fi
  echo "apt-get update failed (attempt $attempt); retrying"; sleep 15
done
installed=false
for attempt in 1 2; do
  if "$venv/bin/playwright" install --with-deps chromium >>"$out/playwright-install.log" 2>&1; then installed=true; break; fi
  echo "playwright install failed (attempt $attempt)"; sleep 15
done
if [ "$installed" != true ]; then tail -40 "$out/playwright-install.log"; exit 1; fi
py="$venv/bin/python"

step "VS Code web server (latest stable, as students get)"
srv=/opt/vscode-web
mkdir -p "$srv"
curl -fsSL --retry 5 --retry-all-errors --retry-delay 10 -o /tmp/vscode-web.tgz \
  "https://update.code.visualstudio.com/latest/server-linux-x64-web/stable"
tar -xzf /tmp/vscode-web.tgz -C "$srv" --strip-components=1
rm -f /tmp/vscode-web.tgz
python3 -c 'import json,sys; j=json.load(open(sys.argv[1])); print("VS Code", j["version"], j["commit"][:10])' "$srv/product.json"
code_server() { as_student "$srv/bin/code-server" --server-data-dir "$data" "$@"; }

step "Workspace, as a Codespace lays it out"
mkdir -p "$ws"
cp -R "$repo/.devcontainer" "$repo/.vscode" "$ws/" 2>/dev/null || cp -R "$repo/.devcontainer" "$ws/"
chown -R rstudio:rstudio /workspaces

step "devcontainer.json: settings, extensions, onCreateCommand"
"$py" "$here/devcontainer.py" "$ws/.devcontainer/devcontainer.json" "$out/plan.json"
mkdir -p "$data/data/Machine"
# One test-only setting: draw the terminal as text, so the browser script
# and the screenshots can read it.
"$py" -c 'import json,sys; s=json.load(open(sys.argv[1]))["settings"]; s["terminal.integrated.gpuAcceleration"]="off"; json.dump(s, open(sys.argv[2],"w"), indent=2)' \
  "$out/plan.json" "$data/data/Machine/settings.json"
chown -R rstudio:rstudio "$data/data"

have="$(code_server --list-extensions --show-versions | tr '[:upper:]' '[:lower:]')"
"$py" -c 'import json,sys; print("\n".join(json.load(open(sys.argv[1]))["extensions"]))' "$out/plan.json" |
while read -r ext; do
  id="${ext%@*}"; id="$(printf '%s' "$id" | tr '[:upper:]' '[:lower:]')"
  if printf '%s\n' "$have" | grep -q "^$id@"; then
    echo "baked:     $(printf '%s\n' "$have" | grep "^$id@")"
  else
    t0=$(date +%s)
    code_server --install-extension "$ext" >>"$out/extension-install.log" 2>&1
    echo "installed: $ext in $(( $(date +%s) - t0 )) s (not baked)"
  fi
done
code_server --list-extensions --show-versions | tr '[:upper:]' '[:lower:]' > "$out/extensions.txt"
# A versioned entry must end up at exactly that version.
"$py" -c 'import json,sys; print("\n".join(e for e in json.load(open(sys.argv[1]))["extensions"] if "@" in e))' "$out/plan.json" |
while read -r ext; do
  want="$(printf '%s' "$ext" | tr '[:upper:]' '[:lower:]')"
  grep -qx "$want" "$out/extensions.txt" || { echo "FAIL: $want is not installed; found: $(grep "^${want%@*}@" "$out/extensions.txt" || echo nothing)"; exit 1; }
  echo "pinned:    $want"
done

on_create="$("$py" -c 'import json,sys; print(json.load(open(sys.argv[1])).get("onCreateCommand") or "")' "$out/plan.json")"
if [ -n "$on_create" ]; then
  echo "onCreateCommand: $on_create"
  (cd "$ws" && as_student bash -c "$on_create") >"$out/on-create.log" 2>&1 || { cat "$out/on-create.log"; exit 1; }
fi

step "Start the editor"
(cd "$ws" && as_student "$srv/bin/code-server" --host 127.0.0.1 --port "$port" \
    --without-connection-token --accept-server-license-terms --telemetry-level off \
    --server-data-dir "$data" >"$out/server.log" 2>&1) &
for _ in $(seq 1 60); do
  curl -fsS -o /dev/null "http://127.0.0.1:$port/" 2>/dev/null && break
  sleep 1
done
curl -fsS -o /dev/null "http://127.0.0.1:$port/" || { echo "FAIL: the editor did not start"; tail -30 "$out/server.log"; exit 1; }

step "Drive the editor"
# Whatever happens, keep the editor's own logs and the process list.
trap 'ps -eo user,pid,ppid,etime,args > "$out/processes.txt" 2>&1; cp -R "$data/data/logs" "$out/vscode-logs" 2>/dev/null || true' EXIT
"$py" "$here/e2e.py" --url "http://127.0.0.1:$port/?folder=$ws" --out "$out" \
  --sess-revision "$(as_student Rscript -e 'cat(read.dcf(system.file("DESCRIPTION", package = "sess"), "Config/vscode-R/source-revision"))' 2>/dev/null || true)"
