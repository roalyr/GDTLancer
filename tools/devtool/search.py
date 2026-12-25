"""
Lazy, human-friendly project search backed by `grep` for the DevTool (ctrl+k).

No regex syntax is needed: type plain words (all must match inside the snippet/file) or
"quoted phrases". Results show the enclosing context (function in scripts, heading + paragraph
in docs, [node] / [resource] block in scenes/resources) with highlighted keyword matches.
"""

import os
import re
import shlex
import shutil
import subprocess

from rich.text import Text

from . import tasks

SCOPES = [
    ("all", "All"),
    ("scripts", "Scripts"),
    ("docs", "Docs"),
    ("scenes", "Scenes"),
    ("data", "Data"),
]

SCOPE_SPECS = {
    "all": (["src", "schema", "tools", "docs", "scenes", "database", "README.md", "AGENTS.md"],
            (".gd", ".py", ".gdshader", ".md", ".tscn", ".tres", ".json", ".cfg", ".txt")),
    "scripts": (["src", "schema", "tools"], (".gd", ".py", ".gdshader")),
    "docs": (["docs", "README.md", "AGENTS.md"], (".md",)),
    "scenes": (["scenes"], (".tscn",)),
    "data": (["database", "tools/data"], (".tres", ".json", ".md")),
}

EXCLUDED_DIRS = (".git", ".import", ".dev", "__pycache__", "addons", "renders", "compiled", "drafts")
EXCLUDED_EXTS = (".blend", ".glb", ".png", ".ogg", ".wav", ".ttf", ".otf", ".ico", ".import")

_FUNC_RE = re.compile(r"^\s*(?:static\s+)?(func|def|class)\s+([A-Za-z_][A-Za-z0-9_]*)")
_HEADING_RE = re.compile(r"^(#{1,6})\s+(.+?)\s*$")
_NODE_RE = re.compile(r'^\[node\s+name="([^"]+)"')
_RES_HEADER_RE = re.compile(r"^\[([a-z_]+)(?:\s+.*)?\]$")


def parse_query(text):
    """Splits a lazy query into lowercase literal search tokens (supports 'quoted phrases')."""
    text = (text or "").strip()
    if not text:
        return []
    try:
        raw = shlex.split(text)
    except ValueError:
        raw = text.replace('"', " ").split()
    out = []
    seen = set()
    for token in raw:
        low = token.strip().lower()
        if low and low not in seen:
            seen.add(low)
            out.append(low)
    return out


def _grep_candidates(tokens, paths, exts, root):
    """Uses `grep -r -I -i -F -l` on the longest token to quickly find candidate files."""
    existing = [p for p in paths if os.path.exists(os.path.join(root, p))]
    if not existing:
        return []
    seed = max(tokens, key=len)
    grep_bin = shutil.which("grep")
    if grep_bin:
        cmd = [grep_bin, "-r", "-I", "-i", "-F", "-l"]
        for d in EXCLUDED_DIRS:
            cmd.append("--exclude-dir=" + d)
        for ext in EXCLUDED_EXTS:
            cmd.append("--exclude=*" + ext)
        cmd += ["--", seed] + existing
        try:
            proc = subprocess.run(cmd, cwd=root, capture_output=True, text=True, timeout=15)
            if proc.returncode in (0, 1):
                files = []
                for line in proc.stdout.splitlines():
                    rel = line.strip()
                    if rel.startswith("./"):
                        rel = rel[2:]
                    if rel and (not exts or rel.lower().endswith(exts)):
                        files.append(rel)
                return sorted(set(files))
        except (OSError, subprocess.TimeoutExpired):
            pass
    # Fallback Python walk if grep is unavailable
    found = []
    for base in existing:
        full = os.path.join(root, base)
        if os.path.isfile(full):
            if not exts or base.lower().endswith(exts):
                found.append(base)
            continue
        for dirpath, dirnames, filenames in os.walk(full):
            dirnames[:] = [d for d in dirnames if d not in EXCLUDED_DIRS]
            for fname in filenames:
                if exts and not fname.lower().endswith(exts):
                    continue
                if fname.lower().endswith(EXCLUDED_EXTS):
                    continue
                rel = os.path.relpath(os.path.join(dirpath, fname), root)
                try:
                    with open(os.path.join(dirpath, fname), "r", errors="ignore") as handle:
                        if seed in handle.read().lower():
                            found.append(rel)
                except OSError:
                    continue
    return sorted(set(found))


def _section_for(lines, idx, ext):
    """Returns a friendly enclosing section label (func/def/class, Markdown heading, or [node])."""
    for i in range(idx, -1, -1):
        line = lines[i]
        if ext in (".gd", ".py", ".gdshader"):
            m = _FUNC_RE.match(line)
            if m:
                return "%s %s" % (m.group(1), m.group(2))
        elif ext == ".md":
            m = _HEADING_RE.match(line)
            if m:
                return m.group(2)
        elif ext in (".tscn", ".tres"):
            m = _NODE_RE.match(line)
            if m:
                return "node " + m.group(1)
            rm = _RES_HEADER_RE.match(line)
            if rm and rm.group(1) in ("resource", "sub_resource"):
                return "[%s]" % rm.group(1)
    return ""


