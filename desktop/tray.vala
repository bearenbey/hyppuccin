/* The tray: the status icons apps put in the bar, and their menus.
 * Apps speak two D-Bus protocols for this: StatusNotifierItem (an icon, a tooltip,
 * clicks) and dbusmenu (the menu behind it). The tray is both ends at once. As the
 * watcher, it's where apps tell that they have an icon; as the host, it shows them.
 *
 * Tray keeps the icons for every bar: attach () gives it each bar's tray box. Only one
 * program can be the watcher: while another has the name, the tray waits in line and
 * stays empty. Apps tell the new watcher again when it comes, as the protocol asks of
 * them.
 *
 * A passive icon is hidden. The left button activates the app (or opens its menu, when
 * the icon is only a menu), the middle one does its second action, the right one opens
 * the menu, and the wheel scrolls it. */
namespace Tray {
    [CCode (cname = "TRAY_WATCHER_NAME")]   // TRAY_WATCHER is the class's in C
    public const string WATCHER = "org.kde.StatusNotifierWatcher";
    public const string WATCHER_PATH = "/StatusNotifierWatcher";
    [CCode (cname = "TRAY_ITEM_NAME")]   // TRAY_ITEM is the class's in C
    public const string ITEM = "org.kde.StatusNotifierItem";
    public const string ITEM_PATH = "/StatusNotifierItem";
    public const string MENU = "com.canonical.dbusmenu";
    public const string PROPS = "org.freedesktop.DBus.Properties";
    public const string[] NO_MENU = {"", "/", "/NO_DBUSMENU"};   // what apps without a menu give as its path

    /* The bar's icon size. */
    public int SIZE () {
        Theme.load ();
        return Theme.TYPE["large"];
    }

    public delegate void Done (Variant result);
    public delegate void Failed (Error why);
    public delegate void KeyFunc (string key);
    public delegate void Changed ();
    public delegate void Clicked (int id);
    public delegate void Pop (Icon icon, MenuModel model, SimpleActionGroup actions);

    /* A D-Bus call that doesn't wait: done (result) when it's answered, failed () when
     * it isn't (the app is gone, is slow, or doesn't know the method). reply: the answer's type. */
    public void call (DBusConnection conn, string name, string path, string iface, string method,
                      Variant? args = null, string? reply = null, owned Done? done = null, owned Failed? failed = null) {
        conn.call.begin (name, path, iface, method, args, reply != null ? new VariantType (reply) : null,
                         DBusCallFlags.NONE, 5000, null, (obj, res) => {
            Variant result;
            try {
                result = conn.call.end (res);
            } catch (Error e) {
                if (failed != null)
                    failed (e);
                return;
            }
            if (done != null)
                done (result);
        });
    }

    /* The watcher's face on the bus: org.kde.StatusNotifierWatcher; Watcher does the
     * work. */
    [DBus (name = "org.kde.StatusNotifierWatcher")]
    public class WatcherObject : Object {
        unowned Watcher watcher;

        public WatcherObject (Watcher watcher) {
            this.watcher = watcher;
        }

        public void register_status_notifier_item (string service, BusName sender) throws DBusError, IOError {
            watcher.register_item (service, sender);
        }

        public void register_status_notifier_host (string service) throws DBusError, IOError {
            watcher.emit ("StatusNotifierHostRegistered");
        }

        public string[] registered_status_notifier_items {
            owned get {
                return watcher.keys ();
            }
        }

        public bool is_status_notifier_host_registered {
            get {
                return true;
            }
        }

        public int protocol_version {
            get {
                return 0;
            }
        }

        // emitted by Watcher.emit, on the bus itself; here for the interface's description
        public signal void status_notifier_item_registered (string service);
        public signal void status_notifier_item_unregistered (string service);
        public signal void status_notifier_host_registered ();
    }

