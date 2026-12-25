/* bin/viewer FILE: shows a picture or a PDF, and that's all it does. A window of the
 * kit (DESIGN.md → The kit → Window): the picture fitted, or the pages as wide as the
 * window, and under them a status line with the file's name, where it is in its folder
 * or which page, and the zoom once it's zoomed. Left and Right step through the
 * pictures in its folder (Files' order) or the pages; Ctrl + plus, Ctrl + minus and
 * Ctrl + 0 zoom and fit; Esc closes. A file that changes on disk is shown again; one
 * that can't be read says why, in its place. Each file opens a window of its own. */
namespace Viewer {
    public const string USAGE = """usage: viewer FILE

Shows a picture or a PDF. Left and Right step through the pictures in its folder,
or the pages. Ctrl + plus and Ctrl + minus zoom, Ctrl + 0 fits it to the window,
and Esc closes.
""";

    public class Window : Gtk.ApplicationWindow {
        public Canvas.Canvas canvas;
        public Gtk.Label name_label;
        public Gtk.Label zoom_label;
        public Gtk.Label where_label;
        public Gtk.Label empty;
        public string path = "";
        public string[] list = {};   // the pictures beside it, path among them
        public int index = 0;
        bool alone = false;          // a PDF, read or not: Left and Right don't leave it
        public string? problem = null;   // why it isn't shown, in words
        Gtk.CssProvider style;
        Cancellable? cancel = null;
        FileMonitor? folder_watch = null;
        string watched = "";
        FileMonitor? style_watch = null;
        uint folder_wait = 0;
        uint style_wait = 0;
        string seen = "";   // the file's size and time when it was read: a change shows it again

        /* A file was read: shown, or its problem in its place (the checks wait for it). */
        public signal void read ();

        public Window (Gtk.Application app, string path, Gtk.CssProvider style) {
            Object (application: app, default_width: 1000, default_height: 700);   // own size: the window's first, when it floats
            this.style = style;
            decorated = false;   // Hyprland draws the border; no CSD title bar

            canvas = new Canvas.Canvas ();
            canvas.moved.connect (tell);
            empty = Kit.label ("", {"empty"}, 0.5f);
            empty.wrap = true;
            empty.justify = Gtk.Justification.CENTER;
            empty.halign = Gtk.Align.CENTER;
            empty.valign = Gtk.Align.CENTER;
            empty.visible = false;
            var over = new Gtk.Overlay ();
            over.child = canvas;
            over.add_overlay (empty);
            over.vexpand = true;

            name_label = Kit.label ("", {"text-small", "muted"});
            name_label.hexpand = true;
            name_label.ellipsize = Pango.EllipsizeMode.MIDDLE;
            zoom_label = Kit.label ("", {"text-small", "muted"});
            where_label = Kit.label ("", {"text-small", "muted"});
            var line = Kit.hbox ({name_label, zoom_label, where_label}, Kit.L ());
            line.margin_start = Kit.M ();
            line.margin_end = Kit.M ();
            line.margin_bottom = Kit.S ();

            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            root.append (over);
            root.append (line);
            root.add_css_class ("root");
            child = root;

            var keys = new Gtk.EventControllerKey ();
            keys.key_pressed.connect ((kv, code, state) => on_key (kv, code, state));
            ((Gtk.Widget) this).add_controller (keys);
            follow_theme ();
            open (path);
        }

        /* Shows path; again: the same file, changed on disk, kept where it was. Owned:
         * it's often one of list's, which this replaces. */
        public void open (owned string path, bool again = false) {
            if (cancel != null)
                cancel.cancel ();
            var c = new Cancellable ();
            cancel = c;
            this.path = path;
            watch_folder ();
            seen = stamp (path);   // before it's read: a change while it's read counts too
            string type;
            try {
                type = Load.type_of (path);
            } catch (Load.Why e) {
                fail (e);
                return;
            }
            alone = Pictures.is_pdf (type);
            if (alone) {
                list = {path};
                index = 0;
                try {
                    var doc = new Load.Pdf (path);
                    canvas.show_pdf (doc, again);
                    shown ();
                } catch (Load.Why e) {
                    fail (e);
                }
                return;
            }
            list = Pictures.beside (path);
            index = int.max (0, Pictures.index_of (list, path));
            Load.picture.begin (path, c, (o, res) => {
                try {
                    var tex = Load.picture.end (res);
                    if (c.is_cancelled ())
                        return;
                    canvas.show_picture (tex, again);
                    shown ();
                } catch (GLib.Error e) {
                    if (!c.is_cancelled ())
                        fail (e);
                }
            });
        }

