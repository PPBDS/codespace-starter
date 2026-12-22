"""Read devcontainer.json (JSON with comments) and write what a Codespace
applies from it: the editor settings, the extension list, onCreateCommand."""
import json
import sys


def strip_jsonc(text):
    """Drop comments and trailing commas, leaving string contents alone."""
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
        elif c in "}]":
            # A comma before this bracket, with only whitespace between, is trailing.
            k = len(out) - 1
            while k >= 0 and out[k].isspace():
                k -= 1
            if k >= 0 and out[k] == ",":
                del out[k]
            out.append(c)
        else:
            out.append(c)
        i += 1
    return "".join(out)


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