    /* org.kde.StatusNotifierWatcher: an app registers its icon here. added (key) and
     * removed (key) tell the tray; a key is the app's bus name and the icon's path. */
    public class Watcher : Object {
        public DBusConnection conn;
        KeyFunc added;
        KeyFunc removed;
        public HashTable<string, uint> items = new HashTable<string, uint> (str_hash, str_equal);   // key → the watch on its app's bus name
        GenericArray<string> order = new GenericArray<string> ();   // items' keys, in the order they came
        public bool @owned = false;   // whether the name is this one's now (for the tests)
        WatcherObject face;
        uint object;
        uint name;
        uint host;

        public Watcher (DBusConnection conn, owned KeyFunc added, owned KeyFunc removed) throws IOError {
            this.conn = conn;
            this.added = (owned) added;
            this.removed = (owned) removed;
            face = new WatcherObject (this);
            object = conn.register_object (WATCHER_PATH, face);
            // in line for the name (no DO_NOT_QUEUE): it comes when its other owner leaves
            name = Bus.own_name_on_connection (conn, WATCHER, BusNameOwnerFlags.NONE, acquired, lost);
            // the host: some apps show their icon only once there is one
            host = Bus.own_name_on_connection (conn, "org.kde.StatusNotifierHost-%d".printf ((int) Posix.getpid ()),
                                               BusNameOwnerFlags.NONE, null, null);
        }

        void acquired (DBusConnection conn, string name) {
            @owned = true;
            emit ("StatusNotifierHostRegistered");
        }

        void lost (DBusConnection conn, string name) {
            @owned = false;
            foreach (var key in keys ())   // it's another watcher's now: they tell that one
                gone (key);
        }

        /* RegisterStatusNotifierItem: an app gives its bus name, or only its icon's path
         * (then it's the sender's). */
        public void register_item (string service, string sender) {
            string bus, path;
            if (service.has_prefix ("/")) {
                bus = sender;
                path = service;
            } else {
                bus = service;
                path = ITEM_PATH;
            }
            var key = bus + path;
            if (!(key in items)) {
                items[key] = Bus.watch_name_on_connection (conn, bus, BusNameWatcherFlags.NONE, null,
                                                           (c, n) => gone (key));
                order.add (key);
                emit ("StatusNotifierItemRegistered", key);
            }
            added (key);   // one that's there already registers again when it's new inside: read afresh
        }

        /* RegisteredStatusNotifierItems. */
        public string[] keys () {
            return keys_of (order);
        }

        public void gone (string key) {
            if (!(key in items))
                return;
            var watch = items[key];
            items.remove (key);
            drop (order, key);
            Bus.unwatch_name (watch);
            emit ("StatusNotifierItemUnregistered", key);
            removed (key);
        }

        public void emit (string signal, string? arg = null) {
            try {
                conn.emit_signal (null, WATCHER_PATH, WATCHER, signal,
                                  arg != null ? new Variant.tuple ({new Variant.string (arg)}) : null);
            } catch (Error e) {
            }
        }

        public void close () {
            foreach (var key in keys ())
                gone (key);
            Bus.unown_name (name);
            Bus.unown_name (host);
            conn.unregister_object (object);
        }
    }

    /* One of an app's own pictures: ARGB, in network byte order. */
    public class Pixmap : Object {
        public int w;
        public int h;
        public Bytes data;

        public Pixmap (int w, int h, Bytes data) {
            this.w = w;
            this.h = h;
            this.data = data;
        }
    }

    /* One app's icon: its properties (props), read again whenever it says they've
     * changed. changed () is told when they have. */
    public class Item : Object {
        public DBusConnection conn;
        public string key;
        Changed changed;
        public string bus;
        public string path;
        public HashTable<string, Variant> props = new HashTable<string, Variant> (str_hash, str_equal);
        public HashTable<string, GenericArray<Pixmap>> pixmaps =
            new HashTable<string, GenericArray<Pixmap>> (str_hash, str_equal);
        public uint pending = 0;
        uint sub;
        int tries = 0;   // how often it didn't answer, one after the other

        public Item (DBusConnection conn, string key, owned Changed changed) {
            this.conn = conn;
            this.key = key;
            this.changed = (owned) changed;
            var slash = key.index_of ("/");
            bus = slash < 0 ? key : key.substring (0, slash);
            path = slash < 0 ? "" : key.substring (slash);
            sub = conn.signal_subscribe (bus, ITEM, null, path, null, DBusSignalFlags.NONE, on_signal);
            fetch ();
        }

