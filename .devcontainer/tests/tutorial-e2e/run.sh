#!/usr/bin/env bash
# Tutorial end-to-end test, run inside the pinned student image
# (.github/workflows/tutorial-e2e.yml). It does what a student does with one
# tutorial, without the VS Code window:
#
#   1. learnr2::run_tutorial() serves the tutorial.
#   2. A headless browser fills the student form, answers every question and
#      downloads the answers                                      -> A.json
#   3. The last few answers are blanked, as an unfinished file    -> P.json
#   4. learnr2::load_tutorial(P.json) writes its restore page.
#   5. A fresh browser opens that page, finishes, downloads       -> B.json
#   6. A fresh browser uses the page's "Load Answers" button with A.json and
#      downloads again                                            -> C.json
#   7. learnr2::check_submission() checks every file's fingerprint, and that
#      B and C say they were loaded from A.
#
# A student cannot download a partial file (each Continue waits for the
# answers above it), so the unfinished file is made by blanking.
#
# Runs as root in a container job. Locally:
#   docker run --rm -v "$PWD":/w -w /w ghcr.io/ppbds/devcontainer:<pin> \
#     bash .devcontainer/tests/tutorial-e2e/run.sh
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
out="${TUTORIAL_E2E_OUT:-/tmp/tutorial-e2e}"
# The image pre-renders every tutorial here; learnr2 reuses a current render.
root="${TUTORIAL_E2E_CACHE:-/home/rstudio/.cache/R/learnr2}"
pkg="${TUTORIAL_E2E_PACKAGE:-techne.tutorials}"
name="${TUTORIAL_E2E_TUTORIAL:-orientation}"
leave="${TUTORIAL_E2E_LEAVE:-3}"
playwright_version="${PLAYWRIGHT_VERSION:-1.64.1}"
port=7446
url="http://127.0.0.1:$port/$pkg/$name/"

mkdir -p "$out"
step() { printf '\n== %s\n' "$*"; }

step "Playwright $playwright_version + Chromium"
venv=/tmp/tutorial-e2e-venv
uv venv -q --python /usr/bin/python3 "$venv"
uv pip install -q --python "$venv/bin/python" "playwright==$playwright_version"
# --with-deps runs apt-get for Chromium's libraries. The image ships no
# package lists, so refresh them first, with retries.
for attempt in 1 2 3; do
  if apt-get update -qq >>"$out/playwright-install.log" 2>&1; then break; fi
  echo "apt-get update failed (attempt $attempt); retrying"; sleep 15
done
installed=false
for attempt in 1 2; do
  if "$venv/bin/playwright" install --with-deps chromium >>"$out/playwright-install.log" 2>&1; then installed=true; break; fi
  echo "playwright install failed (attempt $attempt)"; sleep 15
done
if [ "$installed" != true ]; then
  tail -40 "$out/playwright-install.log"
  exit 1
fi
py="$venv/bin/python"

if [ -n "${TUTORIAL_E2E_LEARNR2:-}" ]; then
  # workflow_dispatch input "learnr2": install a learnr2 from GitHub over the
  # baked one, to test a version the image does not ship yet.
  step "Installing learnr2 from $TUTORIAL_E2E_LEARNR2 over the baked copy (development knob)"
  Rscript -e "pak::pkg_install('$TUTORIAL_E2E_LEARNR2', ask = FALSE)" >"$out/learnr2-install.log" 2>&1 \
    || { tail -30 "$out/learnr2-install.log"; exit 1; }
fi

step "learnr2 in this image"
learnr2_version="$(Rscript -e "cat(as.character(utils::packageVersion('learnr2')))")"
has_load="$(Rscript -e "cat(if (exists('load_tutorial', asNamespace('learnr2'))) 'yes' else 'no')")"
echo "learnr2 $learnr2_version, load_tutorial(): $has_load"
legacy=()
if [ "$has_load" != yes ]; then
  # The restore steps need learnr2 >= 0.1.3.9013. On an older one only the
  # answer-and-download half runs, and the run passes with a warning.
  echo "::warning title=tutorial-e2e: restore steps skipped::image bakes learnr2 $learnr2_version, which has no load_tutorial(); only the answer-and-download half ran. The next image release (learnr2 >= 0.1.3.9013) enables the restore steps."
  legacy=(--legacy)
