"""Launcher: which apps the rofi app grid shows (rofi/apps.txt), its order, and your
own entries for any command."""
import functools
import importlib.util
import re

import leadfile
from panel import C, SIZE, S, Gtk, button, hbox, label, switch, vbox

from core import CACHE_HOME, DATA_HOME, ROOT, applier, later, lead, read_text, save, shortcut_keys, time_of_day
from ui import WARN, clear, dropdown, group, in_place, main_action, message, page, pill, reuse, row

APPS_TXT = ROOT / "rofi/apps.txt"
USER_APPS = DATA_HOME / "applications"
CUSTOM = "X-Rice-Custom=true"     # entries made on this page (can be deleted)
HIDDEN = "X-Rice-Hidden=true"     # your own entries hidden on this page
LAUNCHER_SORTS = {"used": "Most used first", "name": "A to Z", "custom": "Your order"}
DRUN_HISTORY = CACHE_HOME / "rofi3.druncache"   # rofi's own: "<count> <id>.desktop" lines


@functools.cache
def apps_filter():
    """rofi/scripts/apps-filter.py as a module (its name has a dash)."""
    spec = importlib.util.spec_from_file_location("apps_filter", ROOT / "rofi/scripts/apps-filter.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def listed():
    return [ln.strip().removesuffix(".desktop") for ln in APPS_TXT.read_text().splitlines()
            if ln.strip() and not ln.lstrip().startswith("#")]


def set_listed(app, on):
    """Add/remove one ID in apps.txt (comments kept); rofi-apps.path re-filters."""
    lines = [ln for ln in APPS_TXT.read_text().splitlines() if ln.strip().removesuffix(".desktop") != app]
    if on:
        while lines and not lines[-1].strip():
            lines.pop()
        lines.append(app)
    leadfile.write_atomic(APPS_TXT, "\n".join(lines) + "\n")


def scan_apps():
    """{id: {name, icon, comment, kind}}; kind: system (apps.txt decides), own (a file of
    yours in ~/.local/share/applications: NoDisplay decides) or custom (made here)."""
    F = apps_filter()
    apps = {}
    for dpath in F.SYSTEM_DIRS:
        if dpath.is_dir():
            for f in sorted(dpath.glob("*.desktop")):
                if f.stem in apps:
                    continue
                e = F.entry(f.read_text(errors="replace"))
                if F.visible(e):
                    apps[f.stem] = {"name": e.get("Name", f.stem), "icon": e.get("Icon", ""),
                                    "comment": e.get("Comment", ""), "kind": "system", "path": f}
    if USER_APPS.is_dir():
        for f in sorted(USER_APPS.glob("*.desktop")):
            text = f.read_text(errors="replace")
            if F.MARK in text:
                continue   # the filter's hidden copy of a system app
            e = F.entry(text)
            if e.get("Type", "Application") != "Application" or "Exec" not in e:
                continue
            mine = HIDDEN in text
            if not F.visible(e) and not mine:
                continue   # hidden by its maker (URL handlers …)
            apps[f.stem] = {"name": e.get("Name", f.stem), "icon": e.get("Icon", ""),
                            "comment": e.get("Comment", ""), "path": f,
                            "kind": "custom" if CUSTOM in text else "own", "shown": not mine}
    keep = set(listed())
    for k, a in apps.items():
        if a["kind"] == "system":
            a["shown"] = k in keep
    return apps


def set_own_shown(path, on):
    """Show/hide one of your own entries with NoDisplay (marked, so it's reversible)."""
    text = path.read_text(errors="replace")
    text = re.sub(rf"^(NoDisplay=true|{re.escape(HIDDEN)})\n", "", text, flags=re.M)
    if not on:
        text = text.replace("[Desktop Entry]\n", f"[Desktop Entry]\nNoDisplay=true\n{HIDDEN}\n", 1)
    path.write_text(text)


def app_icon(name):
    img = Gtk.Image(pixel_size=SIZE["icon"])
    if name.startswith("/"):
        img.set_from_file(name)
    else:
        img.set_from_icon_name(name or "application-x-executable")
    return img


def launcher_order(apps, shown, cfg):
    """The shown apps as the drawer lists them for the order picked in [launcher] (cfg)."""
    by_name = sorted(shown, key=lambda k: apps[k]["name"].lower())
    if cfg.get("sort") == "custom":
        first = [k for k in dict.fromkeys(cfg.get("order", [])) if k in shown]
        return first + [k for k in by_name if k not in first]
    if cfg.get("sort", "used") == "used":
        uses = {}
        for line in read_text(DRUN_HISTORY).splitlines():
            count, _, app = line.partition(" ")
            if count.isdigit():
                uses[app.removesuffix(".desktop")] = int(count)
        return sorted(by_name, key=lambda k: -uses.get(k, 0))   # stable: ties stay A to Z
    return by_name


def one_line(text):
    return text.replace("\n", " ").strip()


def launcher_page(_win):
    holder = vbox()
    search = Gtk.SearchEntry(placeholder_text="Search installed apps…", hexpand=True)
    search.add_css_class("search")
    # shown / rest: the ids of both lists as drawn; gone_at: (list, index) of a deleted or
    # removed entry, while its Undo line shows in its place
    state = {"apps": {}, "others": [], "shown": [], "rest": [], "gone_at": None}
    gone, say_gone = message(xalign=0)
    gone_row = in_place(gone)

    def no_undo():
        """Another change: a deleted entry's Undo goes."""
        say_gone("")
        state["gone_at"] = None

    def change(fn, *args):
        """fn(*args) changes apps.txt or an entry; then redraw (after this click is done)."""
        no_undo()
        try:
            fn(*args)
        except OSError as e:
            applier.show(f"Not saved: {e}", "bad")
            return
        updated()

    def updated():
        applier.show("Launcher updated " + time_of_day(seconds=True))
        later(rebuild, ms=150)
        apps_filter().write_order()   # the drawer's A to Z / your order with it (no unit watches your entries)

    def toggle_app(app_id, on):
        a = state["apps"][app_id]
        if a["kind"] == "system":
            change(set_listed, app_id, on)
        else:
            change(set_own_shown, a["path"], on)

    def delete(app_id, a):
        """Delete an entry made on this page; Undo writes it back."""
        path = a["path"]
        text = path.read_text(errors="replace")
        path.unlink()
        where = "shown" if a["shown"] else "rest"
        state["gone_at"] = (where, state[where].index(app_id))
        say_gone(f"\U000F012C  Deleted {a['name']}.", undo=lambda: put_back(path, text))

    def put_back(path, text):
        path.write_text(text)
        state["gone_at"] = None
        updated()   # the entry's row comes back in its place

    def remove(app_id, name, at):
        """Take an app out of the launcher (apps.txt, or your entry's NoDisplay); its row
        turns into the Undo line, which writes that file back as it was."""
        a = state["apps"].get(app_id)
        path = a["path"] if a and a["kind"] != "system" else APPS_TXT
        text = path.read_text(errors="replace")
        if path == APPS_TXT:
            set_listed(app_id, False)
        else:
            set_own_shown(path, False)
        state["gone_at"] = ("shown", at)
        say_gone(f"\U000F012C  Removed {name} from the launcher.", undo=lambda: write_back(path, text))

    def write_back(path, text):
        leadfile.write_atomic(path, text)
        state["gone_at"] = None
        updated()   # the app's row comes back in its place

    def set_sort(sort):
        no_undo()
        save("launcher", "sort", sort)
        apps_filter().write_order()   # the drawer has it the next time it opens
        later(rebuild, ms=150)

    def move(ids, n, step):
        """Swap app n with its neighbour (step -1 up, +1 down) in your order."""
        no_undo()
        ids = list(ids)
        ids[n], ids[n + step] = ids[n + step], ids[n]
        put_order(ids)

    def put_order(ids):
        save("launcher", "order", ids)
        apps_filter().write_order()
        later(rebuild, ms=150)

    def move_to(ids, n, to):
        """Move app n to place `to` (0 up) in your order. It may go out of sight, so
        its old place says where it went, with Undo (DESIGN.md → The kit → Undo)."""
        no_undo()
        old, ids = list(ids), list(ids)
        ids.insert(to, ids.pop(n))
        put_order(ids)

        def put_back():
            state["gone_at"] = None
            put_order(old)
        # the old place: between the apps that were above and below it
        state["gone_at"] = ("shown", n + 1 if to < n else n)
        say_gone(f"\U000F012C  Moved {state['apps'][old[n]]['name']} to {to + 1}.", undo=put_back)

    def place_field(ids, n):
        """App n's place in your order, from 1; type another and Enter moves it there
        (past the end: last). Leaving it unsaved shows its place again."""
        here = str(n + 1)
        digits = len(str(len(ids)))
        e = Gtk.Entry(text=here, width_chars=max(2, digits), max_width_chars=max(2, digits),
                      max_length=digits, xalign=0.5, input_purpose=Gtk.InputPurpose.DIGITS)
        e.add_css_class("mono")

        def only_digits(_e):
            text = e.get_text()
            if not text.isdigit() and text:
                e.set_text("".join(c for c in text if c.isdigit()))

        def go(_e):
            text = e.get_text()
            to = min(max(int(text), 1), len(ids)) - 1 if text else n
            if to == n:
                e.set_text(here)
            else:
                move_to(ids, n, to)
        e.connect("changed", only_digits)
        e.connect("activate", go)
        focus = Gtk.EventControllerFocus()
        focus.connect("leave", lambda _c: e.set_text(here))
        e.add_controller(focus)
        return e

    def app_row(app_id, a, arrows=()):
        sub = {"system": app_id, "own": f"{app_id} · your entry", "custom": "Added here"}[a["kind"]]
        r = row(a["name"], a["comment"] or sub,
                button("\U000F0A7A", lambda: change(delete, app_id, a), tooltip="Delete this entry")
                if a["kind"] == "custom" else None,
                *arrows,   # after Delete, so the places and arrows of all rows line up
                pill("Remove", lambda: change(remove, app_id, a["name"], state["shown"].index(app_id))) if a["shown"]
                else pill("Add", lambda: toggle_app(app_id, True)),
                icon=app_icon(a["icon"]), cut=bool(a["comment"]))   # the app's own words
        r.search_text = f"{a['name']} {app_id} {a['comment']}".lower()
        return r

    def filter_rows(*_):
        q = search.get_text().strip().lower()
        for r in state["others"]:
            r.set_visible(not q or q in r.search_text)

    def rebuild():
        state["apps"] = apps = scan_apps()
        clear(holder)
        cfg = lead().get("launcher", {})
        sort = cfg.get("sort", "used")
        shown = launcher_order(apps, [k for k, a in apps.items() if a["shown"]], cfg)
        rest = sorted((k for k, a in apps.items() if not a["shown"]), key=lambda k: apps[k]["name"].lower())
        state["shown"], state["rest"] = shown, rest
        at = state["gone_at"]
        missing = [k for k in listed() if k not in apps]

        def arrows(n):
            """Your order: the place to type over, and Up and Down (disabled at the
            ends, so the places and arrows line up in columns)."""
            if sort != "custom":
                return ()
            return (place_field(shown, n),
                    button("\U000F005D", lambda: move(shown, n, -1), tooltip="Up", sensitive=n > 0),
                    button("\U000F0045", lambda: move(shown, n, 1), tooltip="Down", sensitive=n < len(shown) - 1))
        how = {"used": "Most used first: using an app moves it up",
               "name": "A to Z by name", "custom": "Your order: type a place or use the arrows"}[sort]
        holder.append(group("Order", row("Drawer order", how,
                                         dropdown(list(LAUNCHER_SORTS), sort, set_sort,
                                                  names=list(LAUNCHER_SORTS.values()), em=15))))
        rows = [app_row(k, apps[k], arrows(n)) for n, k in enumerate(shown)]
        rows += [row(k, "In apps.txt but not installed",
                     pill("Remove", lambda n=n, k=k: change(remove, k, k, len(shown) + n)),
                     icon=WARN, icon_color=C["yellow"]) for n, k in enumerate(missing)]
        if at and at[0] == "shown":
            rows.insert(at[1], reuse(gone_row))
        holder.append(group(f"In the launcher ({len(shown)})", *rows))
        holder.append(label("OTHER INSTALLED APPS", "caption", "gcap"))
        holder.append(search)
        state["others"] = [app_row(k, apps[k]) for k in rest]
        others = list(state["others"])
        if at and at[0] == "rest":
            others.insert(at[1], reuse(gone_row))
        g = vbox(*others)
        g.add_css_class("group")
        holder.append(g)
        filter_rows()

    # ── a new entry for any command ──
    name_e = Gtk.Entry(placeholder_text="Name", hexpand=True)
    cmd_e = Gtk.Entry(placeholder_text="Command, e.g. kitty -e htop", hexpand=True)
    icon_e = Gtk.Entry(placeholder_text="Icon name (optional)", width_chars=16)
    term = {"on": False}   # In a terminal
    msg, say = message()

    def add_custom():
        name, cmd = name_e.get_text().strip(), cmd_e.get_text().strip()
        if not name or not cmd:
            say("A name and a command are needed.", bad=True)
            return
        no_undo()
        slug = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-") or "app"
        path = USER_APPS / f"rice-custom-{slug}.desktop"
        if path.exists():
            say(f"There's already an entry called “{name}”: delete it first or pick another name.", bad=True)
            return
        try:
            USER_APPS.mkdir(parents=True, exist_ok=True)
            path.write_text("[Desktop Entry]\nType=Application\n"
                            f"Name={one_line(name)}\nExec={one_line(cmd).replace('%', '%%')}\n"
                            f"Icon={one_line(icon_e.get_text()) or 'application-x-executable'}\n"
                            f"Terminal={'true' if term['on'] else 'false'}\n{CUSTOM}\n")
        except OSError as e:
            say(f"Not saved: {e}", bad=True)
            return
        say(f"\U000F012C  Added {name}; it's in the launcher now.")
        for e in (name_e, cmd_e, icon_e):
            e.set_text("")
        rebuild()
        apps_filter().write_order()

    for e in (name_e, cmd_e, icon_e):
        e.connect("activate", lambda _e: add_custom())   # Enter in any of them adds it
    form = vbox(hbox(name_e, icon_e, spacing=S), hbox(cmd_e, main_action("Add", add_custom), spacing=S),
                msg, spacing=S)
    form.add_css_class("row")
    in_terminal = row("In a terminal", "For a command with no window of its own",
                      switch(False, lambda on: term.update(on=on)))
    search.connect("search-changed", filter_rows)
    rebuild()
    key = shortcut_keys("app_drawer")   # as set in Settings → Shortcuts
    return page("Launcher", "The apps in the app drawer" + (f" ({key})" if key else "")
                + ". Apps you install later show once added here.",
                group("Add your own", form, in_terminal), holder)
