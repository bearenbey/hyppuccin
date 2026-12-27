/* Screenshots: a region you drag over, a window you click, or the screen in use, saved as
 * a PNG in Pictures/Screenshots and copied. The desktop takes them when asked (desktop
 * screenshot region|window|screen); grim reads the pixels.
 *
 * What's picked has a 2px accent mark round it, on a see-through layer over every screen
 * (Picker). The layers are gone before the picture is taken, so they're never in it. */
namespace Screenshot {
    public const int MARK = 2;            // px, the mark round what's picked (DESIGN.md → Lines)
    const uint CLEAR_MS = 50;             // the mark is off the screen: three frames at 60 Hz
    const uint GONE_MS = 100;             // …and the layers are too
    const uint DRAWER_MS = 300;           // the app drawer it was opened from has faded out
    const int GRIM_SECONDS = 20;

    /* A rectangle, in Hyprland's coordinates (all screens on one plane). */
    public struct Box {
        public int x;
        public int y;
        public int w;
        public int h;

        public Box (int x, int y, int w, int h) {
            this.x = x;
            this.y = y;
            this.w = w;
            this.h = h;
        }

        /* The one between two corners, whichever way they were dragged. */
        public Box.between (int x1, int y1, int x2, int y2) {
            this (int.min (x1, x2), int.min (y1, y2), (x1 - x2).abs (), (y1 - y2).abs ());
        }

        public bool holds (int px, int py) {
            return px >= x && py >= y && px < x + w && py < y + h;
        }

        /* The part of it inside `other`; nothing in common: no size. */
        public Box inside (Box other) {
            var left = int.max (x, other.x), top = int.max (y, other.y);
            var right = int.min (x + w, other.x + other.w), bottom = int.min (y + h, other.y + other.h);
            return Box (left, top, int.max (0, right - left), int.max (0, bottom - top));
        }

        public bool empty () {
            return w < 1 || h < 1;
        }

        /* As grim -g takes it. */
        public string text () {
            return "%d,%d %dx%d".printf (x, y, w, h);
        }
    }

    // ── What there is to pick (hyprctl's JSON) ──