        void on_signal (DBusConnection conn, string? sender, string path, string iface, string name, Variant params) {
            if (name == "NewStatus" && params.n_children () > 0 && params.get_child_value (0).is_of_type (VariantType.STRING)) {
                props["Status"] = params.get_child_value (0);   // it says the status itself
                changed ();
            }
            if (pending == 0)   // a burst of New… signals: read once
                pending = Timeout.add (50, fetch);
        }

        public bool fetch () {
            pending = 0;
            call (conn, bus, path, PROPS, "GetAll", new Variant.tuple ({new Variant.string (ITEM)}), "(a{sv})", got, again);
            return Source.REMOVE;
        }

        /* It didn't answer: some register before their icon is there, and a computer that's
         * logging in is slow. Asked again after 1, 2, 4, 8 and 16 s. */
        void again (Error why) {
            if (sub == 0 || pending != 0 || tries >= 5)
                return;
            pending = Timeout.add (1000 << tries, fetch);
            tries++;
        }

        void got (Variant result) {
            tries = 0;
            var props = new HashTable<string, Variant> (str_hash, str_equal);
            var pixmaps = new HashTable<string, GenericArray<Pixmap>> (str_hash, str_equal);
            var found = result.get_child_value (0);
            for (size_t i = 0; i < found.n_children (); i++) {
                var entry = found.get_child_value (i);
                var key = entry.get_child_value (0).get_string ();
                var value = entry.get_child_value (1).get_variant ();
                if (key.has_suffix ("Pixmap")) {   // the raw bytes, not a list of numbers
                    if (!value.is_of_type (new VariantType ("a(iiay)")))
                        continue;
                    var each = new GenericArray<Pixmap> ();
                    for (size_t j = 0; j < value.n_children (); j++) {
                        var s = value.get_child_value (j);
                        each.add (new Pixmap (s.get_child_value (0).get_int32 (), s.get_child_value (1).get_int32 (),
                                              s.get_child_value (2).get_data_as_bytes ()));
                    }
                    pixmaps[key] = each;
                } else {
                    props[key] = value;
                }
            }
            this.props = props;
            this.pixmaps = pixmaps;
            changed ();
        }

        /* A property as text (a string or an object path), or null. */
        public string? text (string name) {
            var v = props[name];
            if (v == null || !(v.is_of_type (VariantType.STRING) || v.is_of_type (VariantType.OBJECT_PATH)))
                return null;
            return v.get_string ();
        }

        /* A property as true or false: there, and not false, 0 or empty. */
        public bool truthy (string name) {
            var v = props[name];
            if (v == null)
                return false;
            if (v.is_of_type (VariantType.BOOLEAN))
                return v.get_boolean ();
            if (v.is_of_type (VariantType.STRING) || v.is_of_type (VariantType.OBJECT_PATH))
                return v.get_string () != "";
            foreach (var number in new string[] {"y", "n", "q", "i", "u", "x", "t", "d"})
                if (v.is_of_type (new VariantType (number)))   // the zero of each is all zero bytes
                    return !v.equal (new Variant.from_bytes (new VariantType (number), new Bytes (new uint8[v.get_size ()]), true));
            if (v.is_container ())
                return v.n_children () > 0;
            return true;
        }

        /* Tell the app: Activate, SecondaryActivate, ContextMenu ("(ii)": x, y); Scroll
         * ("(is)": delta, orientation). */
        public void ask (string method, Variant args, owned Failed? failed = null) {
            call (conn, bus, path, ITEM, method, args, null, null, (owned) failed);
        }

        public void close () {
            conn.signal_unsubscribe (sub);
            sub = 0;
            if (pending != 0)
                Source.remove (pending);
            pending = 0;
        }
    }

    /* A list's texts, copied (to change the list while going through them). */
    string[] keys_of (GenericArray<string> list) {
        string[] found = {};
        foreach (var k in list.data)
            found += k;
        return found;
    }

