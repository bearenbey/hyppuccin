/* places.vala — where Ctrl + L goes: Home, the XDG folders you have (Desktop,
 * Documents, Downloads, Music, Pictures, Videos), File system, the Trash, and the drives
 * plugged in, which open (mount) when they're picked and unmount when you're done.
 *
 *   var places = new Places ();                 // the drives from udisks2, on the system bus
 *   foreach (var p in places.list ().data) …    // p.name, p.path (null: a drive to mount), p.glyph ()
 *   places.changed.connect (…);                 // a drive came or went, or was mounted
 *   var path = yield places.mount (drive);      // where it is now
 *   yield places.unmount (drive);               // then: places.unplug_text (drive)
 *   if (places.needs_udisks ()) …               // "Drives need the udisks2 package."
 *
 * Drives come from udisks2 over D-Bus (GIO's DBusConnection; hyppuccin installs udisks2
 * and no gvfs): the block devices with a filesystem that udisks2 doesn't call the
 * system's own (HintSystem) or hidden (HintIgnore). A DriveSource stands between: the
 * checks give Places one of their own, so they never reach the system bus. Problems come
 * as DriveErrors whose message says what happened and what to do. */
namespace Files {

    public errordomain DriveError {
        FAILED
    }

    public enum PlaceKind {
        HOME,
        FOLDER,     // an XDG folder
        ROOT,       // File system
        TRASH,
        DRIVE
    }

    public const unichar GLYPH_HOME = 0xF02DC;        // home
    public const unichar GLYPH_DESKTOP = 0xF07C0;     // desktop-classic
    public const unichar GLYPH_DOCUMENTS = 0xF1517;   // file-document-multiple
    public const unichar GLYPH_DOWNLOADS = 0xF01DA;   // download
    public const unichar GLYPH_MUSIC = 0xF075A;       // music (as the media drawer's)
    public const unichar GLYPH_PICTURES = 0xF02E9;    // image
    public const unichar GLYPH_VIDEOS = 0xF0567;      // video
    public const unichar GLYPH_ROOT = 0xF01BC;        // database: the file system (as hyppuccin checkup's)
    public const unichar GLYPH_TRASH = 0xF0A7A;       // trash-can-outline (as Home cleanup's)
    public const unichar GLYPH_DRIVE = 0xF02CA;       // harddisk: a drive (as About → Storage's)

    /* A drive udisks2 knows: a filesystem on a USB stick, a card, a second disk. */
    public class Drive : Object {
        public string id = "";              // its block device's D-Bus object
        public string device = "";          // /dev/sdb1
        public string label = "";           // its filesystem's label ("" when it has none)
        public uint64 size = 0;             // bytes
        public string? mount_point = null;  // where it's mounted (null: it isn't)
        public string? drive_id = null;     // the stick or disk it's on (Drive object), or null
        public bool can_power_off = false;

        /* Its name: the label, or its size ("16.0 GB drive"). */
        public string name {
            owned get {
                return label != "" ? label : "%s drive".printf (format_size (size));
            }
        }

        public bool same (Drive o) {
            return id == o.id && device == o.device && label == o.label && size == o.size
                   && mount_point == o.mount_point && drive_id == o.drive_id && can_power_off == o.can_power_off;
        }
    }

    /* Where drives come from: udisks2 (UDisks), or a check's own. */
    public abstract class DriveSource : Object {
        /* A drive came, went, or was mounted or unmounted. */
        public signal void changed ();

        /* udisks2 isn't on the bus (not installed): there are no drives. */
        public abstract bool missing { get; }

        /* The drives known now, by name. */
        public abstract Drive[] drives ();

        /* Mount it. → where */
        public abstract async string mount (Drive d) throws GLib.Error;

        public abstract async void unmount (Drive d) throws GLib.Error;

        /* Power off the stick or disk it's on (Drive.PowerOff), after unmounting what's
         * mounted on it. */
        public abstract async void power_off (Drive d) throws GLib.Error;
    }

    /* The drives udisks2 tells of, over D-Bus: the system bus, or a connection given. */
    public class UDisks : DriveSource {
        public const string NAME = "org.freedesktop.UDisks2";
        public const string MANAGER = "/org/freedesktop/UDisks2";
        public const string BLOCK = "org.freedesktop.UDisks2.Block";
        public const string FILESYSTEM = "org.freedesktop.UDisks2.Filesystem";
        public const string DRIVE = "org.freedesktop.UDisks2.Drive";
        public int mount_wait = 120000;   // ms: a mount may wait for a password
        const int AS_LONG = int.MAX;      // …and an unmount for all that's still to be written, however slow the stick