    Json.Object[] objects (string json) {
        Json.Object[] found = {};
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (json);
        } catch (Error e) {
            return found;
        }
        foreach (var node in Common.elements (parser.get_root ()))
            if (node.get_node_type () == Json.NodeType.OBJECT)
                found += node.get_object ();
        return found;
    }

    int whole (Json.Object o, string name) {
        return (int) (Common.number (o.get_member (name)) ?? 0);
    }

    int id_in (Json.Object o, string name) {
        var node = o.get_member (name);
        return node != null && node.get_node_type () == Json.NodeType.OBJECT ? whole (node.get_object (), "id") : 0;
    }

    bool pair (Json.Object o, string name, out int a, out int b) {
        a = b = 0;
        var two = Common.elements (o.get_member (name));
        if (two.length != 2)
            return false;
        a = (int) (Common.number (two[0]) ?? 0);
        b = (int) (Common.number (two[1]) ?? 0);
        return true;
    }

    class Found {
        public Box box;
        public int rank;
        public int focused;
    }

    /* The windows on the screens now (hyprctl clients, monitors), the topmost first: what's
     * on an open scratchpad, then a fullscreen window, the floating ones and the tiled ones,
     * each the last used first. */
    public Box[] windows (string clients, string monitors) {
        int[] shown = {}, special = {};
        foreach (var m in objects (monitors)) {
            shown += id_in (m, "activeWorkspace");
            var extra = id_in (m, "specialWorkspace");
            if (extra != 0)
                special += extra;
        }
        Found[] found = {};
        foreach (var c in objects (clients)) {
            var on = id_in (c, "workspace");
            var over = on in special;
            if (!(over || on in shown) || Common.truthy (c.get_member ("hidden"))
                || (c.has_member ("mapped") && !Common.truthy (c.get_member ("mapped"))))
                continue;
            var f = new Found ();
            int x, y, w, h;
            var placed = pair (c, "at", out x, out y);
            var sized = pair (c, "size", out w, out h);
            if (!placed || !sized)
                continue;
            f.box = Box (x, y, w, h);
            if (f.box.empty ())
                continue;
            f.rank = (over ? 0 : 3) + (whole (c, "fullscreen") > 0 ? 0 : Common.truthy (c.get_member ("floating")) ? 1 : 2);
            f.focused = whole (c, "focusHistoryID");
            found += f;
        }
        Common.stable_sort<Found> (found, (a, b) => a.rank != b.rank ? a.rank - b.rank : a.focused - b.focused);
        Box[] boxes = {};
        foreach (var f in found)
            boxes += f.box;
        return boxes;
    }

    // ── Picking ──

    /* The mark, drawn by GTK's renderer: a drawing would be the whole screen's pixels at
     * every move of the pointer. */
    class Outline : Gtk.Widget {
        public Box? box = null;   // in this screen's own coordinates

        public override void snapshot (Gtk.Snapshot snapshot) {
            // see-through, but there: a window with nothing to draw is never shown (panel.vala, Outside)
            var dot = Graphene.Rect ();
            dot.init (0, 0, 1, 1);
            var cr = snapshot.append_cairo (dot);
            cr.set_source_rgba (0, 0, 0, 0);
            cr.paint ();
            if (box == null)
                return;
            var color = Gdk.RGBA ();
            color.parse (Theme.COLORS["accent"]);
            var bounds = Graphene.Rect ();
            bounds.init (box.x, box.y, box.w, box.h);
            var outline = Gsk.RoundedRect ();
            outline.init_from_rect (bounds, float.min (Theme.RADIUS, int.min (box.w, box.h) / 2.0f));
            snapshot.append_border (outline, {MARK, MARK, MARK, MARK}, {color, color, color, color});
        }
    }

    /* One screen's layer. It hands the pointer and the keys to the picker, in Hyprland's
     * coordinates; a drag that leaves the screen goes on here. */
    class Layer : Gtk.Window {
        unowned Picker picker;
        Box screen;
        Outline mark = new Outline ();
        double from_x;
        double from_y;

        public Layer (Gtk.Application app, Picker picker, Gdk.Monitor? monitor, Box screen) {
            Object (application: app, title: "screenshot");
            this.picker = picker;
            this.screen = screen;
            if (!Kit.test_windows ()) {
                GtkLayerShell.init_for_window (this);
                GtkLayerShell.set_namespace (this, "screenshot");
                GtkLayerShell.set_layer (this, GtkLayerShell.Layer.OVERLAY);
                if (monitor != null)
                    GtkLayerShell.set_monitor (this, monitor);
                foreach (var edge in new GtkLayerShell.Edge[] {GtkLayerShell.Edge.TOP, GtkLayerShell.Edge.BOTTOM,
                                                               GtkLayerShell.Edge.LEFT, GtkLayerShell.Edge.RIGHT})
                    GtkLayerShell.set_anchor (this, edge, true);
                GtkLayerShell.set_exclusive_zone (this, -1);   // over the bar too
                GtkLayerShell.set_keyboard_mode (this, GtkLayerShell.KeyboardMode.EXCLUSIVE);
            }
            set_child (mark);
            set_cursor_from_name ("crosshair");
            var drag = new Gtk.GestureDrag ();
            drag.drag_begin.connect (pressed);
            drag.drag_update.connect (dragged);
            drag.drag_end.connect (released);
            ((Gtk.Widget) this).add_controller (drag);
            var pointer = new Gtk.EventControllerMotion ();
            pointer.enter.connect (moved);
            pointer.motion.connect (moved);
            ((Gtk.Widget) this).add_controller (pointer);
            var keys = new Gtk.EventControllerKey ();
            keys.key_pressed.connect (key);
            ((Gtk.Widget) this).add_controller (keys);
        }

        public void show_box (Box? box) {
            if (box == null)
                mark.box = null;
            else
                mark.box = Box (box.x - screen.x, box.y - screen.y, box.w, box.h);
            mark.queue_draw ();
        }

        int across (double x) {
            return screen.x + (int) Math.round (x);
        }

        int down (double y) {
            return screen.y + (int) Math.round (y);
        }

        void pressed (double x, double y) {
            from_x = x;
            from_y = y;
            picker.press (across (x), down (y));
        }

        void dragged (double dx, double dy) {
            picker.drag (across (from_x + dx), down (from_y + dy));
        }

        void released (double dx, double dy) {
            picker.release (across (from_x + dx), down (from_y + dy));
        }

        void moved (double x, double y) {
            picker.hover (across (x), down (y));
        }

        bool key (uint keyval, uint code, Gdk.ModifierType state) {
            if (keyval == Gdk.Key.Escape)
                picker.cancel ();
            else if (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter)
                picker.enter ();
            else
                return false;
            return true;
        }
    }

    /* A region to drag over, or one of `windows` to click. It says what was picked once, and
     * its layers are gone by then; Esc, or a screen that comes or goes, ends it with nothing. */
    public class Picker : Object {
        public signal void picked (Box box);
        public signal void ended ();   // with nothing picked

        public Box? chosen = null;     // what has the mark now
        Layer[] layers = {};
        Box[] windows;
        bool region;
        Box all = Box (0, 0, 0, 0);    // every screen
        ListModel monitors;
        bool over = false;
        bool pressing = false;
        int from_x;
        int from_y;

        /* windows: null for a region. */
        public Picker (Gtk.Application app, Box[]? windows) {
            region = windows == null;
            this.windows = windows ?? new Box[0];
            monitors = Gdk.Display.get_default ().get_monitors ();
            for (uint i = 0; i < monitors.get_n_items (); i++) {
                var m = (Gdk.Monitor) monitors.get_item (i);
                var g = m.get_geometry ();
                var screen = Box (g.x, g.y, g.width, g.height);
                if (i == 0) {
                    all = screen;
                } else {
                    var right = int.max (all.x + all.w, g.x + g.width), bottom = int.max (all.y + all.h, g.y + g.height);
                    all = Box (int.min (all.x, g.x), int.min (all.y, g.y), 0, 0);
                    all.w = right - all.x;
                    all.h = bottom - all.y;
                }
                layers += new Layer (app, this, m, screen);
            }
            monitors.items_changed.connect (screens_changed);
        }

        public void open () {
            foreach (var l in layers)
                l.present ();
            if (!region && windows.length > 0)
                mark (windows[0]);   // the window in use, for Enter
        }

        void screens_changed (uint at, uint removed, uint added) {
            cancel ();
        }

        void mark (Box? box) {
            chosen = box;
            foreach (var l in layers)
                l.show_box (box);
        }

        public void hover (int x, int y) {
            if (over || region)
                return;
            foreach (var w in windows) {
                if (w.holds (x, y)) {
                    mark (w);
                    return;
                }
            }
            mark (null);
        }

        public void press (int x, int y) {
            if (over)
                return;
            pressing = true;
            from_x = x;
            from_y = y;
            hover (x, y);
        }

        public void drag (int x, int y) {
            if (!over && region && pressing)
                mark (Box.between (from_x, from_y, x, y).inside (all));
        }

        /* A click with no drag picks no region: it waits for one. */
        public void release (int x, int y) {
            if (over || !pressing)
                return;
            drag (x, y);
            hover (x, y);
            pressing = false;
            enter ();
        }

        public void enter () {
            if (over || chosen == null || pressing)
                return;
            var box = chosen.inside (all);
            if (box.empty ()) {
                mark (null);
                return;
            }
            over = true;
            mark (null);
            Timeout.add (CLEAR_MS, () => {
                close ();
                Timeout.add (GONE_MS, () => {
                    picked (box);
                    return Source.REMOVE;
                });
                return Source.REMOVE;
            });
        }

        public void cancel () {
            if (over)
                return;
            over = true;
            close ();
            ended ();
        }

        void close () {
            monitors.items_changed.disconnect (screens_changed);
            foreach (var l in layers)
                l.destroy ();
            layers = {};
        }
    }

    // ── Taking it ──

    /* Pictures/Screenshots, wherever your Pictures folder is. */
    public string folder () {
        return Path.build_filename (Environment.get_user_special_dir (UserDirectory.PICTURES)
                                    ?? Path.build_filename (Environment.get_home_dir (), "Pictures"), "Screenshots");
    }

    /* A new empty file in `dir` named after `when`, so that no picture is ever written over
     * another: 2026-12-27-130501.png, then …-2.png. */
    public string claim (string dir, DateTime when) throws FileError {
        if (DirUtils.create_with_parents (dir, 0755) != 0)
            throw new FileError.FAILED ("%s", "C" + Common.couldnt ("make", dir, errno).substring (1) + ".");
        var name = Path.build_filename (dir, when.format ("%Y-%m-%d-%H%M%S"));
        for (var n = 1;; n++) {
            var path = n == 1 ? name + ".png" : "%s-%d.png".printf (name, n);
            var fd = Posix.open (path, Posix.O_CREAT | Posix.O_EXCL | Posix.O_WRONLY | Posix.O_CLOEXEC, 0666);
            if (fd >= 0) {
                Posix.close (fd);
                return path;
            }
            if (errno != Posix.EEXIST)
                throw new FileError.FAILED ("%s", "C" + Common.couldnt ("write", path, errno).substring (1) + ".");
        }
    }

    /* Take what `area` says (grim's own words: -g BOX, or -o SCREEN) and copy it.
     * → the file; copied: whether it's on the clipboard too. */
    public string save (string[] area, out bool copied, string dir = folder ()) throws Error {
        copied = false;
        var path = claim (dir, new DateTime.now_local ());
        string[] argv = {"grim"};
        foreach (var a in area)
            argv += a;
        argv += path;
        string text, err;
        bool late;
        int status;
        try {
            status = Common.spawn_read (argv, GRIM_SECONDS, true, out text, out err, out late);
        } catch (SpawnError e) {
            FileUtils.unlink (path);
            throw e;
        }
        if (late || status != 0) {   // half a picture, or none (a full disk)
            FileUtils.unlink (path);
            throw new IOError.FAILED ("%s", late ? Common.no_answer ("grim", GRIM_SECONDS)
                                            : err.strip () != "" ? err.strip () : "grim stopped, and didn't say why.");
        }
        try {   // wl-copy stays behind to hand it out: it must not hold on to our pipe
            copied = Common.spawn_read ({"sh", "-c", "exec wl-copy --type image/png < \"$1\" > /dev/null 2>&1", "sh", path},
                                        5, false, out text, out err, out late) == 0 && !late;
        } catch (SpawnError e) {
        }
        return path;
    }

    /* The desktop's: one at a time. Asked again while one is being picked, it starts over. */
    public class Taker : Object {
        unowned Gtk.Application app;
        public Picker? picker = null;
        uint asked = 0;

        public Taker (Gtk.Application app) {
            this.app = app;
        }

        public void take (string kind) {
            var n = ++asked;
            if (picker != null)
                picker.cancel ();
            if (kind == "region") {
                pick (null);
            } else if (kind == "screen") {
                Timeout.add (DRAWER_MS, () => {
                    new Thread<void> ("screenshot", () => {
                        var name = Common.screen ();
                        if (name == null)
                            tell ("The screenshot wasn't taken", "Hyprland didn't say which screen is in use. Try again.");
                        else
                            shoot ({"-o", name});
                    });
                    return Source.REMOVE;
                });
            } else {
                new Thread<void> ("screenshot-windows", () => {
                    var found = windows (Common.cmd_out ({"hyprctl", "-j", "clients"}),
                                         Common.cmd_out ({"hyprctl", "-j", "monitors"}));
                    Idle.add (() => {
                        if (n != asked)   // another was asked for meanwhile
                            return Source.REMOVE;
                        if (found.length == 0)
                            tell ("No window to take", "Open one here first, or take a region.");
                        else
                            pick (found);
                        return Source.REMOVE;
                    });
                });
            }
        }

        void pick (Box[]? found) {
            picker = new Picker (app, found);
            picker.picked.connect (picked);
            picker.ended.connect (ended);
            picker.open ();
            Common.event ("PICKING");
        }

        void picked (Picker from, Box box) {
            if (picker == from)   // not one asked for since
                picker = null;
            new Thread<void> ("screenshot", () => shoot ({"-g", box.text ()}));
        }

        void ended (Picker from) {
            if (picker == from)
                picker = null;
            Common.event ("PICKED nothing");
        }
    }

    /* Off the main loop: take it, and say how it went. Nothing else on screen shows that it
     * worked (DESIGN.md → Be quiet by default). */
    void shoot (string[] area) {
        try {
            bool copied;
            var path = save (area, out copied);
            var where = Common.home_path (Path.get_dirname (path));
            tell ("Screenshot saved", copied ? @"In $where, and copied." : @"In $where. It couldn't be copied.", path);
        } catch (Error e) {
            tell ("The screenshot wasn't saved", e.message);
        }
    }

    void tell (string title, string text, string icon = "dialog-warning") {
        Common.spawn ({"notify-send", "-a", "Screenshot", "-i", icon, title, Markup.escape_text (text)});
    }
}