    /* Take key out of a list (its own text: remove () would look for the same pointer). */
    void drop (GenericArray<string> list, string key) {
        for (uint i = 0; i < list.length; i++)
            if (list[i] == key) {
                list.remove_index (i);
                return;
            }
    }

    /* "(ii)": the position Activate, SecondaryActivate and ContextMenu take. */
    Variant at (int x, int y) {
        return new Variant.tuple ({new Variant.int32 (x), new Variant.int32 (y)});
    }

    /* The app's own picture closest to size (a little bigger is better than smaller), as
     * a texture: ARGB, in network byte order. */
    public Gdk.Texture? texture (GenericArray<Pixmap> pixmaps, int size) {
        Pixmap? best = null;
        foreach (var p in pixmaps.data) {
            if (!(p.w > 0 && p.h > 0 && p.data.get_size () == (size_t) p.w * p.h * 4))
                continue;
            if (best == null || closer (p, best, size))
                best = p;
        }
        if (best == null)
            return null;
        return new Gdk.MemoryTexture (best.w, best.h, Gdk.MemoryFormat.A8R8G8B8, best.data, best.w * 4);
    }

    /* (w < size, |w − size|) of a below b's: bigger or the same first, then the closest. */
    bool closer (Pixmap a, Pixmap b, int size) {
        var a_small = a.w < size, b_small = b.w < size;
        if (a_small != b_small)
            return !a_small;
        return (a.w - size).abs () < (b.w - size).abs ();
    }

    /* menu_model ()'s clicked, held while the menu is built. */
    class Clicker : Object {
        public Clicked fn;

        public Clicker (owned Clicked fn) {
            this.fn = (owned) fn;
        }
    }

    /* A dbusmenu layout ((ia{sv}av): id, properties, children) as a Gio menu: separators
     * start a new section; every item an action in actions, which calls clicked (id). */
    public GLib.Menu menu_model (Variant layout, SimpleActionGroup actions, owned Clicked clicked) {
        return build_menu (layout, actions, new Clicker ((owned) clicked));
    }

    Variant? prop (Variant props, string key) {
        return props.lookup_value (key, null);
    }

    string? prop_text (Variant props, string key) {
        var v = prop (props, key);
        return v != null && v.is_of_type (VariantType.STRING) ? v.get_string () : null;
    }

    /* A property: true unless it's there and false, 0 or empty (visible, enabled). */
    bool prop_on (Variant props, string key) {
        var v = prop (props, key);
        if (v == null)
            return true;
        if (v.is_of_type (VariantType.BOOLEAN))
            return v.get_boolean ();
        if (v.is_of_type (VariantType.INT32))
            return v.get_int32 () != 0;
        if (v.is_of_type (VariantType.STRING))
            return v.get_string () != "";
        return true;
    }

    /* toggle-state == 1 (a number, or true). */
    bool toggled (Variant props) {
        var v = prop (props, "toggle-state");
        if (v == null)
            return false;
        if (v.is_of_type (VariantType.INT32))
            return v.get_int32 () == 1;
        if (v.is_of_type (VariantType.BOOLEAN))
            return v.get_boolean ();
        return false;
    }