fi

# open = TRUE makes run_tutorial() serve and block under Rscript; the
# browser option swallows the open-a-tab step.
step "Serve $pkg/$name on :$port with learnr2::run_tutorial() (browser suppressed)"
Rscript -e "options(browser = function(url) message('browser suppressed; would open ', url)); learnr2::run_tutorial('$name', package = '$pkg', output_dir = '$root', open = TRUE)" \
  >"$out/server.log" 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
# A stale render means a Quarto render first, which can take minutes.
for _ in $(seq 1 120); do
  if curl -fsS -o /dev/null "$url"; then break; fi
  if ! kill -0 "$server" 2>/dev/null; then
    echo "the learnr2 server exited before serving:"; cat "$out/server.log"; exit 1
  fi
  sleep 5
done
curl -fsS -o /dev/null "$url" || { echo "no answer from $url after 10 minutes:"; cat "$out/server.log"; exit 1; }
grep -E 'as rendered|Rendering|Opening' "$out/server.log" || true

step "1. A student answers every question and downloads (A.json)"
"$py" "$here/e2e.py" --package "$pkg" --tutorial "$name" --shots "$out" "${legacy[@]}" \
  full --url "$url" --out "$out/A.json"

if [ "$has_load" != yes ]; then
  printf '\nTUTORIAL E2E OK (answer + download only): %s/%s on learnr2 %s; restore steps skipped, see the warning above.\n' "$pkg" "$name" "$learnr2_version"
  exit 0
fi

step "2. Blank the last $leave answers to make an unfinished file (P.json)"
"$py" "$here/e2e.py" partial --answers "$out/A.json" --out "$out/P.json" --leave "$leave"

step "3. learnr2::load_tutorial(P.json) writes the restore page"
restore="$(Rscript -e "cat(learnr2::load_tutorial('$out/P.json', output_dir = '$root', open = FALSE))" 2>"$out/load_tutorial.log")"
cat "$out/load_tutorial.log"
grep -q '^Restored [0-9]* answer' "$out/load_tutorial.log" || { echo "load_tutorial() did not report restoring anything"; exit 1; }
if grep -qi 'warning' "$out/load_tutorial.log"; then echo "load_tutorial() warned; see above"; exit 1; fi
case "$restore" in
  "$root"/*) ;;
  *) echo "restore page '$restore' is outside the served root '$root'"; exit 1 ;;
esac
restore_url="http://127.0.0.1:$port/${restore#"$root"/}"
curl -fsS -o /dev/null "$restore_url" || { echo "restore page not served at $restore_url"; exit 1; }

step "4. Fresh browser opens the restore page, finishes the last $leave, downloads (B.json)"
"$py" "$here/e2e.py" --package "$pkg" --tutorial "$name" --shots "$out" \
  finish --restore-url "$restore_url" --tutorial-url "$url" \
  --answers "$out/A.json" --partial "$out/P.json" --out "$out/B.json"

step "5. Fresh browser uses the page's Load Answers button with A.json, downloads (C.json)"
"$py" "$here/e2e.py" --package "$pkg" --tutorial "$name" --shots "$out" \
  load --url "$url" --answers "$out/A.json" --out "$out/C.json"

step "6. learnr2::check_submission() on A, B and C"
Rscript -e "
a <- learnr2::check_submission('$out/A.json')
stopifnot(identical(a\$fingerprint, 'valid'), is.null(a\$loaded_from), identical(a\$name, 'Test Student'))
for (f in c('$out/B.json', '$out/C.json')) {
  r <- learnr2::check_submission(f)
  stopifnot(identical(r\$fingerprint, 'valid'), !is.null(r\$loaded_from), identical(r\$name, 'Test Student'))
}
cat('check_submission: A fresh and valid; B and C valid and loaded from A\n')
"

printf '\nTUTORIAL E2E OK: %s/%s (files in %s)\n' "$pkg" "$name" "$out"
