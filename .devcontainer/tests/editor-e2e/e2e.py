"""Drive VS Code in a headless browser and check what a student sees.

Run by run.sh. Every check prints OK or FAIL; any FAIL exits 1. Screenshots
and the lists of tabs and notifications go to --out for the workflow artifact.
"""
import argparse
import json
import re
import sys
import time

from playwright.sync_api import sync_playwright

p = argparse.ArgumentParser()
p.add_argument("--url", required=True)
p.add_argument("--out", required=True)
p.add_argument("--sess-revision", default="")
args = p.parse_args()

failures = []


def ok(msg):
    print(f"OK   {msg}", flush=True)


def fail(msg):
    print(f"FAIL {msg}", flush=True)
    failures.append(msg)


def tabs(page):
    """Labels of every open editor tab."""
    return page.evaluate(
        "() => [...document.querySelectorAll('.tabs-container .tab')]"
        ".map(t => t.getAttribute('aria-label') || t.textContent)"
    )


def notifications(page):
    """Text of every notification, shown or in the notification centre."""
    return page.evaluate(
        "() => [...document.querySelectorAll("
        "'.notifications-toasts .notification-list-item, .notifications-center .notification-list-item')]"
        ".map(n => n.textContent)"
    )


def status_bar(page):
    return page.evaluate(
        "() => [...document.querySelectorAll('.statusbar-item')].map(s => s.textContent).filter(Boolean)"
    )


def terminal_text(page):
    """What the active terminal shows."""
    return page.evaluate(
        "() => [...document.querySelectorAll('.terminal-wrapper.active .xterm-rows > div')]"
        ".map(r => r.textContent).join('\\n').replace(/\\s+$/, '')"
    )


def shot(page, name):
    page.screenshot(path=f"{args.out}/{name}.png")


def command(page, text):
    """Run a command from the Command Palette."""
    page.keyboard.press("F1")
    box = page.locator(".quick-input-widget input")
    box.wait_for(state="visible", timeout=15000)
    box.fill(">" + text)
    page.locator(".quick-input-list .monaco-list-row").first.wait_for(timeout=15000)
    time.sleep(0.5)
    first = page.locator(".quick-input-list .monaco-list-row").first.text_content()
    page.keyboard.press("Enter")
    return first


def wait_for_tab(page, pattern, seconds):
    end = time.time() + seconds
    while time.time() < end:
        hit = [t for t in tabs(page) if re.search(pattern, t, re.I)]
        if hit:
            return hit[0]
        time.sleep(1)
    return None


def type_in_terminal(page, line):
    page.locator(".terminal-wrapper.active .xterm").first.click()
    time.sleep(0.5)
    page.keyboard.type(line, delay=20)
    page.keyboard.press("Enter")


seen = []  # every notification text ever seen

