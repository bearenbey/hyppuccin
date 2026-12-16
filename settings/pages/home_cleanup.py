"""Home cleanup: what removed apps left in your home folder (tools/cleanup.py, which
lists it in a terminal too). An app's leftovers move to the Trash at once, and Undo
puts them back where they were."""
import cleanup  # tools/cleanup.py: what's found, its sizes, the Trash and back
from panel import background, button, vbox
from term import home

from core import later
from cleanup import room
from ui import clear, empty, group, in_place, message, page, reuse, row, value

APP_ICON, FOLDER_ICON, FILE_ICON, TRASH_ICON = "\U000F19D9", "\U000F024B", "\U000F0214", "\U000F0A7A"


def home_cleanup_page(_win):
    body = vbox()
    status, say = message()
    gone, say_gone = message(xalign=0)
    gone_row = in_place(gone)
    state = {"gone_at": None, "found": [], "sizes": {}}

    def look():
        """Find it all, sizes too, away from the window (a big cache takes a while)."""
        say("Looking through your home folder…", tone="muted")

        def work():
            found = cleanup.leftovers()
            sizes = {path: cleanup.size(path) for _app, _when, path in found}
            later(draw, found, sizes)
        background(work)

    def draw(found, sizes):
        """One group: each app's row, then the places it left; a moved app's Undo line
        in its place. The sizes are a column, as wide as the widest."""
        say("")
        state["found"], state["sizes"] = found, sizes
        clear(body)
        apps = list(cleanup.by_app(found).items())
        totals = {app: sum(sizes[path] for _w, path in items) for app, items in apps}
        chars = max(len(room(n)) for n in [*sizes.values(), *totals.values(), 0])
        at, rows = state["gone_at"], []
        for n, (app, items) in enumerate(apps):
            if n == at:
                rows.append(reuse(gone_row))
            rows += app_rows(app, items, sizes, totals[app], chars, n)
        if at is not None and at >= len(apps):
            rows.append(reuse(gone_row))
        body.append(group(None, *rows) if rows else group(None, empty("Removed apps left nothing behind.")))

    def app_rows(app, items, sizes, total, chars, n):
        """The app (when it went, Move to Trash, how much it left), then each place."""
        def size(n):
            v = value(room(n))
            v.set_width_chars(chars)
            return v
        when = items[0][0]
        hero = row(app, f"Removed on {when}" if when else "A Flatpak that isn't installed",
                   button(TRASH_ICON, lambda: move(app, items, n), tooltip="Move to Trash"),
                   size(total), icon=APP_ICON, hero=True)
        return [hero, *[row(home(path), None, size(sizes[path]),
                            icon=FOLDER_ICON if path.is_dir() and not path.is_symlink() else FILE_ICON)
                        for _w, path in items]]

    def move(app, items, n):
        """Everything the app left goes to the Trash; its rows turn into the Undo line."""
        before, sizes = state["found"], state["sizes"]
        moved, problem = [], None
        for _w, path in items:
            try:
                moved.append((path, cleanup.trash(path)))
            except OSError as e:
                problem = f"Couldn't move {home(path)}: {e.strerror or e}."
        state["gone_at"] = n
        gone_paths = {path for path, _t in moved}
        draw([x for x in before if x[2] not in gone_paths], sizes)   # at once: the line is in place for Ctrl + Z
        undo = (lambda: put_back(moved, before)) if moved else None
        if problem:
            say_gone(problem, bad=True, undo=undo)
        else:
            freed = room(sum(sizes[path] for path in gone_paths))
            say_gone(f"\U000F012C  Moved what {app} left to the Trash. Empty it to free {freed}.", undo=undo)

    def put_back(moved, before):
        """Everything back where it was, and its rows; what can't go back is said in the line."""
        problems = []
        for path, trashed in reversed(moved):
            try:
                cleanup.put_back(path, trashed)
            except OSError as e:
                problems.append(e)
        if problems:
            look()   # what's where now, with the line still in its place to say what didn't go back
            raise problems[0]
        state["gone_at"] = None
        draw(before, state["sizes"])   # the app's rows come back in their place

    look()
    return page("Home cleanup", "What removed apps left in your home folder.", status, body)