        DBusConnection? bus = null;
        Drive[] known = {};
        bool _missing = false;
        uint subscription = 0;
        uint watcher = 0;
        uint pending = 0;

        public override bool missing {
            get {
                return _missing;
            }
        }

        /* The system bus's udisks2, looked at in the background (changed when it's read). */
        public UDisks () {
            Bus.get.begin (BusType.SYSTEM, null, (o, r) => {
                try {
                    start (Bus.get.end (r));
                } catch (GLib.Error e) {
                    _missing = true;
                    changed ();
                }
            });
        }

        /* udisks2 on this connection (the checks' own bus). */
        public UDisks.on (DBusConnection connection) {
            start (connection);
        }

        ~UDisks () {
            if (bus != null && subscription != 0)
                bus.signal_unsubscribe (subscription);
            if (watcher != 0)
                Bus.unwatch_name (watcher);
            if (pending != 0)
                GLib.Source.remove (pending);
        }

        void start (DBusConnection connection) {
            bus = connection;
            // anything udisks2 says (a drive added or removed, a property changed): read again
            subscription = bus.signal_subscribe (NAME, null, null, null, null, DBusSignalFlags.NONE, said);
            watcher = Bus.watch_name_on_connection (bus, NAME, BusNameWatcherFlags.NONE, appeared, vanished);
            refresh.begin ();
        }

        // (the connection is null once it's closed)
        void said (DBusConnection? c, string? sender, string path, string iface, string signal_name, Variant args) {
            soon ();
        }

        void appeared (DBusConnection? c, string name, string owner) {
            soon ();
        }

        void vanished (DBusConnection? c, string name) {
            soon ();
        }

        void soon () {
            if (pending != 0)
                return;
            pending = Timeout.add (100, () => {
                pending = 0;
                refresh.begin ();
                return false;
            });
        }

        /* Read the drives again (changed when they differ). */
        public async void refresh () {
            if (bus == null)
                return;
            Drive[] now = {};
            var was_missing = _missing;
            try {
                var reply = yield bus.call (NAME, MANAGER, "org.freedesktop.DBus.ObjectManager", "GetManagedObjects",
                                            null, new VariantType ("(a{oa{sa{sv}}})"), DBusCallFlags.NONE, 10000, null);
                now = parse (reply.get_child_value (0));
                _missing = false;
            } catch (GLib.Error e) {
                // not there and can't be started: not installed. Another problem: no drives now
                _missing = e is DBusError.SERVICE_UNKNOWN || e is DBusError.NAME_HAS_NO_OWNER;
            }
            var differ = now.length != known.length || was_missing != _missing;
            for (var i = 0; !differ && i < now.length; i++)
                differ = !now[i].same (known[i]);
            known = now;
            if (differ)
                changed ();
        }

        static string? text (Variant props, string key) {
            var v = props.lookup_value (key, null);
            if (v == null)
                return null;
            if (v.is_of_type (VariantType.STRING) || v.is_of_type (VariantType.OBJECT_PATH))
                return v.get_string ();
            if (v.is_of_type (VariantType.BYTESTRING))
                return v.get_bytestring ();
            return null;
        }

        static bool flag (Variant props, string key) {
            var v = props.lookup_value (key, VariantType.BOOLEAN);
            return v != null && v.get_boolean ();
        }

