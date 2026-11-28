"""Safe edits of rice.toml (and atomic file writes), shared by `rice`, Settings and setwall.

  set_key(path, section, key, value)    change one value, keeping comments and alignment
  set_section(path, section, entries)   replace a section's key lines ([keybinds])
  write_atomic(path, text)              write via a temp file + rename (never half-written)
  locked()                              exclusive lock around read-modify-write of rice.toml

Values are written as TOML (json.dumps strings are valid TOML basic strings), and the
whole file is parsed with tomllib before it replaces the old one, so a bad edit can
never leave a broken rice.toml behind.
"""
import fcntl
import json
import os
import re
import tempfile
import tomllib
from contextlib import contextmanager
from pathlib import Path

LOCK = Path(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir()) / f"rice-toml-{os.getuid()}.lock"
KEY_RE = re.compile(r'\s*("(?:[^"\\]|\\.)*"|\'[^\']*\'|[\w-]+)\s*=')
HEADER_RE = re.compile(r"\s*\[\s*([^\]\[]+?)\s*\]\s*(#.*)?$")


def toml_value(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, float):
        return repr(v) if v != int(v) else f"{v:.1f}"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, (list, tuple)):
        return "[" + ", ".join(toml_value(x) for x in v) + "]"
    return json.dumps(str(v), ensure_ascii=False)


def write_atomic(path, text, mode=None):
    path = Path(path)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.")
    try:
        with os.fdopen(fd, "w") as f:
            f.write(text)
        if mode is None and path.exists():
            mode = path.stat().st_mode & 0o7777
        if mode is not None:
            os.chmod(tmp, mode)
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


@contextmanager
def locked():
    with open(LOCK, "w") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(f, fcntl.LOCK_UN)


def _value_end(text, start):
    """Index just past a TOML value starting at text[start] (strings, arrays and
    inline tables may span lines), and where its trailing comment starts (or None)."""
    i, n, depth = start, len(text), 0
    while i < n:
        c = text[i]
        if text.startswith('"""', i) or text.startswith("'''", i):
            q = text[i:i + 3]
            j = text.find(q, i + 3)
            i = n if j < 0 else j + 3
            continue
        if c == '"':
            i += 1
            while i < n and text[i] != '"':
                i += 2 if text[i] == "\\" else 1
            i += 1
            continue
        if c == "'":
            j = text.find("'", i + 1)
            i = n if j < 0 else j + 1
            continue
        if c in "[{":
            depth += 1
        elif c in "]}":
            depth -= 1
        elif c == "#":
            if depth == 0:
                return i, i
            j = text.find("\n", i)          # a comment inside a multi-line array
            i = n if j < 0 else j
            continue
        elif c == "\n" and depth <= 0:
            return i, None
        i += 1
    return n, None


def _entries(text):
    """Yield (section, key, line_start, value_start, value_end, comment_start) for each
    key line, skipping lines that belong to a multi-line value."""
    section, pos = None, 0
    while pos < len(text):
        eol = text.find("\n", pos)
        eol = len(text) if eol < 0 else eol
        line = text[pos:eol]
        if (m := HEADER_RE.match(line)) and not line.lstrip().startswith("[["):
            section = m.group(1).strip()
            pos = eol + 1
            continue
        if (m := KEY_RE.match(line)):
            key = m.group(1)
            key = json.loads(key) if key.startswith('"') else key.strip("'")
            vstart = pos + m.end()
            while vstart < len(text) and text[vstart] in " \t":
                vstart += 1
            vend, cstart = _value_end(text, vstart)
            yield section, key, pos, vstart, vend, cstart
            nxt = text.find("\n", cstart if cstart is not None else vend)
            pos = len(text) if nxt < 0 else nxt + 1
            continue
        pos = eol + 1


def set_key(path, section, key, value):
    """Change one value in place (section None = top level). Adds the key at the end of
    the section if it isn't there. Raises KeyError if the section doesn't exist."""
    path = Path(path)
    with locked():
        text = path.read_text()
        new_val = toml_value(value)
        last_end, found_section = None, section is None
        for sec, k, lstart, vstart, vend, cstart in _entries(text):
            if sec != section:
                continue
            found_section = True
            last_end = text.find("\n", cstart if cstart is not None else vend)
            if k == key:
                old = text[vstart:vend]
                if cstart is not None:                       # keep the comment column
                    old_ws = text[vstart:cstart]
                    new_val = new_val.ljust(len(old_ws.rstrip()))
                    rest = text[vstart + len(old_ws.rstrip()):]
                    text = text[:vstart] + new_val + rest
                else:
                    text = text[:vstart] + new_val + text[vstart + len(old):]
                break
        else:
            if not found_section:                 # section exists but has no keys yet
                hdr = re.search(rf"(?m)^\s*\[\s*{re.escape(section)}\s*\].*$", text)
                if not hdr:
                    raise KeyError(f"[{section}] not in {path.name}")
                last_end = hdr.end()
            # insert a new line right after the section's last entry (or its header)
            ins = len(text) if last_end is None or last_end < 0 else last_end
            qkey = key if re.fullmatch(r"[\w-]+", key) else json.dumps(key)
            text = text[:ins] + f"\n{qkey} = {new_val}" + text[ins:]
        tomllib.loads(text)
        write_atomic(path, text)


def set_section(path, section, entries):
    """Replace every key line of [section] with entries ({key: value}); its comments stay.
    Creates the section at the end if it's missing."""
    path = Path(path)
    with locked():
        lines = path.read_text().splitlines(keepends=True)
        start = next((i for i, l in enumerate(lines) if (m := HEADER_RE.match(l)) and m.group(1).strip() == section), None)
        if start is None:
            lines += ["\n", f"[{section}]\n"]
            start = len(lines) - 1
        end = next((i for i in range(start + 1, len(lines)) if HEADER_RE.match(lines[i])), len(lines))
        keep = [l for l in lines[start + 1:end] if not KEY_RE.match(l)]
        while keep and not keep[-1].strip():
            keep.pop()
        new = [f"{json.dumps(k)} = {toml_value(v)}\n" for k, v in entries.items()]
        tail = ["\n"] if end < len(lines) else []
        text = "".join(lines[:start + 1] + keep + new + tail + lines[end:])
        tomllib.loads(text)
        write_atomic(path, text)
