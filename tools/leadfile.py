"""Safe edits of rice.toml (and atomic file writes), shared by `rice`, Settings and `hyppuccin`.

  settings(path)                        rice.toml read, every missing setting at its default
  with_defaults(table)                  the same for a table already read (DEFAULTS)
  set_key(path, section, key, value)    change one value, keeping comments and alignment
  set_keys(path, section, entries)      the same for several values at once ([shortcuts.desktop])
  set_section(path, section, entries)   replace a section's key lines ([input.mice])
  drop_section(path, section)           take a section out, its comments too
  key_values(text)                      {(section, key): value} of every key line
  with_key(text, …) / without_key(text, section, key)   the same edits on text (`hyppuccin update`)
  toml_value(v) / toml_key(k)           a value / a key as TOML writes it
  write_atomic(path, text)              write via a temp file + rename (never half-written)
  locked(lock=LOCK)                     exclusive lock: rice.toml edits, or APPLY_LOCK for `rice apply`

Values are written as TOML (json.dumps strings are valid TOML basic strings), and the
whole file is parsed with tomllib before it replaces the old one, so a bad edit can
never leave a broken rice.toml behind.
"""
import copy
import fcntl
import json
import os
import re
import sys
import tempfile
import tomllib
from contextlib import contextmanager, suppress
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
try:
    import shortcuts  # tools/shortcuts.py: every shortcut and its default keys
    SHORTCUTS = shortcuts.defaults()
except ImportError:   # this file restored on its own (the manual: installed before `hyppuccin update`)
    SHORTCUTS = {}

_RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR") or tempfile.gettempdir())
LOCK = _RUNTIME / f"rice-toml-{os.getuid()}.lock"          # read-modify-write of rice.toml
APPLY_LOCK = _RUNTIME / f"rice-apply-{os.getuid()}.lock"   # one `rice apply` at a time
KEY_RE = re.compile(r'\s*("(?:[^"\\]|\\.)*"|\'[^\']*\'|[\w-]+)\s*=')
HEADER_RE = re.compile(r"\s*\[\s*([^\]\[]+?)\s*\]\s*(#.*)?$")

# hyppuccin's value for every setting: the rice.toml it ships. A setting missing from
# rice.toml (deleted by hand, or a deletion `hyppuccin update` kept) is at its value
# here. Tables of your own ([input.mice]) have none. Keep it in step with
# the shipped rice.toml: ./test checks that every setting there has one here.
DEFAULTS = {
    "theme": "catppuccin-mocha",
    "font": {"ui": "Ubuntu Nerd Font", "mono": "UbuntuMono Nerd Font Mono", "size": 13,
             "gtk_size": 16, "qt_size": 16, "term_size": 16, "weight": 500},
    "shape": {"radius": 4, "border_opacity": 0.6},
    "space": {"xxs": 2, "xs": 4, "s": 8, "m": 12, "l": 16, "xl": 24},
    "size": {"control": 28, "row": 32, "track": 6, "icon": 24, "icon_lg": 48, "drawer": 360},
    "motion": {"duration": 0.25},
    "layout": {"gaps_in": 5, "gaps_out": 10, "border_size": 1},
    "tiling": {"default": "dwindle", "colors": {"dwindle": "accent", "master": "magenta", "scrolling": "green"}},
    "glass": {"opacity": 0.7, "notifications": 0.95, "bar": 0.9, "blur_size": 12, "blur_passes": 3},
    "bar": {"height": 30, "clock_24h": True, "clock_seconds": True, "second_clock": "", "second_clock_name": "",
            "hidden": [],
            "collapsed": ["idle", "night", "bright", "audio", "net", "bt", "bat"]},
    "idle": {"dim": 5, "lock": 10, "screen_off": 15},
    "power": {"suspend": False, "suspend_after": 0},
    "weather": {"city": "London", "units": "metric"},
    "wallpaper": {"path": "~/Pictures/wallpapers/hyppuccin-hacker-clean-catppuccin-mocha-4k.png"},
    "launcher": {"sort": "used", "order": []},
    "displays": {"main": "", "laptop_screen": False},
    "graphics": {"video_decoding": True},
    "input": {"layouts": ["us"], "switch": "grp:alt_shift_toggle", "caps": "", "repeat_delay": 600,
              "repeat_rate": 25, "numlock": False, "sensitivity": 0.0, "accel": "adaptive",
              "left_handed": False, "natural_scroll": False, "cursor_theme": "Adwaita",
              "touchpad": {"natural_scroll": False, "tap_to_click": True, "disable_while_typing": True,
                           "scroll_factor": 1.0}},
    "accessibility": {"text_scale": 1.0, "cursor_size": 18, "reduce_motion": False,
                      "screen_reader": False, "keyboard": False},
    "nvim": {"theme": "", "transparent": True, "notes": "~/Notes"},
    "shortcuts": SHORTCUTS,   # every shortcut's default keys, by app and name
}