        /* The drives in GetManagedObjects' answer, by name. */
        public static Drive[] parse (Variant objects) {
            var can_power_off = new HashTable<string, bool> (str_hash, str_equal);
            for (var i = 0; i < objects.n_children (); i++) {
                var entry = objects.get_child_value (i);
                var drive = entry.get_child_value (1).lookup_value (DRIVE, null);
                if (drive != null)
                    can_power_off[entry.get_child_value (0).get_string ()] = flag (drive, "CanPowerOff");
            }
            var found = new GenericArray<Drive> ();
            for (var i = 0; i < objects.n_children (); i++) {
                var entry = objects.get_child_value (i);
                var ifaces = entry.get_child_value (1);
                var block = ifaces.lookup_value (BLOCK, null);
                var fs = ifaces.lookup_value (FILESYSTEM, null);
                if (block == null || fs == null || flag (block, "HintSystem") || flag (block, "HintIgnore"))
                    continue;
                var d = new Drive ();
                d.id = entry.get_child_value (0).get_string ();
                d.device = text (block, "PreferredDevice") ?? text (block, "Device") ?? "";
                d.label = (text (block, "IdLabel") ?? "").strip ();
                if (d.label == "")
                    d.label = (text (block, "HintName") ?? "").strip ();
                var size = block.lookup_value ("Size", VariantType.UINT64);
                d.size = size != null ? size.get_uint64 () : 0;
                var points = fs.lookup_value ("MountPoints", new VariantType ("aay"));
                if (points != null && points.n_children () > 0)
                    d.mount_point = points.get_child_value (0).get_bytestring ();
                var on = text (block, "Drive");
                if (on != null && on != "/") {
                    d.drive_id = on;
                    d.can_power_off = can_power_off.contains (on) && can_power_off[on];
                }
                found.add (d);
            }
            found.sort ((a, b) => {
                var c = strcmp (a.name.casefold ().collate_key_for_filename (),
                                b.name.casefold ().collate_key_for_filename ());
                return c != 0 ? c : strcmp (a.device, b.device);
            });
            return found.steal ();
        }

        public override Drive[] drives () {
            return known;
        }

        static Variant no_options () {
            return new Variant ("(a{sv})", new VariantBuilder (new VariantType ("a{sv}")));
        }

        static string remote (GLib.Error e) {
            return DBusError.get_remote_error (e) ?? "";
        }

        public override async string mount (Drive d) throws GLib.Error {
            try {
                var r = yield bus.call (NAME, d.id, FILESYSTEM, "Mount", no_options (), new VariantType ("(s)"),
                                        DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION, mount_wait, null);
                string where;
                r.get ("(s)", out where);
                yield refresh ();
                return where;
            } catch (GLib.Error e) {
                if (!remote (e).has_suffix (".AlreadyMounted"))
                    throw e;
                yield refresh ();
                foreach (var k in known)
                    if (k.id == d.id && k.mount_point != null)
                        return k.mount_point;
                throw e;
            }
        }

        public override async void unmount (Drive d) throws GLib.Error {
            try {
                yield bus.call (NAME, d.id, FILESYSTEM, "Unmount", no_options (), null,
                                DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION, AS_LONG, null);
            } catch (GLib.Error e) {
                if (!remote (e).has_suffix (".NotMounted"))
                    throw e;
            }
            yield refresh ();
        }

        public override async void power_off (Drive d) throws GLib.Error {
            if (d.drive_id == null || !d.can_power_off)
                throw new DriveError.FAILED ("it can't be powered off");
            Drive[] now = known;   // a copy: each unmount reads the drives again, and known is a new list
            foreach (var k in now)   // what's mounted on the same stick or disk
                if (k.drive_id == d.drive_id && k.mount_point != null)
                    yield unmount (k);
            yield bus.call (NAME, d.drive_id, DRIVE, "PowerOff", no_options (), null,
                            DBusCallFlags.ALLOW_INTERACTIVE_AUTHORIZATION, AS_LONG, null);
            yield refresh ();
        }
    }

    /* One place Ctrl + L lists. */
    public class Place : Object {
        public PlaceKind kind;
        public string name;          // "Home", "Documents", "File system", "Trash", "SanDisk"
        public string? path;         // where it goes (TRASH for the Trash; null: a drive to mount first)
        public string note = "";     // muted, on the right: the path, a drive's size
        public unichar code;
        public string plain;
        public Drive? drive = null;

        public Place (PlaceKind kind, string name, string? path, unichar code, string plain) {
            this.kind = kind;
            this.name = name;
            this.path = path;
            this.code = code;
            this.plain = plain;
        }

        /* Its glyph (Tui.glyph: the plain mark on the Linux console). */
        public string glyph () {
            return Tui.glyph (code, plain);
        }
    }

    /* The places, and the drives' actions in words. */
    public class Places : Object {
        public DriveSource source { get; private set; }

        /* A drive came, went, or was mounted or unmounted. */
        public signal void changed ();

        /* source: where drives come from (null: udisks2 on the system bus). */
        public Places (DriveSource? source = null) {
            this.source = source ?? new UDisks ();
            this.source.changed.connect (() => changed ());
        }