        void shown () {
            problem = null;
            empty.visible = false;
            named ();
            tell ();
            read ();
        }

        void fail (GLib.Error e) {
            problem = Load.words (e, Filename.display_basename (path));
            printerr ("viewer: %s (%s)\n", problem, e.message);
            canvas.clear ();
            empty.label = problem;
            empty.add_css_class ("bad");
            empty.visible = true;
            named ();
            tell ();
            read ();
        }

        void named () {
            var name = Filename.display_basename (path);
            title = name;
            name_label.label = name;
            canvas.name_it (name);
        }

        /* The status line: the zoom once it's zoomed, then which picture or page. */
        void tell () {
            var f = canvas.frame;
            zoom_label.label = canvas.empty () || f.fitted ? "" : "%d%%".printf ((int) Math.round (f.zoom * 100));
            if (canvas.pdf != null)
                where_label.label = "Page %d of %d".printf (canvas.page () + 1, canvas.pdf.pages);
            else
                where_label.label = list.length > 1 ? "%d of %d".printf (index + 1, list.length) : "";
            zoom_label.visible = zoom_label.label != "";
            where_label.visible = where_label.label != "";
        }

        /* Which picture or page is next: -1 back, 1 on, int.MIN the first, int.MAX the last. */
        public void step (int by) {
            if (canvas.pdf != null) {
                canvas.go_to_page (by == int.MIN ? 0 : by == int.MAX ? canvas.pdf.pages - 1 : canvas.page_beside (by));
                return;
            }
            if (list.length < 2)
                return;
            var to = by == int.MIN ? 0 : by == int.MAX ? list.length - 1 : (index + by).clamp (0, list.length - 1);
            if (to != index) {
                index = to;   // also when it can't be read: the next key goes on from there
                open (list[to]);
            }
        }

        public bool on_key (uint kv, uint code, Gdk.ModifierType state) {
            var mods = state & (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.ALT_MASK
                                | Gdk.ModifierType.SUPER_MASK | Gdk.ModifierType.SHIFT_MASK);
            if (mods == Gdk.ModifierType.CONTROL_MASK
                || mods == (Gdk.ModifierType.CONTROL_MASK | Gdk.ModifierType.SHIFT_MASK)) {   // Ctrl + plus is Shift + = on many keyboards
                switch (kv) {
                case Gdk.Key.plus:
                case Gdk.Key.equal:
                case Gdk.Key.KP_Add:
                    canvas.zoom_by (1);
                    return true;
                case Gdk.Key.minus:
                case Gdk.Key.underscore:
                case Gdk.Key.KP_Subtract:
                    canvas.zoom_by (-1);
                    return true;
                case Gdk.Key.@0:
                case Gdk.Key.KP_0:
                case Gdk.Key.KP_Insert:
                    canvas.fit ();
                    return true;
                default:
                    return false;
                }
            }
            if (mods != 0)
                return false;
            switch (kv) {
            case Gdk.Key.Escape:
                close ();
                return true;
            case Gdk.Key.Left:
            case Gdk.Key.KP_Left:
            case Gdk.Key.Page_Up:
            case Gdk.Key.KP_Page_Up:
                step (-1);
                return true;
            case Gdk.Key.Right:
            case Gdk.Key.KP_Right:
            case Gdk.Key.Page_Down:
            case Gdk.Key.KP_Page_Down:
                step (1);
                return true;
            case Gdk.Key.Home:
            case Gdk.Key.KP_Home:
                step (int.MIN);
                return true;
            case Gdk.Key.End:
            case Gdk.Key.KP_End:
                step (int.MAX);
                return true;
            case Gdk.Key.Up:
            case Gdk.Key.KP_Up:
                canvas.pan (0, -canvas.step ());
                return true;
            case Gdk.Key.Down:
            case Gdk.Key.KP_Down:
                canvas.pan (0, canvas.step ());
                return true;
            default:
                return false;
            }
        }

        // ── Changes on disk ──

        /* A file's size and time: what tells a change. "" when it's gone. */
        string stamp (string p) {
            try {
                var info = File.new_for_path (p).query_info ("standard::size,time::modified,time::modified-usec",
                                                             FileQueryInfoFlags.NONE);
                var t = info.get_modification_date_time ();
                return "%lld %s".printf (info.get_size (), t != null ? t.format ("%s.%f") : "");
            } catch (GLib.Error e) {
                return "";
            }
        }

