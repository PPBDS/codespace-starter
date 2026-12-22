"""Read devcontainer.json (JSON with comments) and write what a Codespace
applies from it: the editor settings, the extension list, onCreateCommand."""
import json
import sys


def strip_jsonc(text):
    out, i, n, in_str = [], 0, len(text), False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if c == "\\":
                out.append(text[i + 1]); i += 1
            elif c == '"':
                in_str = False
        elif c == '"':
            in_str = True; out.append(c)
        elif text.startswith("//", i):
            while i < n and text[i] != "\n":
                i += 1
            continue
        elif text.startswith("/*", i):
            i = text.index("*/", i) + 2
            continue
        else:
            out.append(c)
        i += 1
    s = "".join(out)
    # Trailing commas.
    import re
    return re.sub(r",(\s*[}\]])", r"\1", s)


src, dst = sys.argv[1], sys.argv[2]
d = json.loads(strip_jsonc(open(src).read()))
vs = d.get("customizations", {}).get("vscode", {})
ws = "/workspaces/codespace-starter"
cmd = d.get("onCreateCommand") or ""
json.dump({
    "image": d.get("image"),
    "settings": vs.get("settings", {}),
    "extensions": vs.get("extensions", []),
    "onCreateCommand": cmd.replace("${containerWorkspaceFolder}", ws) if isinstance(cmd, str) else "",
}, open(dst, "w"), indent=2)
print(f'{len(vs.get("settings", {}))} settings, {len(vs.get("extensions", []))} extensions')