    GLib.Menu build_menu (Variant layout, SimpleActionGroup actions, Clicker clicked) {
        var menu = new GLib.Menu ();
        var section = new GLib.Menu ();
        var children = layout.get_child_value (2);
        for (size_t i = 0; i < children.n_children (); i++) {
            var child = children.get_child_value (i).get_variant ();
            if (!child.is_of_type (new VariantType ("(ia{sv}av)")))   // reading it as one would end the desktop
                continue;
            var cid = child.get_child_value (0).get_int32 ();
            var props = child.get_child_value (1);
            var kids = child.get_child_value (2);
            if (!prop_on (props, "visible"))
                continue;
            if (prop_text (props, "type") == "separator") {
                if (section.get_n_items () > 0) {
                    menu.append_section (null, section);
                    section = new GLib.Menu ();
                }
                continue;
            }
            var label = prop_text (props, "label") ?? "";   // dbusmenu marks keys with _ as GTK does
            if (kids.n_children () > 0 || prop_text (props, "children-display") == "submenu") {
                section.append_submenu (label, build_menu (child, actions, clicked));
                continue;
            }
            var name = "i%d".printf (cid);
            var toggle = prop_text (props, "toggle-type") ?? "";
            SimpleAction action;
            if (toggle == "checkmark")
                action = new SimpleAction.stateful (name, null, new Variant.boolean (toggled (props)));
            else if (toggle == "radio")
                action = new SimpleAction.stateful (name, null, new Variant.string (toggled (props) ? "on" : "off"));
            else
                action = new SimpleAction (name, null);
            action.set_enabled (prop_on (props, "enabled"));
            var id = cid;
            action.activate.connect (() => clicked.fn (id));   // the app sets the new state itself
            actions.add_action (action);
            var item = new MenuItem (label, null);
            if (toggle == "radio")
                item.set_action_and_target_value ("tray." + name, new Variant.string ("on"));
            else
                item.set_detailed_action ("tray." + name);
            section.append_item (item);
        }
        if (section.get_n_items () > 0)
            menu.append_section (null, section);
        return menu;
    }

    /* One app's icon in one bar: its image (GtkImage can't be built on in C, so it's
     * held, not extended). */
    public class Icon : Object {
        public unowned Tray tray;
        public Item item;
        public Gtk.Image image;
        public string? shown = null;

        public Icon (Tray tray, Item item) {
            this.tray = tray;
            this.item = item;
            image = new Gtk.Image ();
            image.add_css_class ("tray-item");
            image.pixel_size = SIZE ();
            listen (this);
        }

        /* Its clicks and its wheel. Static, and the icon unowned: a handler written in a method
         * keeps the method's object, so the icon and its image would keep each other. The bar's
         * box keeps both, and lets go of them together (Box.take_out). */
        static void listen (Icon icon) {
            unowned Icon me = icon;
            var click = new Gtk.GestureClick ();
            click.button = 0;
            click.pressed.connect ((gesture, n, x, y) => me.tray.clicked (me, gesture.get_current_button ()));
            icon.image.add_controller (click);
            var wheel = new Gtk.EventControllerScroll (Gtk.EventControllerScrollFlags.VERTICAL
                                                       | Gtk.EventControllerScrollFlags.DISCRETE);
            wheel.scroll.connect ((dx, dy) => {
                me.item.ask ("Scroll", new Variant.tuple ({new Variant.int32 (dy < 0 ? -1 : 1),
                                                           new Variant.string ("vertical")}));
                return true;
            });
            icon.image.add_controller (wheel);
            var held = WeakRef (icon);   // the image may outlive the icon, while its bar goes
            icon.image.notify["scale-factor"].connect (() => {
                var there = (Icon?) held.get ();
                if (there != null)
                    there.show ();   // an app's own picture is picked by the screen's scale
            });
        }

