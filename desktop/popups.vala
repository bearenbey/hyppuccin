/* Notifications on screen: each one a surface of its own, the
 * newest on top, below the bar at the right (DESIGN.md → Space and size). They never
 * take the keyboard.
 *
 * One goes by itself after its time, and waits while the pointer is on it. The close
 * button puts it away sooner. Either way the centre keeps it, so nothing is lost, and
 * nothing needs an Undo. A click on one its app can open does that.
 *
 * NoticeBox draws a notification, here and in the centre (centre.vala). With
 * RICE_TEST_WINDOWS=1 the window is the tests' ordinary one, never a layer. */
namespace Popups {
    public const string CLOSE = "\xf3\xb0\x85\x96";   // U+F0156

    /* As wide as a drawer on screen: its content, its padding, its edge. */
    public int WIDTH () {
        Theme.load ();
        return Theme.SIZE["drawer"] + 2 * (Kit.L () + 1);
    }

    /* The one duration (DESIGN.md → Motion), ms. */
    public uint FADE () {
        Theme.load ();
        return (uint) Math.rint (Theme.MOTION * 1000);
    }

    /* A picture at the size it's shown, filling it: what doesn't fit is cut off evenly. */
    public class Shown : Object, Gdk.Paintable {
        public Gdk.Texture texture;
        public int width;
        public int height;

        public Shown (Notice.Picture picture, int width, int height) {
            texture = picture.texture ();
            this.width = width;
            this.height = height;
        }

        public int get_intrinsic_width () {
            return width;
        }

        public int get_intrinsic_height () {
            return height;
        }

        public double get_intrinsic_aspect_ratio () {
            return 0;   // its size is set: a taller row doesn't make it wider
        }

        public void snapshot (Gdk.Snapshot snapshot, double width, double height) {
            var s = (Gtk.Snapshot) snapshot;
            double w = texture.get_width (), h = texture.get_height ();
            var by = double.max (width / w, height / h);
            var clip = Graphene.Rect ();
            clip.init (0, 0, (float) width, (float) height);
            s.push_clip (clip);
            var whole = Graphene.Rect ();
            whole.init ((float) ((width - w * by) / 2), (float) ((height - h * by) / 2), (float) (w * by), (float) (h * by));
            s.append_texture (texture, whole);
            s.pop ();
        }
    }

    public Gtk.Picture framed (Notice.Picture picture, int width, int height) {
        var p = new Gtk.Picture.for_paintable (new Shown (picture, width, height));
        p.overflow = Gtk.Overflow.HIDDEN;
        p.can_shrink = false;
        p.halign = Gtk.Align.START;
        p.valign = Gtk.Align.START;
        p.add_css_class ("picture");
        return p;
    }

    /* An icon by its name or its path, or null when there's no such icon. */
    public Gtk.Image? app_icon (string name, int size) {
        Gtk.Image? image = null;
        if (name.has_prefix ("/")) {
            if (FileUtils.test (name, FileTest.IS_REGULAR))   // its app may have deleted it since
                image = new Gtk.Image.from_file (name);
        } else if (name != "" && Gtk.IconTheme.get_for_display (Gdk.Display.get_default ()).has_icon (name)) {
            image = new Gtk.Image.from_icon_name (name);
        }
        if (image != null) {
            image.pixel_size = size;
            image.valign = Gtk.Align.START;
        }
        return image;
    }

    /* What's on the left: its own picture with its app's icon in the corner, or the icon. */
    public Gtk.Widget? face (Notice.Notice n) {
        if (n.picture == null)
            return app_icon (n.icon, Theme.SIZE["icon_lg"]);
        var over = new Gtk.Overlay ();
        over.child = framed (n.picture, Theme.SIZE["icon_lg"], Theme.SIZE["icon_lg"]);
        over.valign = Gtk.Align.START;
        var badge = app_icon (n.icon, Theme.SIZE["icon"]);
        if (badge != null) {
            badge.halign = Gtk.Align.END;
            badge.valign = Gtk.Align.END;
            over.add_overlay (badge);
        }
        return over;
    }