def with_defaults(table, defaults=DEFAULTS):
    """rice.toml's table (as tomllib reads it) with every setting it lacks at its
    default, table by table; your own keys and tables stay. A new copy each time."""
    out = copy.deepcopy(defaults)
    for k, v in table.items():
        out[k] = with_defaults(v, out[k]) if isinstance(v, dict) and isinstance(out.get(k), dict) else v
    return out


def settings(path):
    """rice.toml at path, every missing setting at its default."""
    with open(path, "rb") as f:
        return with_defaults(tomllib.load(f))


def toml_value(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, float):
        return repr(v) if v != int(v) else f"{v:.1f}"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, (list, tuple)):
        return "[" + ", ".join(toml_value(x) for x in v) + "]"
    if isinstance(v, dict):   # an inline table, on one line
        return "{ " + ", ".join(f"{toml_key(k)} = {toml_value(x)}" for k, x in v.items()) + " }"
    return json.dumps(str(v), ensure_ascii=False)


def toml_key(k):
    """A key as TOML wants it: bare when it can be, quoted otherwise."""
    return k if re.fullmatch(r"[\w-]+", k) else json.dumps(k, ensure_ascii=False)


def write_atomic(path, text, mode=None):
    """Replace path with text in one step. mode: the new file's permissions (default:
    keep the old file's; a new file gets 0600 from mkstemp)."""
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
        with suppress(OSError):   # never leave the temp file behind
            os.unlink(tmp)
        raise