        public void show () {
            var p = item.props;
            var pix = item.pixmaps;
            var status = item.text ("Status") ?? "Active";
            image.set_visible (p.size () > 0 && status != "Passive");
            var attention = status == "NeedsAttention";
            image.set_css_classes (attention ? new string[] {"tray-item", "needs-attention"} : new string[] {"tray-item"});
            var title = "";
            var tip = p["ToolTip"];
            if (tip != null && tip.is_container () && tip.n_children () > 2) {
                var t = tip.get_child_value (2);
                if (t.is_of_type (VariantType.STRING))
                    title = t.get_string ();
            }
            if (title == "")
                title = item.text ("Title") ?? "";
            if (title == "")
                title = item.text ("Id") ?? "";
            image.set_tooltip_text (title != "" ? title : null);   // its name: the icon shows only a picture
            var name = (attention ? item.text ("AttentionIconName") : null) ?? "";
            var pixmaps = attention ? pix["AttentionIconPixmap"] : null;
            if (pixmaps == null || texture (pixmaps, SIZE ()) == null) {   // none, or none that's whole
                pixmaps = pix["IconPixmap"];
                if (name == "")
                    name = item.text ("IconName") ?? "";
            }
            if (pixmaps == null)
                pixmaps = new GenericArray<Pixmap> ();
            var theme = Gtk.IconTheme.get_for_display (Gdk.Display.get_default ());
            var where = item.text ("IconThemePath");
            if (where != null && where != "") {
                var known = false;
                var paths = theme.get_search_path ();
                if (paths != null)
                    foreach (var d in paths)
                        known = known || d == where;
                if (!known) {
                    theme.add_search_path (where);
                    tray.extra.add (where);
                }
            }
            string want;
            if (name.has_prefix ("/") && FileUtils.test (name, FileTest.IS_REGULAR)) {
                Posix.Stat st;   // written again under the same name, it's another picture
                want = "file %lld.%ld ".printf (Posix.stat (name, out st) == 0 ? (int64) st.st_mtim.tv_sec : 0,
                                                (long) st.st_mtim.tv_nsec) + name;
            } else if (name != "" && theme.has_icon (name)) {
                want = "name " + name;
            } else if (pixmaps.length > 0) {
                var s = new StringBuilder ("pixmap %d".printf (image.get_scale_factor ()));
                foreach (var m in pixmaps.data)
                    s.append (" %dx%d:%u".printf (m.w, m.h, m.data.hash ()));
                want = s.str;
            } else {
                want = "name " + (name != "" ? name : "image-missing");
            }
            if (want != shown) {
                shown = want;
                if (want.has_prefix ("file "))
                    image.set_from_file (name);
                else if (want.has_prefix ("pixmap")) {
                    var picture = texture (pixmaps, SIZE () * image.get_scale_factor ());
                    if (picture != null)
                        image.set_from_paintable (picture);
                    else   // none of them is whole: still something to click
                        image.set_from_icon_name ("image-missing");
                } else
                    image.set_from_icon_name (want.substring (5));
            }
        }
    }

    /* A bar's tray box, and its icons by key. */
    public class Box : Object {
        public Gtk.Box box;
        public HashTable<string, Icon> icons = new HashTable<string, Icon> (str_hash, str_equal);

        public Box (Gtk.Box box) {
            this.box = box;
        }

        /* An icon goes: its menu first, if it's open, as the menu's items keep the icon. */
        public void take_out (string key) {
            var image = icons[key].image;
            for (var menu = image.get_first_child (); menu != null; menu = image.get_first_child ())
                menu.unparent ();
            box.remove (image);
            icons.remove (key);
        }
    }

    /* The icons of every app in the tray, in each bar given to attach (). */
    public class Tray : Object {
        public DBusConnection conn;
        public HashTable<string, Item> items = new HashTable<string, Item> (str_hash, str_equal);   // key → Item
        public GenericArray<string> order = new GenericArray<string> ();   // items' keys, in the order they came
        public GenericArray<Box> boxes = new GenericArray<Box> ();
        public Watcher watcher;
        public GenericSet<string> extra = new GenericSet<string> (str_hash, str_equal);   // icon folders of apps, in the theme's search path
        public Pop pop;   // shows a menu under its icon (the tests note it instead)

        public Tray (DBusConnection? conn = null) throws Error {
            this.conn = conn ?? Bus.get_sync (BusType.SESSION);
            pop = popup;
            watcher = new Watcher (this.conn, added, removed);
        }

        public void attach (Gtk.Box[] boxes) {
            foreach (var b in this.boxes.data)
                foreach (var key in b.icons.get_keys_as_array ())
                    b.take_out (key);
            this.boxes = new GenericArray<Box> ();
            foreach (var b in boxes)
                this.boxes.add (new Box (b));
            render ();
        }

        public void added (string key) {
            if (!(key in items)) {
                items[key] = new Item (conn, key, render);
                order.add (key);
                render ();
            } else {
                items[key].fetch ();
            }
        }

        public void removed (string key) {
            var item = items[key];
            if (item != null) {
                items.remove (key);
                drop (order, key);
                item.close ();
                leave (item.text ("IconThemePath"));
                render ();
            }
        }