    /* Onto the clipboard, marked as a secret, so the clipboard history leaves it out.
     * → whether it's there now */
    public bool copy (string text) {
        try {
            var p = new Subprocess.newv ({"wl-copy", "--sensitive"}, SubprocessFlags.STDIN_PIPE
                                         | SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE);
            p.communicate_utf8 (text, null, null, null);
            return p.get_successful ();
        } catch (Error e) {
            return false;
        }
    }

    public delegate void ActFunc (string key);

    /* Long text wraps, at most `lines` of it, and the rest ends in …. */
    Gtk.Label wrapped (Gtk.Label l, int lines) {
        l.lines = lines;
        l.wrap = true;
        l.wrap_mode = Pango.WrapMode.WORD_CHAR;
        l.ellipsize = Pango.EllipsizeMode.END;
        return l;
    }

    /* A notification. act (key) does one of its actions ("default": a click on it);
     * close is the button in its corner, which tip names. popup: on screen, a surface;
     * else a card in the centre, which says when it came.
     *
     * Gtk.Overlay can't be subclassed: this is an overlay of its own, its content with
     * the close button over it, both measured (BinLayout), its CSS name "overlay". */
    public class NoticeBox : Gtk.Widget {
        public Notice.Notice notice;
        public ActFunc act;
        public Gtk.Label? time = null;
        public GenericArray<Gtk.Button> buttons = new GenericArray<Gtk.Button> ();
        public Gtk.Button close;

        static construct {
            set_css_name ("overlay");
            set_layout_manager_type (typeof (Gtk.BinLayout));
        }

        public NoticeBox (Notice.Notice n, owned ActFunc act, owned Kit.Callback close, string tip, bool popup = false) {
            var kind = n.urgency == Notice.LOW ? "low" : n.urgency == Notice.CRITICAL ? "critical" : "normal";
            add_css_class (popup ? "panel" : "card");
            add_css_class ("notice");
            add_css_class (kind);
            notice = n;
            this.act = (owned) act;
            var summary = wrapped (Panel.label (n.summary, {"summary"}), 2);
            summary.hexpand = true;
            if (popup) {
                summary.margin_end = Kit.XL ();   // clear of the close button
            } else {
                time = Panel.label (Updates.ago (n.at), {"time"}, 1);
                time.valign = Gtk.Align.START;
            }
            var text = Panel.vbox ({Panel.hbox ({summary, time})}, Kit.XS ());
            text.hexpand = true;
            text.valign = Gtk.Align.CENTER;
            if (n.body != "") {
                var body = wrapped (Panel.label ("", {"body"}), popup ? 5 : 10);
                body.set_markup (n.body);
                body.activate_link.connect ((url) => {
                    Panel.sh ({"xdg-open", url});
                    return true;
                });
                text.append (body);
            }
            if (n.preview != null) {
                double w = n.preview.width, h = n.preview.height;
                var by = double.min (double.min (Notice.PREVIEW[0] / w, Notice.PREVIEW[1] / h), 1);
                text.append (framed (n.preview, (int) Math.rint (w * by), (int) Math.rint (h * by)));
            }
            if (n.value != null)
                text.append (Panel.meter ((int) n.value / 100.0));

            foreach (var a in n.actions)
                buttons.add (Panel.pill (a.label, acting (this, a.key)));
            var code = n.code;
            if (code != null && code != "")
                buttons.add (Panel.pill ("Copy " + code, copying (this)));
            Gtk.Widget?[] inside_rows = {Panel.hbox ({face (n), text}, Kit.M ())};
            for (var i = 0; i < buttons.length; i += 3) {
                Gtk.Button[] three = {};
                for (var j = i; j < i + 3 && j < buttons.length; j++)
                    three += buttons[j];
                inside_rows += Panel.pill_row (three);
            }
            var inside = Panel.vbox (inside_rows, Kit.S ());
            int side = popup ? Kit.L () : Kit.M (), top = popup ? Kit.L () : Kit.S ();   // a surface's padding, a card's inset
            inside.margin_start = side;
            inside.margin_end = side;
            inside.margin_top = top;
            inside.margin_bottom = top;
            inside.set_parent (this);
            this.close = Panel.button (CLOSE, (owned) close, {"flat", "icon", "close"}, tip);
            this.close.halign = Gtk.Align.END;
            this.close.valign = Gtk.Align.START;
            this.close.margin_top = popup ? Kit.M () : Kit.XS ();   // level with the title
            this.close.margin_end = popup ? Kit.S () : Kit.XS ();
            this.close.set_parent (this);   // over it, and measured: never lower than the button

            if (n.default) {
                add_css_class ("acts");
                var click = new Gtk.GestureClick ();
                click.button = Gdk.BUTTON_PRIMARY;
                click.released.connect (() => this.act ("default"));
                add_controller (click);
            }
        }