def run(page):
    page.goto(args.url)
    page.locator(".monaco-workbench").wait_for(timeout=120000)

    # Trust the folder, as students do, then reload so the checks see a
    # normal trusted start. (Trust is a browser-side setting; nothing in the
    # image can preset it.)
    page.locator(".statusbar-item", has_text="Restricted Mode").first.click(timeout=30000)
    editor = page.locator(".workspace-trust-editor")
    editor.wait_for(timeout=30000)
    time.sleep(2)
    shot(page, "0-trust")
    print("trust editor buttons:", editor.locator(".monaco-button").all_text_contents())
    editor.locator(".monaco-button").filter(has_text=re.compile(r"^\s*Trust\s*$")).first.click(timeout=30000)
    time.sleep(3)
    page.reload()
    page.locator(".monaco-workbench").wait_for(timeout=120000)

    # Let start-up finish: extensions activate, any Welcome tab opens.
    time.sleep(40)
    seen.extend(notifications(page))
    shot(page, "1-started")
    open_tabs = tabs(page)
    print("tabs after start-up:", open_tabs)
    welcome = [t for t in open_tabs if re.search(r"welcome|get started|walkthrough", t, re.I)]
    if welcome:
        fail(f"a Welcome tab is open: {welcome}")
    else:
        ok("no Welcome tab")

    # The R Tutorials panel lists the course packages.
    icon = page.locator(".activitybar .action-item a[aria-label*='R Tutorials']").first
    if icon.count() == 0:
        fail("no R Tutorials icon in the Activity Bar")
    else:
        icon.click()
        time.sleep(8)
        rows = page.evaluate(
            "() => [...document.querySelectorAll('.sidebar .monaco-list-row')].map(r => r.getAttribute('aria-label') || r.textContent)"
        )
        print("R Tutorials panel:", rows)
        shot(page, "1a-tutorials")
        missing = [p for p in ("techne.tutorials", "openintro.modern") if not any(p in r for r in rows)]
        if missing:
            fail(f"the R Tutorials panel does not list {missing}")
        else:
            ok("the R Tutorials panel lists techne.tutorials and openintro.modern")

    # A first terminal: the launcher's banner, and nothing from GitHub.
    command(page, "Terminal: Create New Terminal")
    page.locator(".terminal-wrapper.active .xterm").first.wait_for(timeout=60000)
    time.sleep(8)
    text = terminal_text(page)
    shot(page, "1b-terminal")
    print("first terminal:\n" + text)
    if "YOUR CODESPACE IS READY" in text:
        ok("the first terminal shows the launcher's banner")
    else:
        fail("the first terminal does not show the launcher's banner")
    if re.search(r"Welcome to Codespaces|custom image defined", text):
        fail("the first terminal shows GitHub's first-run notice")
    else:
        ok("no first-run notice from GitHub")

    # quarto create opens no window or tab.
    before, tabs_before = len(page.context.pages), tabs(page)
    type_in_terminal(page, "cd /tmp && quarto create project default qtest && cd -")
    end = time.time() + 60
    while time.time() < end and "Created qtest.qmd" not in terminal_text(page):
        time.sleep(1)
    time.sleep(8)
    shot(page, "1c-quarto")
    if "Created qtest.qmd" not in terminal_text(page):
        fail("quarto create did not create the project:\n" + terminal_text(page)[-400:])
    elif len(page.context.pages) != before or tabs(page) != tabs_before:
        fail(f"quarto create opened something: {len(page.context.pages) - before} new window(s), tabs {tabs(page)}")
    else:
        ok("quarto create opened no window or tab")

    # An R terminal with an attached session.
    picked = command(page, "R: Create R Terminal")
    print("command palette picked:", picked)
    attached = []
    end = time.time() + 90
    while time.time() < end and not attached:
        time.sleep(2)
        attached = [s for s in status_bar(page) if re.search(r"^R\b.*:\s*\d+", s)]
    shot(page, "2-r-terminal")
    print("R terminal:\n" + terminal_text(page))
    print("status bar:", status_bar(page))
    seen.extend(notifications(page))
    if attached:
        ok(f"R session attached: {attached[0]!r}")
    else:
        fail("no R session attached within 90 s (the status bar says so)")

    type_in_terminal(page, "plot(1:10)")
    plot_tab = wait_for_tab(page, r"plot", 60)
    shot(page, "3-plot")
    if plot_tab:
        ok(f"plot(1:10) opened the plot viewer: {plot_tab!r}")
    else:
        fail(f"plot(1:10) opened no plot viewer; tabs: {tabs(page)}")
    seen.extend(notifications(page))

    type_in_terminal(page, "?mean")
    help_tab = wait_for_tab(page, r"help", 60)
    shot(page, "4-help")
    print("R terminal:\n" + terminal_text(page))
    if help_tab:
        ok(f"?mean opened the help viewer: {help_tab!r}")
    else:
        fail(f"?mean opened no help viewer; tabs: {tabs(page)}")

    type_in_terminal(page, "View(mtcars)")
    data_tab = wait_for_tab(page, r"mtcars", 60)
    shot(page, "4b-data-viewer")
    print("R terminal:\n" + terminal_text(page))
    if data_tab:
        ok(f"View(mtcars) opened the data viewer: {data_tab!r}")
    else:
        fail(f"View(mtcars) opened no data viewer; tabs: {tabs(page)}")
    seen.extend(notifications(page))

    # A second R terminal, from the terminal profile (the "+" menu), must
    # take the keyboard: typing without a click has to land in it, not in
    # the first R terminal.
    command(page, "Terminal: Create New Terminal (With Profile)")
    box = page.locator(".quick-input-widget input")
    box.wait_for(state="visible", timeout=15000)
    box.fill("R Terminal")
    page.locator(".quick-input-list .monaco-list-row").first.wait_for(timeout=15000)
    time.sleep(0.5)
    print("profile picked:", page.locator(".quick-input-list .monaco-list-row").first.text_content())
    page.keyboard.press("Enter")
    time.sleep(20)
    page.keyboard.type("1 + 41", delay=20)
    page.keyboard.press("Enter")
    time.sleep(3)
    shot(page, "4c-profile-terminal")
    text = terminal_text(page)
    print("R terminal from the profile:\n" + text)
    if "[1] 42" in text and "View(mtcars)" not in text:
        ok("an R terminal opened from the profile takes the keyboard")
    else:
        fail("an R terminal opened from the profile did not take the keyboard")
    seen.extend(notifications(page))
    bar = status_bar(page)

    # Open the notification centre so dismissed toasts are counted too.
    command(page, "Notifications: Show Notifications")
    time.sleep(2)
    seen.extend(notifications(page))
    shot(page, "5-notifications")
    notes = sorted(set(seen))
    print("notifications:", json.dumps(notes, indent=1))
    asks = [n for n in notes if re.search(r"\bsess\b", n, re.I)]
    if asks:
        fail(f"a notification mentions sess: {asks}")
    else:
        ok("no notification about sess")
    installs = [n for n in notes if re.search(r"install|update|reload|restart", n, re.I)]
    if installs:
        fail(f"a notification asks to install, update or reload: {installs}")
    else:
        ok("no notification asks to install, update or reload")

    json.dump({"tabs": tabs(page), "notifications": notes, "status_bar": bar},
              open(f"{args.out}/editor-state.json", "w"), indent=2)


with sync_playwright() as pw:
    browser = pw.chromium.launch()
    page = browser.new_context(viewport={"width": 1500, "height": 950}).new_page()
    try:
        run(page)
    except Exception:
        shot(page, "failure")
        raise
    finally:
        browser.close()

if failures:
    print(f"\n{len(failures)} check(s) failed")
    sys.exit(1)
print("\nEDITOR TESTS PASSED")