def _snippet_bounds(lines, idx, ext):
    """Returns (start, end) exclusive slice bounds for a human-friendly snippet around line `idx`."""
    n = len(lines)
    if ext == ".md":
        start = idx
        while start > 0 and lines[start - 1].strip() != "":
            start -= 1
        end = idx + 1
        while end < n and lines[end].strip() != "":
            end += 1
        if end - start > 14:
            start = max(start, idx - 5)
            end = min(end, idx + 8)
        return start, end
    if ext in (".tscn", ".tres"):
        start = max(0, idx - 3)
        end = min(n, idx + 7)
        for i in range(idx, max(-1, idx - 12), -1):
            if lines[i].startswith("["):
                start = i
                break
        for i in range(idx + 1, min(n, start + 14)):
            if lines[i].startswith("["):
                end = i
                break
        return start, end
    return max(0, idx - 3), min(n, idx + 5)


def search(query, scope="all", root=None, max_results=120):
    """Searches project files for all lazy tokens in `query`. Returns list of result dicts."""
    root = root or tasks.ROOT
    tokens = parse_query(query)
    if not tokens:
        return []
    paths, exts = SCOPE_SPECS.get(scope, SCOPE_SPECS["all"])
    candidates = _grep_candidates(tokens, paths, exts, root)
    results = []
    for rel in candidates:
        full = os.path.join(root, rel)
        try:
            with open(full, "r", errors="ignore") as handle:
                text = handle.read()
        except OSError:
            continue
        low_all = text.lower()
        if not all(tok in low_all for tok in tokens):
            continue
        lines = text.splitlines()
        ext = os.path.splitext(rel)[1].lower()
        seen_ranges = []
        # Prefer lines containing the most tokens (or all tokens if any single line matches all)
        primary = max(tokens, key=len)
        matched_indices = [i for i, line in enumerate(lines) if primary in line.lower()]
        for idx in matched_indices:
            if any(s <= idx < e for s, e in seen_ranges):
                continue
            start, end = _snippet_bounds(lines, idx, ext)
            block_low = "\n".join(lines[start:end]).lower()
            # Prefer showing lines/blocks matching all tokens when multiple tokens are given
            if len(tokens) > 1 and not all(tok in block_low for tok in tokens):
                continue
            seen_ranges.append((start, end))
            section = _section_for(lines, idx, ext)
            snippet = [(i + 1, lines[i]) for i in range(start, end)]
            preview = lines[idx].strip()[:100]
            results.append({
                "path": rel,
                "res": "res://" + rel.replace(os.sep, "/"),
                "line": idx + 1,
                "section": section,
                "preview": preview,
                "snippet": snippet,
                "tokens": tokens,
            })
            if len(results) >= max_results:
                return results
        # If no single block held all tokens (e.g. words far apart in one file), report the first primary hit
        if not seen_ranges and matched_indices:
            idx = matched_indices[0]
            start, end = _snippet_bounds(lines, idx, ext)
            section = _section_for(lines, idx, ext)
            snippet = [(i + 1, lines[i]) for i in range(start, end)]
            results.append({
                "path": rel,
                "res": "res://" + rel.replace(os.sep, "/"),
                "line": idx + 1,
                "section": section,
                "preview": lines[idx].strip()[:100],
                "snippet": snippet,
                "tokens": tokens,
            })
            if len(results) >= max_results:
                return results
    return results


def _append_highlighted(out, text, tokens):
    """Appends `text` to a Rich Text object, highlighting literal case-insensitive token matches."""
    if not tokens:
        out.append(text)
        return
    pattern = re.compile("|".join(re.escape(t) for t in sorted(tokens, key=len, reverse=True)), re.I)
    pos = 0
    for m in pattern.finditer(text):
        if m.start() > pos:
            out.append(text[pos:m.start()])
        out.append(m.group(0), style="bold yellow on grey23")
        pos = m.end()
    if pos < len(text):
        out.append(text[pos:])


def format_snippet(result):
    """Formats a search result dict into a Rich Text renderable with highlighted keyword matches."""
    out = Text()
    out.append("%s:%d" % (result["path"], result["line"]), style="bold cyan")
    if result.get("section"):
        out.append("  ")
        out.append("in", style="dim")
        out.append(" ")
        out.append(result["section"], style="bold")
    snippet = result.get("snippet") or []
    target_line = result["line"]
    tokens = result.get("tokens") or []
    if snippet:
        out.append("\n\n")
    for idx, (line_no, text) in enumerate(snippet):
        if idx > 0:
            out.append("\n")
        if line_no == target_line:
            out.append(">", style="bold yellow")
        else:
            out.append(" ")
        out.append(" ")
        out.append("%4d" % line_no, style="dim")
        out.append(" │ ")
        _append_highlighted(out, text, tokens)
    return out