        /* The folder it's in: the list kept up, and the file shown again when it changes
         * (a burst of events counts once, 0.2 s after the last). */
        void watch_folder () {
            var dir = Path.get_dirname (path);
            if (dir == watched)
                return;
            if (folder_watch != null)
                folder_watch.cancel ();
            folder_watch = null;
            watched = dir;
            try {
                folder_watch = File.new_for_path (dir).monitor_directory (FileMonitorFlags.WATCH_MOVES);
                folder_watch.changed.connect (() => {
                    if (folder_wait != 0)
                        Source.remove (folder_wait);
                    folder_wait = GLib.Timeout.add (200, () => {
                        folder_wait = 0;
                        on_disk ();
                        return Source.REMOVE;
                    });
                });
            } catch (GLib.Error e) {
                folder_watch = null;   // shown as it is, not followed
            }
        }

        void on_disk () {
            var now = stamp (path);
            if (now == "") {
                if (seen != "") {   // it was there: gone now
                    if (cancel != null)
                        cancel.cancel ();   // still being read: not shown after all
                    canvas.clear ();
                    problem = "%s isn't there any more.".printf (Filename.display_basename (path));
                    empty.label = problem;
                    empty.remove_css_class ("bad");   // it's gone, and that can be on purpose
                    empty.visible = true;
                    seen = "";
                    tell ();
                    read ();
                }
                return;
            }
            if (!alone) {
                list = Pictures.beside (path);
                index = int.max (0, Pictures.index_of (list, path));
                tell ();
            }
            if (now != seen)
                open (path, true);
        }

        /* A new theme: kit.css is drawn again, and the window takes it (the pages'
         * edge colour too). */
        void follow_theme () {
            try {
                style_watch = File.new_for_path (Kit.CSS ()).monitor_file (FileMonitorFlags.WATCH_MOVES);
                style_watch.changed.connect (() => {
                    if (style_wait != 0)
                        Source.remove (style_wait);
                    style_wait = GLib.Timeout.add (200, () => {
                        style_wait = 0;
                        Theme.load (true);
                        style.load_from_string (Kit.base_css ());
                        canvas.queue_draw ();
                        return Source.REMOVE;
                    });
                });
            } catch (GLib.Error e) {
                style_watch = null;
            }
        }

        public override void dispose () {
            if (cancel != null)
                cancel.cancel ();
            if (folder_wait != 0)
                Source.remove (folder_wait);
            if (style_wait != 0)
                Source.remove (style_wait);
            folder_wait = 0;
            style_wait = 0;
            if (folder_watch != null)
                folder_watch.cancel ();
            if (style_watch != null)
                style_watch.cancel ();
            if (canvas != null && canvas.pdf != null)
                canvas.pdf.stop ();
            base.dispose ();
        }
    }

    /* The file the arguments name, or why they're wrong (status 2). */
    public string? file_of (string[] args, out string? bad, out bool help) {
        bad = null;
        help = false;
        string? file = null;
        var only_files = false;
        foreach (var a in args) {
            if (!only_files && a == "--") {
                only_files = true;
                continue;
            }
            if (!only_files && (a == "-h" || a == "--help")) {
                help = true;
                continue;
            }
            if (!only_files && a.has_prefix ("-") && a != "-") {
                bad = "there's no option called %s".printf (a);
                return null;
            }
            if (file != null) {
                bad = "one file at a time";
                return null;
            }
            file = a;
        }
        if (file == null && !help)
            bad = "which file?";
        return file;
    }

#if VIEWER_MAIN
    public int main (string[] args) {
        string? bad;
        bool help;
        var file = file_of (args[1:args.length], out bad, out help);
        if (help) {
            stdout.puts (USAGE);
            return 0;
        }
        if (bad != null) {
            printerr ("viewer: %s\n\n%s", bad, USAGE);
            return 2;
        }
        var path = Common.file_given (file).get_path ();
        if (path == null) {
            printerr ("viewer: %s isn't a file on this computer.\n", file);
            return 1;
        }
        if (!FileUtils.test (path, FileTest.EXISTS)) {
            printerr ("viewer: %s isn't there.\n", file);
            return 1;
        }
        Theme.load ();
        var tests = Kit.test_windows ();
        if (tests)
            Environment.set_prgname ("rice-test");
        // each file its own window, and its own process: no D-Bus name to wait for
        var app = new Gtk.Application (tests ? null : "rice.viewer", ApplicationFlags.NON_UNIQUE);
        app.activate.connect (() => {
            var style = new Gtk.CssProvider ();
            style.load_from_string (Kit.base_css ());
            Kit.add_provider_for_display (Gdk.Display.get_default (), style, Gtk.STYLE_PROVIDER_PRIORITY_USER);
            new Window (app, path, style).present ();
        });
        var status = app.run (null);
        Posix._exit (status);   // at once: a page still being drawn, in its thread, would lose poppler from under it
        return status;
    }
#endif
}