        // What its buttons do. A callback made in a method of the box would keep the box, and
        // the box keeps its buttons: neither would ever go. So these are static, and hold the
        // box only while they run.

        static Kit.Callback acting (NoticeBox box, string key) {
            unowned NoticeBox its = box;
            return () => {
                NoticeBox held = its;   // the action may take it off the screen
                held.act (key);
            };
        }

        static Kit.Callback copying (NoticeBox box) {
            unowned NoticeBox its = box;
            return () => {
                NoticeBox held = its;
                held.copy_code ();
            };
        }

        public override void dispose () {
            Gtk.Widget? child;
            while ((child = get_first_child ()) != null)
                child.unparent ();
            base.dispose ();
        }

        public void copy_code () {
            buttons[buttons.length - 1].set_label (copy (notice.code) ? "Copied" : "Not copied");
        }

        /* How long ago it came, as time goes by. */
        public void tick () {
            if (time != null)
                time.set_label (Updates.ago (notice.at));
        }
    }

    /* The notifications on screen, one window that's as big as they are. store: where
     * they come from and what closes them (Store.Store). */
    public class Popups : Gtk.Window, Store.OnScreen {
        public Store.Store store;
        public Gtk.Box column;
        public HashTable<uint, Gtk.Revealer> boxes = new HashTable<uint, Gtk.Revealer> (direct_hash, direct_equal);   // id → its Gtk.Revealer, which fades it
        uint[] order = {};   // the ids in boxes, in the order they came
        public HashTable<uint, uint> timers = new HashTable<uint, uint> (direct_hash, direct_equal);   // id → when it goes
        public bool layered = !Kit.test_windows ();   // a layer; else the tests' ordinary window

        public Popups (Gtk.Application app, Store.Store store) {
            Object (application: app);
            if (layered) {
                GtkLayerShell.init_for_window (this);
                GtkLayerShell.set_namespace (this, "notifications");
                GtkLayerShell.set_layer (this, GtkLayerShell.Layer.OVERLAY);
                foreach (var edge in new GtkLayerShell.Edge[] {GtkLayerShell.Edge.TOP, GtkLayerShell.Edge.RIGHT}) {
                    GtkLayerShell.set_anchor (this, edge, true);   // below the bar, which keeps its own room
                    GtkLayerShell.set_margin (this, edge, Theme.GAPS_OUT);
                }
                GtkLayerShell.set_keyboard_mode (this, GtkLayerShell.KeyboardMode.NONE);
            }
            this.store = store;
            column = Panel.vbox ({}, Kit.S ());
            set_child (new Panel.Fit (column));
        }

        public uint[] shown () {
            return order;
        }