@contextmanager
def locked(lock=LOCK):
    with open(lock, "a") as f:   # "a": never truncates whatever the path points at
        fcntl.flock(f, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(f, fcntl.LOCK_UN)


def _value_end(text, start):
    """Index just past a TOML value starting at text[start] (strings, arrays and
    inline tables may span lines; a trailing comment is not part of it), and
    whether a comment follows it on its line."""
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
                return i, True
            j = text.find("\n", i)          # a comment inside a multi-line array
            i = n if j < 0 else j
            continue
        elif c == "\n" and depth <= 0:
            return i, False
        i += 1
    return n, False


def _entries(text):
    """Yield (section, key, value_start, value_end, commented) for each key line,
    skipping lines that belong to a multi-line value."""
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
            vend, commented = _value_end(text, vstart)
            yield section, key, vstart, vend, commented
            nxt = text.find("\n", vend)
            pos = len(text) if nxt < 0 else nxt + 1
            continue
        pos = eol + 1


def key_values(text):
    """{(section, key): value} for every key line (section None = top level)."""
    out = {}
    for sec, k, vstart, vend, _ in _entries(text):
        out[(sec, k)] = tomllib.loads("v = " + text[vstart:vend].rstrip())["v"]
    return out


def with_key(text, section, key, value):
    """text with one value changed in place (section None = top level). Adds the key at
    the end of the section if it isn't there (a top-level one above the first table).
    Raises KeyError if the section doesn't exist."""
    new_val = toml_value(value)
    last_end, found_section = None, section is None
    for sec, k, vstart, vend, commented in _entries(text):
        if sec != section:
            continue
        found_section = True
        last_end = text.find("\n", vend)
        if k == key:
            if commented:                                # keep the comment column
                width = len(text[vstart:vend].rstrip())
                return text[:vstart] + new_val.ljust(width) + text[vstart + width:]
            return text[:vstart] + new_val + text[vend:]
    line = f"{toml_key(key)} = {new_val}"
    if section is None and last_end is None:      # no top-level keys yet: above the first table
        first = re.search(r"(?m)^[ \t]*\[", text)
        ins = first.start() if first else len(text)
        sep = "" if ins == 0 or text[ins - 1] == "\n" else "\n"
        return text[:ins] + sep + line + ("\n\n" if first else "\n") + text[ins:]
    if not found_section:                 # section exists but has no keys yet
        hdr = re.search(rf"(?m)^\s*\[\s*{re.escape(section)}\s*\].*$", text)
        if not hdr:
            raise KeyError(f"[{section}] not found")
        last_end = hdr.end()
    # a new line right after the section's last entry (or its header)
    ins = len(text) if last_end < 0 else last_end
    return text[:ins] + "\n" + line + text[ins:]


def without_key(text, section, key):
    """text without one key line (and its comment); unchanged if the key isn't there."""
    for sec, k, vstart, vend, _ in _entries(text):
        if sec == section and k == key:
            start = text.rfind("\n", 0, vstart) + 1
            nl = text.find("\n", vend)
            return text[:start] + ("" if nl < 0 else text[nl + 1:])
    return text


def set_key(path, section, key, value):
    """Change one value in rice.toml in place (see with_key). Raises KeyError if the
    section doesn't exist."""
    path = Path(path)
    with locked():
        try:
            text = with_key(path.read_text(), section, key, value)
        except KeyError:
            raise KeyError(f"[{section}] not in {path.name}") from None
        tomllib.loads(text)
        write_atomic(path, text)


def set_keys(path, section, entries):
    """Change several values of one section in place, in one write (see with_key)."""
    path = Path(path)
    with locked():
        text = path.read_text()
        try:
            for key, value in entries.items():
                text = with_key(text, section, key, value)
        except KeyError:
            raise KeyError(f"[{section}] not in {path.name}") from None
        tomllib.loads(text)
        write_atomic(path, text)


def drop_section(path, section):
    """Take [section] out of the file: its header, keys and comments, up to the next
    section. Nothing happens if it isn't there."""
    path = Path(path)
    with locked():
        lines = path.read_text().splitlines(keepends=True)
        start = next((i for i, line in enumerate(lines)
                      if (m := HEADER_RE.match(line)) and m.group(1).strip() == section), None)
        if start is None:
            return
        end = next((i for i in range(start + 1, len(lines)) if HEADER_RE.match(lines[i])), len(lines))
        while start > 0 and not lines[start - 1].strip():   # the blank lines before it go too
            start -= 1
        text = "".join(lines[:start] + (["\n"] if start and end < len(lines) else []) + lines[end:])
        tomllib.loads(text)
        write_atomic(path, text)


def set_section(path, section, entries):
    """Replace every key line of [section] with entries ({key: value}); its comments stay.
    Creates the section at the end if it's missing."""
    path = Path(path)
    with locked():
        lines = path.read_text().splitlines(keepends=True)
        start = next((i for i, line in enumerate(lines)
                      if (m := HEADER_RE.match(line)) and m.group(1).strip() == section), None)
        if start is None:
            lines += ["\n", f"[{section}]\n"]
            start = len(lines) - 1
        end = next((i for i in range(start + 1, len(lines)) if HEADER_RE.match(lines[i])), len(lines))
        keep = [line for line in lines[start + 1:end] if not KEY_RE.match(line)]
        while keep and not keep[-1].strip():
            keep.pop()
        new = [f"{json.dumps(k)} = {toml_value(v)}\n" for k, v in entries.items()]
        tail = ["\n"] if end < len(lines) else []
        text = "".join(lines[:start + 1] + keep + new + tail + lines[end:])
        tomllib.loads(text)
        write_atomic(path, text)