        /* Take an app's icon folder out of the places icons are looked for, once no other app
         * names it: some make a new one each time they start. */
        void leave (string? where) {
            if (where == null || !(where in extra))
                return;
            foreach (var item in items.get_values ())
                if (item.text ("IconThemePath") == where)
                    return;
            extra.remove (where);
            var theme = Gtk.IconTheme.get_for_display (Gdk.Display.get_default ());
            string[] kept = {};
            foreach (var d in theme.get_search_path () ?? new string[0])
                if (d != where)
                    kept += d;
            theme.set_search_path (kept);
        }

        public void render () {
            foreach (var b in boxes.data) {
                string[] shown = {};
                foreach (var key in b.icons.get_keys ())
                    shown += key;
                foreach (var key in shown)
                    if (!(key in items))
                        b.take_out (key);
                var any = false;
                foreach (var key in order.data) {
                    if (!(key in b.icons)) {
                        b.icons[key] = new Icon (this, items[key]);
                        b.box.append (b.icons[key].image);
                    }
                    b.icons[key].show ();
                    any = any || b.icons[key].image.get_visible ();
                }
                b.box.set_visible (any);
            }
        }

        public void clicked (Icon icon, uint button) {
            var item = icon.item;
            var has_menu = !((item.text ("Menu") ?? "") in NO_MENU);
            if (button == 1 && !(has_menu && item.truthy ("ItemIsMenu"))) {
                // an app without Activate: its menu, if it has one
                if (has_menu)
                    item.ask ("Activate", at (0, 0), (why) => {
                        // one that's only slow opens its window yet: no menu on top of it
                        if (why is DBusError.UNKNOWN_METHOD || why is DBusError.UNKNOWN_INTERFACE || why is DBusError.UNKNOWN_OBJECT)
                            menu (icon);
                    });
                else
                    item.ask ("Activate", at (0, 0));
            } else if (button == 2) {
                item.ask ("SecondaryActivate", at (0, 0));
            } else if (has_menu) {
                menu (icon);
            } else if (button == 3) {
                item.ask ("ContextMenu", at (0, 0));
            }
        }

        /* The app's menu, under its icon: it's told it's about to show, so it can fill it
         * first. */
        public void menu (Icon icon) {
            var path = icon.item.text ("Menu");
            call (conn, icon.item.bus, path, MENU, "AboutToShow", new Variant.tuple ({new Variant.int32 (0)}), null,
                  (r) => read_menu (icon, path), () => read_menu (icon, path));
        }

        void read_menu (Icon icon, string path) {
            var item = icon.item;
            call (conn, item.bus, path, MENU, "GetLayout",
                  new Variant.tuple ({new Variant.int32 (0), new Variant.int32 (-1), new Variant.strv ({})}),
                  "(u(ia{sv}av))", (result) => {
                var actions = new SimpleActionGroup ();
                pop (icon, menu_model (result.get_child_value (1), actions, (cid) => {
                    call (conn, item.bus, path, MENU, "Event",
                          new Variant.tuple ({new Variant.int32 (cid), new Variant.string ("clicked"),
                                              new Variant.variant (new Variant.int32 (0)), new Variant.uint32 (0)}));
                }), actions);
            });
        }

        /* pop's own: a menu under the icon, while the icon is in a bar. */
        public void popup (Icon icon, MenuModel model, SimpleActionGroup actions) {
            if (icon.image.get_root () == null)   // the icon went while the app answered
                return;
            var popover = new Gtk.PopoverMenu.from_model_full (model, Gtk.PopoverMenuFlags.NESTED);
            popover.add_css_class ("tray-menu");
            popover.set_has_arrow (false);
            popover.insert_action_group ("tray", actions);
            popover.set_parent (icon.image);
            popover.closed.connect ((p) => {
                Idle.add (() => {
                    if (p.get_parent () != null)
                        p.unparent ();
                    return Source.REMOVE;
                });
            });
            popover.popup ();
        }

        public void close () {
            foreach (var key in keys_of (order))
                removed (key);
            watcher.close ();
        }
    }
}