        // the XDG folders, in the order listed, with their glyphs
        const UserDirectory[] FOLDERS = {UserDirectory.DESKTOP, UserDirectory.DOCUMENTS, UserDirectory.DOWNLOAD,
                                         UserDirectory.MUSIC, UserDirectory.PICTURES, UserDirectory.VIDEOS};
        const unichar[] FOLDER_GLYPHS = {GLYPH_DESKTOP, GLYPH_DOCUMENTS, GLYPH_DOWNLOADS,
                                         GLYPH_MUSIC, GLYPH_PICTURES, GLYPH_VIDEOS};

        /* Home, the XDG folders that are there (not home itself, as a turned-off one is),
         * File system, the Trash, then the drives. */
        public GenericArray<Place> list () {
            var out_p = new GenericArray<Place> ();
            var home = home_dir ();
            var h = new Place (PlaceKind.HOME, "Home", home, GLYPH_HOME, "~");
            h.note = "~";
            out_p.add (h);
            for (var i = 0; i < FOLDERS.length; i++) {
                var dir = Environment.get_user_special_dir (FOLDERS[i]);
                if (dir == null || !FileUtils.test (dir, FileTest.IS_DIR))
                    continue;
                var path = File.new_for_path (dir).get_path ();
                if (path == home || path == "/")
                    continue;
                var p = new Place (PlaceKind.FOLDER, Path.get_basename (path), path, FOLDER_GLYPHS[i], "/");
                p.note = tilde (path);
                out_p.add (p);
            }
            var root = new Place (PlaceKind.ROOT, "File system", "/", GLYPH_ROOT, "/");
            root.note = "/";
            out_p.add (root);
            out_p.add (new Place (PlaceKind.TRASH, "Trash", TRASH, GLYPH_TRASH, "x"));
            foreach (var d in source.drives ()) {
                var p = new Place (PlaceKind.DRIVE, d.name, d.mount_point, GLYPH_DRIVE, "=");
                p.note = size_text ((int64) d.size);
                p.drive = d;
                out_p.add (p);
            }
            return out_p;
        }

        /* udisks2 isn't there: no drives, and the app says "Drives need the udisks2 package." */
        public bool needs_udisks () {
            return source.missing;
        }

        public const string NEEDS_UDISKS = "Drives need the udisks2 package.";

        /* Mount the drive. → where it is now. A problem: a DriveError in words. */
        public async string mount (Drive d) throws DriveError {
            if (d.mount_point != null)
                return d.mount_point;
            try {
                return yield source.mount (d);
            } catch (GLib.Error e) {
                throw new DriveError.FAILED (drive_error ("open", d, e));
            }
        }

        public async void unmount (Drive d) throws DriveError {
            try {
                yield source.unmount (d);
            } catch (GLib.Error e) {
                throw new DriveError.FAILED (drive_error ("unmount", d, e));
            }
        }

        public async void power_off (Drive d) throws DriveError {
            try {
                yield source.power_off (d);
            } catch (GLib.Error e) {
                throw new DriveError.FAILED (drive_error ("power off", d, e));
            }
        }

        /* After unmount or power off: the status line's words. */
        public static string unplug_text (Drive d) {
            return "You can unplug %s now.".printf (d.name);
        }

        /* What went wrong doing something to a drive, and what to do. */
        public static string drive_error (string doing, Drive d, GLib.Error e) {
            var name = DBusError.get_remote_error (e) ?? "";
            var copy = e.copy ();   // its message without "GDBus.Error:NAME: "
            DBusError.strip_remote_error (copy);
            var start = "Couldn't %s %s: ".printf (doing, d.name);
            if (name.has_suffix (".DeviceBusy"))
                return start + "something is still using it. Close it, then try again.";
            if (name.has_suffix (".NotAuthorizedDismissed") || name.has_suffix (".Cancelled"))
                return start + "the password was cancelled.";
            if (name.contains (".NotAuthorized"))
                return start + "you aren't allowed to. Ask for access.";
            if (e is IOError.TIMED_OUT || e is DBusError.TIMEOUT || e is DBusError.NO_REPLY)
                return start + "it didn't answer. Try again.";
            if (e is DBusError.SERVICE_UNKNOWN || e is DBusError.NAME_HAS_NO_OWNER)
                return NEEDS_UDISKS;
            var why = Common.no_stop (copy.message.strip ());
            return start + (why != "" ? why : "it failed") + ".";
        }
    }
}