        /* Show a notification, the newest on top; one that's there already changes in place. */
        public new void show (Notice.Notice n) {
            var box = new NoticeBox (n, (key) => store.act (n.id, key), () => store.put_away (n.id), "Put away", true);
            box.set_size_request (WIDTH (), -1);
            var hover = new Gtk.EventControllerMotion ();   // it waits while the pointer is on it
            hover.enter.connect (() => wait (n.id));
            hover.leave.connect (() => count_down (n));
            box.add_controller (hover);
            var fade = boxes[n.id];
            if (fade != null) {   // one that's fading out isn't there any more
                fade.set_child (box);
            } else {
                var first = boxes.size () == 0;   // the window itself fades in then (Hyprland)
                fade = new Gtk.Revealer ();
                fade.child = box;
                fade.transition_type = Gtk.RevealerTransitionType.CROSSFADE;
                fade.transition_duration = FADE ();
                fade.reveal_child = first;
                boxes[n.id] = fade;
                uint[] more = order;
                more += n.id;
                order = more;
                column.prepend (fade);
            }
            make_room (n.id);
            count_down (n);
            present ();
            fade.set_reveal_child (true);
            var said = n.plain != "" ? "%s. %s".printf (n.summary, n.plain) : n.summary;   // for the screen reader
            announce (said, n.urgency == Notice.CRITICAL ? Gtk.AccessibleAnnouncementPriority.HIGH
                                                         : Gtk.AccessibleAnnouncementPriority.MEDIUM);
        }

        /* When they'd run off the screen, the oldest wait in the centre, critical ones last. */
        public void make_room (uint newest) {
            while (boxes.size () > 1 && height () > room ()) {
                uint oldest = 0;
                foreach (var i in order) {
                    if (i == newest)
                        continue;
                    if (oldest == 0)
                        oldest = i;
                    if (notice (i).urgency != Notice.CRITICAL) {
                        oldest = i;
                        break;
                    }
                }
                take (oldest, false);   // its room is needed now
                store.put_away (oldest);
            }
        }

        /* How high they are together, without those that are fading out. */
        public int height () {
            var sum = 0;
            foreach (var i in order) {
                int min, nat, mb, nb;
                boxes[i].get_child ().measure (Gtk.Orientation.VERTICAL, WIDTH (), out min, out nat, out mb, out nb);
                sum += nat;
            }
            return sum + Kit.S () * ((int) boxes.size () - 1);
        }

        public Notice.Notice notice (uint i) {
            return ((NoticeBox) boxes[i].get_child ()).notice;
        }

        /* The height there is for them, on the smallest screen: they show on the one in use. */
        public static int room () {
            Theme.load ();
            var screens = Gdk.Display.get_default ().get_monitors ();
            int? least = null;
            for (uint i = 0; i < screens.get_n_items (); i++) {
                var h = ((Gdk.Monitor) screens.get_item (i)).get_geometry ().height;
                least = least == null ? h : int.min ((int) least, h);
            }
            if (least == null)   // no screen for a moment: none is in the way
                return int.MAX;
            return (int) least - Theme.BAR_HEIGHT - 3 * Theme.GAPS_OUT;
        }

        public void count_down (Notice.Notice n) {
            wait (n.id);
            if (n.timeout != 0 && boxes.contains (n.id)) {
                var id = n.id;
                timers[id] = Timeout.add (n.timeout, () => time_is_up (id));
            }
        }

        public void wait (uint i) {
            if (timers.contains (i)) {
                Source.remove (timers[i]);
                timers.remove (i);
            }
        }

        bool time_is_up (uint i) {
            timers.remove (i);
            store.expired (i);
            return Source.REMOVE;
        }

        /* Take one off the screen: it fades out, and the last one with the window. */
        public void take (uint i, bool fade = true) {
            wait (i);
            var box = boxes[i];
            if (box == null)
                return;
            boxes.remove (i);
            uint[] rest = {};
            foreach (var k in order)
                if (k != i)
                    rest += k;
            order = rest;
            if (boxes.size () == 0)
                set_visible (false);
            if (boxes.size () == 0 || !fade || FADE () == 0) {
                column.remove (box);
                return;
            }
            box.can_target = false;
            box.set_reveal_child (false);
            Timeout.add (FADE (), () => {
                if (box.get_parent () != null)
                    column.remove (box);
                return Source.REMOVE;
            });
        }

        /* Take them all off the screen. */
        public void clear () {
            foreach (var i in shown ())
                take (i);
        }
    }
}
