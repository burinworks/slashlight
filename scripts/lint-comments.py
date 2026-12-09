#!/usr/bin/env python3
import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINE = ROOT / ".comment-baseline.json"
EXCLUDE = ("site/assets/",)
SLASH = {".swift", ".js", ".css"}
HASH = {".sh", ".py", ".yml", ".yaml"}
HTML = {".html"}
ALLOWED = [
    re.compile(r"^#!"),
    re.compile(r"^// swift-tools-version"),
    re.compile(r"^# v\d+(\.\d+)*$"),
]


def allowed(text):
    return any(p.search(text) for p in ALLOWED)


def slash_comments(src, ext):
    out = []
    i, line, n = 0, 1, len(src)
    swift = ext == ".swift"
    while i < n:
        c = src[i]
        if c == "\n":
            line += 1
            i += 1
        elif src.startswith("//", i) and not (ext == ".css"):
            j = src.find("\n", i)
            j = n if j < 0 else j
            out.append((line, line, src[i:j]))
            i = j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            end = line + src.count("\n", i, j)
            out.append((line, end, src[i:j]))
            line = end
            i = j
        elif swift and (c == '"' or (c == "#" and re.match(r'#+"', src[i:]))):
            hashes = len(re.match(r"#*", src[i:]).group(0))
            k = i + hashes
            triple = src.startswith('"""', k)
            close = '"""' if triple else '"'
            close += "#" * hashes
            k += 3 if triple else 1
            while k < n and not src.startswith(close, k):
                if src[k] == "\\" and hashes == 0:
                    k += 1
                elif src[k] == "\n" and not triple:
                    break
                k += 1
            k = min(n, k + len(close))
            line += src.count("\n", i, k)
            i = k
        elif not swift and c in "\"'`":
            k = i + 1
            while k < n and src[k] != c:
                if src[k] == "\\":
                    k += 1
                elif src[k] == "\n" and c != "`":
                    break
                k += 1
            k = min(n, k + 1)
            line += src.count("\n", i, k)
            i = k
        else:
            i += 1
    return out


HEREDOC = re.compile(r"<<-?\s*['\"]?([A-Za-z_][A-Za-z0-9_]*)['\"]?")


def hash_comments(src, ext):
    out = []
    lines = src.split("\n")
    shell = ext == ".sh"
    heredoc = None
    py_triple = None
    for no, text in enumerate(lines, 1):
        if heredoc:
            if text.strip() == heredoc:
                heredoc = None
            continue
        if py_triple:
            if py_triple in text:
                py_triple = None
            continue
        quote = None
        k = 0
        while k < len(text):
            ch = text[k]
            if quote:
                if ch == "\\" and quote != "'":
                    k += 1
                elif ch == quote:
                    quote = None
            elif ext == ".py" and text.startswith(('"""', "'''"), k):
                q = text[k:k + 3]
                if text.find(q, k + 3) < 0:
                    py_triple = q
                    break
                k = text.find(q, k + 3) + 2
            elif ch in "\"'":
                quote = ch
            elif ch == "#" and (k == 0 or text[k - 1] in " \t"):
                out.append((no, no, text[k:].rstrip()))
                break
            k += 1
        if shell and not heredoc:
            m = HEREDOC.search(text.split("#", 1)[0] if out and out[-1][0] == no else text)
            if m:
                heredoc = m.group(1)
    return out


def html_comments(src):
    out = []
    for m in re.finditer(r"<!--.*?-->", src, re.S):
        start = src.count("\n", 0, m.start()) + 1
        out.append((start, start + m.group(0).count("\n"), m.group(0)))
    return out


def comments(path):
    ext = path.suffix
    src = path.read_text(encoding="utf-8", errors="replace")
    if ext in SLASH:
        found = slash_comments(src, ext)
    elif ext in HASH:
        found = hash_comments(src, ext)
    elif ext in HTML:
        found = html_comments(src)
    else:
        return []
    return [c for c in found if not allowed(c[2].strip())]


def tracked():
    names = subprocess.check_output(["git", "ls-files"], cwd=ROOT, text=True).split("\n")
    exts = SLASH | HASH | HTML
    return [n for n in names if n and Path(n).suffix in exts and not n.startswith(EXCLUDE) and (ROOT / n).exists()]


def counts():
    result = {}
    for name in tracked():
        lines = sum(end - start + 1 for start, end, _ in comments(ROOT / name))
        if lines:
            result[name] = lines
    return result


def main():
    ap = argparse.ArgumentParser(description="No comments in code. Existing ones are grandfathered in .comment-baseline.json and may only go down.")
    ap.add_argument("--update", action="store_true", help="rewrite the baseline to the current counts (only lowers it)")
    ap.add_argument("--list", nargs="*", metavar="FILE", help="print every comment, optionally only in FILEs")
    args = ap.parse_args()

    if args.list is not None:
        for name in args.list or tracked():
            for start, end, text in comments(ROOT / name):
                print(f"{name}:{start}-{end}: {text.splitlines()[0][:120]}")
        return 0

    now = counts()
    base = json.loads(BASELINE.read_text()) if BASELINE.exists() else {}

    if args.update:
        if not BASELINE.exists():
            base = now
        grown = {f: c for f, c in now.items() if c > base.get(f, 0)}
        if grown:
            for f, c in sorted(grown.items()):
                print(f"refusing to raise the baseline: {f} has {c} comment lines (baseline {base.get(f, 0)})")
            return 1
        BASELINE.write_text(json.dumps(dict(sorted(now.items())), indent=2) + "\n")
        print(f"baseline: {sum(now.values())} comment lines in {len(now)} files")
        return 0

    failed = False
    for f in sorted(set(now) | set(base)):
        have, allowed_lines = now.get(f, 0), base.get(f, 0)
        if have > allowed_lines:
            failed = True
            print(f"::error file={f}::{f}: {have} comment lines, baseline allows {allowed_lines}. "
                  "Delete the comment: put the why in an ADR, the hack in an issue (see /delete-comment).")
        elif have < allowed_lines:
            failed = True
            print(f"{f}: {have} comment lines, baseline still says {allowed_lines}. "
                  "Run scripts/lint-comments.py --update and commit .comment-baseline.json.")
    if not failed:
        print(f"comments: {sum(now.values())} grandfathered lines in {len(now)} files, none new")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
